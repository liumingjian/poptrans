import CoreGraphics
import Foundation
import Observation

/// Core `@MainActor` state machine coordinating Selection Capture, Trigger Badge,
/// Google Cloud Translation v2 requests, Translation Card state, and Dismissal Events.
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
    public let translationCache: TranslationCache
    public let exclusionStore: ExclusionListStore

    public let translationRouter: TranslationRouter
    public let allowanceStore: CloudTranslationAllowanceStore
    private let selectionCapture: SelectionCaptureService
    private let noiseFilter: SelectionNoiseFilter
    private let anchorCalculator: AnchorCalculator
    private let dismissalPolicy: DismissalPolicy

    private var captureGeneration: UInt64 = 0
    private var nextCaptureTaskID: UInt64 = 0
    private var activeCaptureTaskID: UInt64 = 0
    private var inFlightCaptureTask: Task<Void, Never>?

    private var requestGeneration: UInt64 = 0
    private var inFlightTask: Task<Void, Never>?

    public init(
        environment: any DesktopEnvironment,
        allowanceStore: CloudTranslationAllowanceStore = CloudTranslationAllowanceStore(),
        translationClient: GoogleTranslationClient = GoogleTranslationClient(),
        selectionCapture: SelectionCaptureService = SelectionCaptureService(),
        noiseFilter: SelectionNoiseFilter = SelectionNoiseFilter(),
        anchorCalculator: AnchorCalculator = AnchorCalculator(),
        dismissalPolicy: DismissalPolicy = DismissalPolicy(),
        translationCache: TranslationCache = TranslationCache(),
        exclusionStore: ExclusionListStore = ExclusionListStore()
    ) {
        self.environment = environment
        self.allowanceStore = allowanceStore
        self.translationRouter = TranslationRouter(client: translationClient, allowanceStore: allowanceStore, cache: translationCache)
        self.selectionCapture = selectionCapture
        self.noiseFilter = noiseFilter
        self.anchorCalculator = anchorCalculator
        self.dismissalPolicy = dismissalPolicy
        self.translationCache = translationCache
        self.exclusionStore = exclusionStore
        self.exclusionStore.load(from: environment)
    }

    // MARK: - Selection Capture & Trigger Badge

    /// Enqueues a mouse-up selection event synchronously on `@MainActor`, cancelling any in-flight
    /// capture and serializing the next capture until the previous one cleanly finishes restoring the clipboard.
    public func enqueueSelectionEvent(_ event: SelectionEvent) {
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

        if let cached = translationRouter.cachedResult(text: snapshot.text, direction: direction) {
            transition(to: .translated(cached, anchor))
            return
        }

        await performTranslation(snapshot: snapshot, direction: direction, anchor: anchor)
    }

    public func retryTranslation() async {
        guard case let .error(snapshot, direction, _, anchor) = state else { return }
        if let cached = translationRouter.cachedResult(text: snapshot.text, direction: direction) {
            transition(to: .translated(cached, anchor))
            return
        }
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
        allowanceStore.refresh()
        guard allowanceStore.snapshot.isAvailable, allowanceStore.snapshot.openingUsageStatus == .confirmed else { return true }
        guard let key = loadSavedAPIKey(), !key.isEmpty else { return true }
        return false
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

    // MARK: - Placement Helper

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

    // MARK: - Internal Helpers

    private func performTranslation(
        snapshot: SelectionSnapshot,
        direction: TranslationDirection,
        anchor: AnchorRect
    ) async {
        cancelInFlightTranslation()
        requestGeneration &+= 1
        let generation = requestGeneration

        transition(to: .loading(snapshot, direction, anchor))

        let apiKey: String
        do {
            guard let loaded = try environment.loadAPIKey(),
                  !loaded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                guard generation == requestGeneration else { return }
                transition(to: .error(snapshot, direction, TranslationError.missingAPIKey.userMessage, anchor))
                return
            }
            apiKey = loaded
        } catch {
            guard generation == requestGeneration else { return }
            transition(to: .error(snapshot, direction, TranslationError.missingAPIKey.userMessage, anchor))
            return
        }

        let router = translationRouter
        let task = Task<Void, Never> { [weak self] in
            do {
                let result = try await router.translateGoogle(
                    text: snapshot.text,
                    direction: direction,
                    apiKey: apiKey
                )
                guard let self, self.requestGeneration == generation, !Task.isCancelled else { return }
                self.translationCache.set(result)
                self.transition(to: .translated(result, anchor))
            } catch is CancellationError {
                return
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

    private func cancelInFlightCapture() {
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
