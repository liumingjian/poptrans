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
    public let translationClient: GoogleTranslationClient
    public let selectionCapture: SelectionCaptureService
    public let noiseFilter: SelectionNoiseFilter
    public let anchorCalculator: AnchorCalculator
    public let dismissalPolicy: DismissalPolicy
    public let translationCache: TranslationCache
    public let exclusionStore: ExclusionListStore

    private var requestGeneration: UInt64 = 0
    private var inFlightTask: Task<Void, Never>?

    public init(
        environment: any DesktopEnvironment,
        translationClient: GoogleTranslationClient = GoogleTranslationClient(),
        selectionCapture: SelectionCaptureService = SelectionCaptureService(),
        noiseFilter: SelectionNoiseFilter = SelectionNoiseFilter(),
        anchorCalculator: AnchorCalculator = AnchorCalculator(),
        dismissalPolicy: DismissalPolicy = DismissalPolicy(),
        translationCache: TranslationCache = TranslationCache(),
        exclusionStore: ExclusionListStore = ExclusionListStore()
    ) {
        self.environment = environment
        self.translationClient = translationClient
        self.selectionCapture = selectionCapture
        self.noiseFilter = noiseFilter
        self.anchorCalculator = anchorCalculator
        self.dismissalPolicy = dismissalPolicy
        self.translationCache = translationCache
        self.exclusionStore = exclusionStore
        self.exclusionStore.load(from: environment)
    }

    // MARK: - Selection Capture & Trigger Badge

    public func handleSelectionEvent(_ event: SelectionEvent) async {
        guard !event.isFromOwnWindow else { return }

        let ownBundleID = environment.ownBundleIdentifier()
        let frontmost = environment.frontmostApplication()
        exclusionStore.recordActiveApp(frontmost, ownBundleID: ownBundleID)

        guard !exclusionStore.shouldSuppress(app: frontmost, ownBundleID: ownBundleID) else {
            return
        }

        guard let captured = await selectionCapture.capture(event: event, environment: environment),
              let cleanedText = noiseFilter.normalizeAndValidate(captured.text)
        else {
            return
        }

        cancelInFlightTranslation()
        let snapshot = SelectionSnapshot(text: cleanedText, sourceApp: frontmost)
        transition(to: .badgeVisible(snapshot, captured.anchor))
    }

    // MARK: - Translation & Retry

    public func triggerBadgeClicked() async {
        guard case let .badgeVisible(snapshot, anchor) = state else { return }
        let direction = TranslationDirectionDetector.detect(for: snapshot.text)

        if let cached = translationCache.get(sourceText: snapshot.text, direction: direction) {
            transition(to: .translated(cached, anchor))
            return
        }

        await performTranslation(snapshot: snapshot, direction: direction, anchor: anchor)
    }

    public func retryTranslation() async {
        guard case let .error(snapshot, direction, _, anchor) = state else { return }
        await performTranslation(snapshot: snapshot, direction: direction, anchor: anchor)
    }

    // MARK: - Dismissal & Copy

    public func handleDismissal(_ event: DismissalEvent) {
        guard dismissalPolicy.shouldDismiss(state: state, on: event) else { return }
        dismiss()
    }

    public func dismiss() {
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
        guard environment.isAccessibilityTrusted() else { return true }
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

    public var isLaunchAtLoginEnabled: Bool {
        environment.isLaunchAtLoginEnabled()
    }

    @discardableResult
    public func toggleLaunchAtLogin() throws -> Bool {
        let nextValue = !environment.isLaunchAtLoginEnabled()
        try environment.setLaunchAtLoginEnabled(nextValue)
        return environment.isLaunchAtLoginEnabled()
    }

    public func testAPIConnectivity(apiKey: String) async -> Result<TranslationResult, TranslationError> {
        do {
            let result = try await translationClient.testConnectivity(apiKey: apiKey)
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
        anchor: AnchorRect,
        preferredSide: PlacementSide = .above
    ) -> AnchorPlacement {
        anchorCalculator.placement(
            for: panelSize,
            anchor: anchor,
            screenFrames: environment.screenVisibleFrames(),
            preferredSide: preferredSide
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

        let client = translationClient
        let task = Task<Void, Never> { [weak self] in
            do {
                let result = try await client.translate(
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
                guard let self, self.requestGeneration == generation else { return }
                self.transition(to: .error(snapshot, direction, translationError.userMessage, anchor))
            } catch {
                guard let self, self.requestGeneration == generation else { return }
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
        await task.value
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
