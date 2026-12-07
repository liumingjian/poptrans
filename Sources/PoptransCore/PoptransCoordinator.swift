import CoreGraphics
import Foundation
import Observation

/// Core `@MainActor` state machine coordinating Selection Capture, Trigger Badge,
/// Translation Engine requests, Translation Card state, and Dismissal Events.
@Observable
@MainActor
public final class PoptransCoordinator {
    public private(set) var state: PresentationState = .idle {
        didSet {
            if state != oldValue {
                onStateChange?(state)
            }
        }
    }

    /// Optional observer invoked whenever `state` transitions to a new value.
    public var onStateChange: (@MainActor (PresentationState) -> Void)?

    public let environment: any DesktopEnvironment
    public var translationCache: TranslationCache { translationRouter.cache }
    public let exclusionStore: ExclusionListStore

    public let translationRouter: TranslationRouter
    public let allowanceStore: CloudTranslationAllowanceStore
    public private(set) var localReadiness = LocalTranslationReadiness.checking
    private let selectionCapture: SelectionCaptureService
    private let noiseFilter: SelectionNoiseFilter
    private let anchorCalculator: AnchorCalculator
    private let cardResizeGeometry: CardResizeGeometry
    private let dismissalPolicy: DismissalPolicy

    private var captureGeneration: UInt64 = 0
    private var nextCaptureTaskID: UInt64 = 0
    private var activeCaptureTaskID: UInt64 = 0
    private var inFlightCaptureTask: Task<Void, Never>?
    private var pendingDoubleClickTimer: AnyObject?

    private var requestGeneration: UInt64 = 0
    private var inFlightTask: Task<Void, Never>?

    public init(
        environment: any DesktopEnvironment,
        allowanceStore: CloudTranslationAllowanceStore = CloudTranslationAllowanceStore(),
        translationClient: GoogleTranslationClient = GoogleTranslationClient(),
        localEngine: any LocalTranslationEngine = UnavailableLocalEngine(),
        selectionCapture: SelectionCaptureService = SelectionCaptureService(),
        noiseFilter: SelectionNoiseFilter = SelectionNoiseFilter(),
        anchorCalculator: AnchorCalculator = AnchorCalculator(),
        dismissalPolicy: DismissalPolicy = DismissalPolicy(),
        translationCache: TranslationCache = TranslationCache(),
        exclusionStore: ExclusionListStore = ExclusionListStore()
    ) {
        self.environment = environment
        self.allowanceStore = allowanceStore
        self.translationRouter = TranslationRouter(client: translationClient, allowanceStore: allowanceStore, cache: translationCache, localEngine: localEngine)
        self.selectionCapture = selectionCapture
        self.noiseFilter = noiseFilter
        self.anchorCalculator = anchorCalculator
        self.cardResizeGeometry = CardResizeGeometry(anchorCalculator: anchorCalculator)
        self.dismissalPolicy = dismissalPolicy
        self.exclusionStore = exclusionStore
        self.exclusionStore.load(from: environment)
    }

    // MARK: - Selection Capture & Trigger Badge

    /// Enqueues a mouse-up selection event synchronously on `@MainActor`, cancelling any in-flight
    /// capture and serializing the next capture until the previous one cleanly finishes restoring the clipboard.
    /// Double-clicks wait briefly so a following third click completes native triple-click selection uninterrupted.
    public func enqueueSelectionEvent(_ event: SelectionEvent) {
        guard !event.isFromOwnWindow else { return }

        let ownBundleID = environment.ownBundleIdentifier()
        let frontmost = environment.frontmostApplication()
        exclusionStore.recordActiveApp(frontmost, ownBundleID: ownBundleID)

        guard !exclusionStore.shouldSuppress(app: frontmost, ownBundleID: ownBundleID) else {
            return
        }

        if event.trigger == .doubleClick {
            let delay = SelectionCaptureService.doubleClickCoalesceDelay(
                systemInterval: environment.doubleClickInterval()
            )
            if delay > 0 {
                cancelInFlightCapture()
                let scheduledGeneration = captureGeneration
                pendingDoubleClickTimer = environment.scheduleTimer(after: delay) { [weak self] in
                    guard let self, self.captureGeneration == scheduledGeneration else { return }
                    self.pendingDoubleClickTimer = nil
                    _ = self.startSelectionCaptureTask(for: event)
                }
                return
            }
        }

        _ = startSelectionCaptureTask(for: event)
    }

    public func handleSelectionEvent(_ event: SelectionEvent) async {
        guard let task = startSelectionCaptureTask(for: event) else { return }
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func startSelectionCaptureTask(for event: SelectionEvent) -> Task<Void, Never>? {
        guard !event.isFromOwnWindow else { return nil }

        let ownBundleID = environment.ownBundleIdentifier()
        let frontmost = environment.frontmostApplication()
        exclusionStore.recordActiveApp(frontmost, ownBundleID: ownBundleID)

        guard !exclusionStore.shouldSuppress(app: frontmost, ownBundleID: ownBundleID) else {
            return nil
        }

        cancelPendingDoubleClickTimer()

        if case .loading = state {
            cancelInFlightTranslation()
            transition(to: .idle)
        }

        captureGeneration &+= 1
        let generation = captureGeneration
        nextCaptureTaskID &+= 1
        let taskID = nextCaptureTaskID

        let previousCapture = inFlightCaptureTask
        previousCapture?.cancel()

        let task = Task<Void, Never> { @MainActor [weak self] in
            defer {
                if let self, self.activeCaptureTaskID == taskID {
                    self.inFlightCaptureTask = nil
                }
            }

            if let previousCapture {
                await previousCapture.value
            }

            guard let self,
                  self.captureGeneration == generation,
                  !Task.isCancelled
            else {
                return
            }

            let currentOwnBundleID = self.environment.ownBundleIdentifier()
            let currentFrontmost = self.environment.frontmostApplication()
            guard !self.exclusionStore.shouldSuppress(app: currentFrontmost, ownBundleID: currentOwnBundleID) else {
                return
            }

            guard let captured = await self.selectionCapture.capture(event: event, environment: self.environment),
                  self.captureGeneration == generation,
                  !Task.isCancelled,
                  !self.exclusionStore.shouldSuppress(app: currentFrontmost, ownBundleID: currentOwnBundleID),
                  let cleanedText = self.noiseFilter.normalizeAndValidate(captured.text)
            else {
                return
            }

            self.cancelInFlightTranslation()
            let snapshot = SelectionSnapshot(text: cleanedText, sourceApp: currentFrontmost)
            self.transition(to: .badgeVisible(snapshot, captured.anchor))
        }

        activeCaptureTaskID = taskID
        inFlightCaptureTask = task
        return task
    }

    // MARK: - Translation & Retry

    public func triggerBadgeClicked() async {
        guard case let .badgeVisible(snapshot, anchor) = state else { return }
        let direction = TranslationDirectionDetector.detect(for: snapshot.text)

        await performTranslation(snapshot: snapshot, direction: direction, anchor: anchor)
    }

    public func retryTranslation() async {
        guard case let .error(snapshot, direction, _, anchor) = state else { return }
        await performTranslation(snapshot: snapshot, direction: direction, anchor: anchor)
    }

    // MARK: - Dismissal & Copy

    public func handleDismissal(_ event: DismissalEvent) {
        if event != .idleTimeout {
            cancelInFlightCapture()
        }
        guard dismissalPolicy.shouldDismiss(state: state, on: event) else { return }
        dismiss()
    }

    public func dismiss() {
        cancelInFlightCapture()
        cancelInFlightTranslation()
        dismissalPolicy.cancelPendingTimer(environment: environment)
        transition(to: .idle)
    }

    @discardableResult
    public func copyTranslatedText() -> Bool {
        guard case let .translated(result, _) = state else { return false }
        environment.writePlainTextToPasteboard(result.translatedText)
        return true
    }

    // MARK: - Exclusion List & Pause

    public var isStatusIconDimmed: Bool {
        exclusionStore.isStatusIconDimmed(
            frontmostApp: environment.frontmostApplication(),
            ownBundleID: environment.ownBundleIdentifier()
        )
    }

    public func handleActiveApplicationChanged(_ app: AppIdentity?) {
        exclusionStore.recordActiveApp(app, ownBundleID: environment.ownBundleIdentifier())
    }

    public func exclusionMenuAction() -> ExclusionMenuAction {
        exclusionStore.recordActiveApp(
            environment.frontmostApplication(),
            ownBundleID: environment.ownBundleIdentifier()
        )
        return exclusionStore.menuAction()
    }

    public func togglePause() {
        exclusionStore.togglePause()
        if exclusionStore.isPaused {
            dismiss()
        }
    }

    @discardableResult
    public func toggleExclusionForLastExternalApp() -> Bool {
        exclusionStore.recordActiveApp(
            environment.frontmostApplication(),
            ownBundleID: environment.ownBundleIdentifier()
        )
        guard let target = exclusionStore.lastExternalApp else {
            return false
        }
        exclusionStore.toggleExclusion(for: target.bundleIdentifier, environment: environment)
        if exclusionStore.isExcluded(bundleID: target.bundleIdentifier) {
            dismiss()
        }
        return true
    }

    public func removeExclusion(bundleID: String) {
        exclusionStore.removeExclusion(bundleID: bundleID, environment: environment)
    }

    // MARK: - Onboarding, Settings & Launch at Login

    public func shouldShowOnboardingOnLaunch() -> Bool {
        guard environment.isAccessibilityTrusted(), environment.isInputMonitoringTrusted() else { return true }
        if localReadiness.isReady { return false }
        guard allowanceStore.snapshot.limit > 0, allowanceStore.snapshot.isAvailable, allowanceStore.snapshot.openingUsageStatus == .confirmed else { return true }
        guard let key = loadSavedAPIKey(), !key.isEmpty else { return true }
        return false
    }

    public func refreshLocalReadiness() async {
        let readiness = await translationRouter.checkLocalReadiness()
        guard !Task.isCancelled else { return }
        localReadiness = readiness
    }

    public func loadSavedAPIKey() -> String? {
        guard let loaded = try? environment.loadAPIKey() else { return nil }
        let trimmed = loaded.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func saveAPIKey(_ rawKey: String) throws {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try environment.deleteAPIKey()
        } else {
            try environment.saveAPIKey(trimmed)
        }
    }

    @discardableResult
    public func toggleLaunchAtLogin() throws -> Bool {
        let nextValue = !environment.isLaunchAtLoginEnabled()
        try environment.setLaunchAtLoginEnabled(nextValue)
        return environment.isLaunchAtLoginEnabled()
    }

    public func testAPIConnectivity(apiKey: String) async -> Result<TranslationResult, TranslationError> {
        do {
            let result = try await translationRouter.testConnectivity(apiKey: apiKey)
            return .success(result)
        } catch let error as TranslationError {
            return .failure(error)
        } catch {
            return .failure(.networkError(error.localizedDescription))
        }
    }

    // MARK: - Placement & Resize Geometry

    public func placement(
        for panelSize: CGSize,
        anchor: AnchorRect
    ) -> AnchorPlacement {
        anchorCalculator.placement(
            for: panelSize,
            anchor: anchor,
            screenFrames: environment.screenVisibleFrames()
        )
    }

    public func resizedCardPlacement(
        from startingPlacement: AnchorPlacement,
        handle: CardResizeHandle,
        delta: CGSize,
        anchor: AnchorRect
    ) -> AnchorPlacement {
        cardResizeGeometry.resizedPlacement(
            from: startingPlacement,
            handle: handle,
            delta: delta,
            anchor: anchor,
            screenFrames: environment.screenVisibleFrames()
        )
    }

    public func expandedSourceMaxHeight(forCardHeight cardHeight: CGFloat) -> CGFloat {
        cardResizeGeometry.expandedSourceMaxHeight(forCardHeight: cardHeight)
    }

    public func cardResizeHandle(
        at point: CGPoint,
        in cardBodyFrame: CGRect
    ) -> CardResizeHandle? {
        cardResizeGeometry.resizeHandle(at: point, in: cardBodyFrame)
    }

    public func cardInteractiveHitFrame(for cardBodyFrame: CGRect) -> CGRect {
        cardResizeGeometry.interactiveHitFrame(for: cardBodyFrame)
    }

    // MARK: - Internal Helpers

    private func performTranslation(
        snapshot: SelectionSnapshot,
        direction: TranslationDirection,
        anchor: AnchorRect
    ) async {
        guard !Task.isCancelled else { return }
        cancelInFlightTranslation()
        requestGeneration &+= 1
        let generation = requestGeneration

        let translate: @MainActor (String?) async throws -> TranslationResult
        switch translationRouter.prepareSelection(text: snapshot.text, direction: direction) {
        case let .cached(result):
            transition(to: .translated(result, anchor))
            return
        case let .uncached(operation):
            translate = operation
        }
        transition(to: .loading(snapshot, direction, anchor))
        let apiKey = loadSavedAPIKey()

        let task = Task<Void, Never> { [weak self] in
            do {
                let result = try await translate(apiKey)
                guard let self, self.requestGeneration == generation, !Task.isCancelled else { return }
                self.transition(to: .translated(result, anchor))
            } catch is CancellationError {
                guard let self, self.requestGeneration == generation else { return }
                self.transition(to: .idle)
            } catch let translationError as TranslationError {
                guard let self, self.requestGeneration == generation, !Task.isCancelled else { return }
                self.transition(to: .error(snapshot, direction, translationError.userMessage, anchor))
            } catch {
                guard let self, self.requestGeneration == generation, !Task.isCancelled else { return }
                self.transition(
                    to: .error(
                        snapshot,
                        direction,
                        TranslationError.networkError(error.localizedDescription).userMessage,
                        anchor
                    )
                )
            }
        }

        inFlightTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func cancelPendingDoubleClickTimer() {
        if let timer = pendingDoubleClickTimer {
            environment.cancelTimer(timer)
            pendingDoubleClickTimer = nil
        }
    }

    private func cancelInFlightCapture() {
        cancelPendingDoubleClickTimer()
        captureGeneration &+= 1
        inFlightCaptureTask?.cancel()
    }

    private func cancelInFlightTranslation() {
        requestGeneration &+= 1
        inFlightTask?.cancel()
        inFlightTask = nil
    }

    private func transition(to newState: PresentationState) {
        state = newState
        dismissalPolicy.handleStateChange(to: newState, environment: environment) { [weak self] in
            self?.handleDismissal(.idleTimeout)
        }
    }
}
