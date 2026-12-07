import CoreGraphics
import Foundation
import os
import PoptransCore
import Testing

@Suite("Exclusion List, Menu Bar, Onboarding & Settings", .serialized)
struct ExclusionAndSettingsTests {
    // MARK: - Slice 1: First-Launch Terminal Seeding & Suppression

    @MainActor
    @Test("First launch seeds all 7 standalone terminals, persists them, and suppresses Selection Capture in each")
    func firstLaunchSeedsDefaultTerminalsAndSuppressesSelections() async {
        let env = FakeDesktopEnvironment()
        env.storedExcludedBundleIDs = nil
        env.accessibilitySelection = AccessibilitySelection(text: "Hello terminal")

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: ConnectivityStubURLProtocol.makeSession())
        )

        let expectedTerminals: Set<String> = [
            "com.apple.Terminal",
            "com.googlecode.iterm2",
            "com.mitchellh.ghostty",
            "dev.warp.Warp-Stable",
            "net.kovidgoyal.kitty",
            "org.alacritty",
            "com.github.wez.wezterm",
        ]

        #expect(coordinator.exclusionStore.excludedBundleIDs == expectedTerminals)
        #expect(env.storedExcludedBundleIDs == expectedTerminals)

        for bundleID in expectedTerminals.sorted() {
            env.frontmostApp = AppIdentity(bundleIdentifier: bundleID, localizedName: bundleID)
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 200, y: 300))
            )
            #expect(coordinator.state == .idle, "Expected terminal \(bundleID) to suppress Selection Capture")
        }

        // Non-excluded desktop app still captures Selection normally
        let notes = AppIdentity(bundleIdentifier: "com.apple.Notes", localizedName: "Notes")
        env.frontmostApp = notes
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 200, y: 300))
        )
        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Hello terminal", sourceApp: notes),
            .point(CGPoint(x: 200, y: 300))
        ))
    }

    // MARK: - Slice 2: UserDefaults Persistence & Initialized Sentinel Key

    @MainActor
    @Test("Clearing all exclusions persists an initialized sentinel so relaunch does not re-seed default terminals")
    func clearingAllExclusionsSurvivesRelaunchViaUserDefaultsSentinel() async throws {
        let suiteName = "com.liumingjian.poptrans.tests.exclusion.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // First launch backed by isolated UserDefaults
        let firstEnv = UserDefaultsBackedEnvironment(userDefaults: defaults)
        let firstCoordinator = PoptransCoordinator(
            environment: firstEnv, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: ConnectivityStubURLProtocol.makeSession())
        )
        #expect(firstCoordinator.exclusionStore.excludedBundleIDs == ExclusionListStore.defaultExcludedBundleIDs)

        // User removes every single excluded bundle ID
        for bundleID in Array(firstCoordinator.exclusionStore.excludedBundleIDs) {
            firstCoordinator.removeExclusion(bundleID: bundleID)
        }
        #expect(firstCoordinator.exclusionStore.excludedBundleIDs.isEmpty)

        // Second launch with fresh coordinator reading the same UserDefaults suite
        let secondEnv = UserDefaultsBackedEnvironment(userDefaults: defaults)
        let terminal = AppIdentity(bundleIdentifier: "com.apple.Terminal", localizedName: "Terminal")
        secondEnv.frontmostApp = terminal
        secondEnv.accessibilitySelection = AccessibilitySelection(text: "Allowed terminal")

        let secondCoordinator = PoptransCoordinator(
            environment: secondEnv, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: ConnectivityStubURLProtocol.makeSession())
        )

        #expect(secondCoordinator.exclusionStore.excludedBundleIDs.isEmpty)

        await secondCoordinator.handleSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 120, y: 240))
        )
        #expect(secondCoordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Allowed terminal", sourceApp: terminal),
            .point(CGPoint(x: 120, y: 240))
        ))
    }

    // MARK: - Slice 3: Dynamic App Tracking, One-Click Exclusion Toggle & Pause Suppression

    @MainActor
    @Test("Dynamic app toggle tracks last non-Poptrans app, takes effect immediately, and persists across launches")
    func dynamicExclusionToggleTracksLastExternalAppAndPersists() async {
        let env = FakeDesktopEnvironment()
        let vsCode = AppIdentity(bundleIdentifier: "com.microsoft.VSCode", localizedName: "Visual Studio Code")
        let poptrans = AppIdentity(bundleIdentifier: env.ownBundleID, localizedName: "Poptrans")
        let safari = AppIdentity(bundleIdentifier: "com.apple.Safari", localizedName: "Safari")
        env.frontmostApp = vsCode
        env.accessibilitySelection = AccessibilitySelection(text: "Hello VS Code")

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: ConnectivityStubURLProtocol.makeSession())
        )

        // Switching focus to Poptrans (e.g., opening Settings) must not overwrite last external app
        env.frontmostApp = poptrans
        coordinator.handleActiveApplicationChanged(poptrans)
        #expect(coordinator.exclusionMenuAction() == .exclude(vsCode))
        #expect(coordinator.exclusionMenuAction().menuTitle == #"屏蔽 "Visual Studio Code""#)
        #expect(coordinator.isStatusIconDimmed == false)

        // Show a Trigger Badge in VS Code, then exclude VS Code via the menu-bar action
        env.frontmostApp = vsCode
        coordinator.handleActiveApplicationChanged(vsCode)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 100, y: 200))
        )
        #expect(coordinator.state != .idle)

        #expect(coordinator.toggleExclusionForLastExternalApp() == true)
        #expect(coordinator.state == .idle)
        #expect(coordinator.exclusionStore.isExcluded(bundleID: vsCode.bundleIdentifier))
        #expect(coordinator.exclusionMenuAction() == .unexclude(vsCode))
        #expect(coordinator.exclusionMenuAction().menuTitle == #"取消屏蔽 "Visual Studio Code""#)
        #expect(coordinator.isStatusIconDimmed == true)

        // Subsequent selection in VS Code is immediately suppressed
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 100, y: 200))
        )
        #expect(coordinator.state == .idle)

        // Switching to a non-excluded app restores non-dimmed status icon
        env.frontmostApp = safari
        coordinator.handleActiveApplicationChanged(safari)
        #expect(coordinator.isStatusIconDimmed == false)
        #expect(coordinator.exclusionMenuAction() == .exclude(safari))

        // Relaunch with same persisted DesktopEnvironment retains VS Code exclusion
        env.frontmostApp = vsCode
        let relaunched = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: ConnectivityStubURLProtocol.makeSession())
        )
        #expect(relaunched.exclusionStore.isExcluded(bundleID: vsCode.bundleIdentifier))
        #expect(relaunched.exclusionMenuAction() == .unexclude(vsCode))

        // Toggle back off re-enables VS Code immediately
        #expect(relaunched.toggleExclusionForLastExternalApp() == true)
        #expect(!relaunched.exclusionStore.isExcluded(bundleID: vsCode.bundleIdentifier))
        await relaunched.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 150, y: 250))
        )
        #expect(relaunched.state == .badgeVisible(
            SelectionSnapshot(text: "Hello VS Code", sourceApp: vsCode),
            .point(CGPoint(x: 150, y: 250))
        ))
    }

    @MainActor
    @Test("Global Pause immediately dismisses active UI, dims status icon, and suspends capture until resumed")
    func globalPauseAndResumeControlsSelectionCapture() async {
        let env = FakeDesktopEnvironment()
        let notes = AppIdentity(bundleIdentifier: "com.apple.Notes", localizedName: "Notes")
        env.frontmostApp = notes
        env.accessibilitySelection = AccessibilitySelection(text: "Pause me")

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: ConnectivityStubURLProtocol.makeSession())
        )

        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 80, y: 120))
        )
        #expect(coordinator.state != .idle)

        // Pause immediately dismisses badge and suppresses subsequent selections
        coordinator.togglePause()
        #expect(coordinator.exclusionStore.isPaused == true)
        #expect(coordinator.isStatusIconDimmed == true)
        #expect(coordinator.state == .idle)

        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 90, y: 130))
        )
        #expect(coordinator.state == .idle)

        // Resume restores capture immediately
        coordinator.togglePause()
        #expect(coordinator.exclusionStore.isPaused == false)
        #expect(coordinator.isStatusIconDimmed == false)

        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 90, y: 130))
        )
        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Pause me", sourceApp: notes),
            .point(CGPoint(x: 90, y: 130))
        ))
    }

    // MARK: - Slice 4: Onboarding Conditions, Keychain API Key, Launch at Login & Connectivity Test

    @MainActor
    @Test("Onboarding opens when API key or Accessibility is missing, and stays silent once both are ready")
    func onboardingTriggerConditions() {
        // Missing API key + trusted accessibility -> show onboarding
        let missingKeyEnv = FakeDesktopEnvironment()
        missingKeyEnv.storedAPIKey = nil
        missingKeyEnv.accessibilityTrusted = true
        let missingKeyCoord = PoptransCoordinator(environment: missingKeyEnv, allowanceStore: .testConfirmed())
        #expect(missingKeyCoord.shouldShowOnboardingOnLaunch() == true)

        // Whitespace-only API key + trusted accessibility -> show onboarding
        let blankKeyEnv = FakeDesktopEnvironment()
        blankKeyEnv.storedAPIKey = "   \n "
        blankKeyEnv.accessibilityTrusted = true
        let blankKeyCoord = PoptransCoordinator(environment: blankKeyEnv, allowanceStore: .testConfirmed())
        #expect(blankKeyCoord.shouldShowOnboardingOnLaunch() == true)

        // Saved API key + untrusted accessibility -> show onboarding
        let noAxEnv = FakeDesktopEnvironment()
        noAxEnv.storedAPIKey = "AIzaSyValid"
        noAxEnv.accessibilityTrusted = false
        let noAxCoord = PoptransCoordinator(environment: noAxEnv, allowanceStore: .testConfirmed())
        #expect(noAxCoord.shouldShowOnboardingOnLaunch() == true)

        // Keychain error + trusted accessibility -> show onboarding
        let keychainErrEnv = FakeDesktopEnvironment()
        keychainErrEnv.apiKeyLoadError = NSError(domain: "KeychainTest", code: -25308)
        keychainErrEnv.accessibilityTrusted = true
        let keychainErrCoord = PoptransCoordinator(environment: keychainErrEnv, allowanceStore: .testConfirmed())
        #expect(keychainErrCoord.shouldShowOnboardingOnLaunch() == true)

        // Both API key and Accessibility ready -> stay silently in menu bar
        let readyEnv = FakeDesktopEnvironment()
        readyEnv.storedAPIKey = "AIzaSyReady"
        readyEnv.accessibilityTrusted = true
        let readyCoord = PoptransCoordinator(environment: readyEnv, allowanceStore: .testConfirmed())
        #expect(readyCoord.shouldShowOnboardingOnLaunch() == false)
    }

    @MainActor
    @Test("Onboarding remains open until Input Monitoring permission is granted")
    func onboardingRequiresInputMonitoring() {
        let env = FakeDesktopEnvironment()
        env.accessibilityTrusted = true
        env.inputMonitoringTrusted = false
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
        #expect(coordinator.shouldShowOnboardingOnLaunch())
        env.inputMonitoringTrusted = true
        #expect(!coordinator.shouldShowOnboardingOnLaunch())
    }

    @MainActor
    @Test("Settings API key storage trims/clears via Keychain seam and Launch at Login toggles cleanly")
    func apiKeyAndLaunchAtLoginSeamIntegration() throws {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        env.launchAtLoginEnabled = false

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())

        // Save trimmed API key
        try coordinator.saveAPIKey("  AIzaSyTrimmedKey  \n")
        #expect(env.storedAPIKey == "AIzaSyTrimmedKey")
        #expect(coordinator.loadSavedAPIKey() == "AIzaSyTrimmedKey")

        // Saving blank clears the stored key
        try coordinator.saveAPIKey("   ")
        #expect(env.storedAPIKey == nil)
        #expect(coordinator.loadSavedAPIKey() == nil)

        // Launch at Login toggles via SMAppService seam
        #expect(coordinator.environment.isLaunchAtLoginEnabled() == false)
        let enabledAfterFirstToggle = try coordinator.toggleLaunchAtLogin()
        #expect(enabledAfterFirstToggle == true)
        #expect(env.launchAtLoginEnabled == true)
        #expect(coordinator.environment.isLaunchAtLoginEnabled() == true)

        let enabledAfterSecondToggle = try coordinator.toggleLaunchAtLogin()
        #expect(enabledAfterSecondToggle == false)
        #expect(env.launchAtLoginEnabled == false)

        // Error from SMAppService propagates without corrupting state
        env.launchAtLoginSetError = NSError(domain: "SMAppServiceTest", code: 1)
        #expect(throws: Error.self) {
            _ = try coordinator.toggleLaunchAtLogin()
        }
        #expect(env.launchAtLoginEnabled == false)
    }

    @MainActor
    @Test("Settings connectivity test exercises Google Cloud Translation v2 over HTTP seam for success and failures")
    func apiConnectivityTestReportsSuccessAndExplicitFailureReasons() async throws {
        let env = FakeDesktopEnvironment()
        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: ConnectivityStubURLProtocol.makeSession())
        )

        // Blank key fails locally without hitting the network
        ConnectivityStubURLProtocol.reset()
        let blankResult = await coordinator.testAPIConnectivity(apiKey: "   ")
        #expect(blankResult == .failure(.missingAPIKey))
        #expect(ConnectivityStubURLProtocol.recordedRequests.isEmpty)

        // Valid key succeeds with v2 format=text payload
        ConnectivityStubURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: try #require(request.url),
                statusCode: 200,
                body: #"{"data":{"translations":[{"translatedText":"你好"}]}}"#
            )
        }
        let successResult = await coordinator.testAPIConnectivity(apiKey: "  AIzaSyConnectivityKey  ")
        #expect(successResult == .success(TranslationResult(
            sourceText: "Hello",
            translatedText: "你好",
            direction: .zhCN
        )))
        let recorded = try #require(ConnectivityStubURLProtocol.recordedRequests.first)
        let components = try #require(recorded.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        #expect(components.queryItems?.first(where: { $0.name == "key" })?.value == "AIzaSyConnectivityKey")
        let payload = try #require(try recorded.jsonObject())
        #expect(payload["q"] as? String == "Hello")
        #expect(payload["target"] as? String == "zh-CN")
        #expect(payload["format"] as? String == "text")

        // Invalid API key (403) maps to .invalidAPIKey
        ConnectivityStubURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: try #require(request.url),
                statusCode: 403,
                body: #"{"error":{"code":403,"message":"API key not valid."}}"#
            )
        }
        let invalidResult = await coordinator.testAPIConnectivity(apiKey: "bad-key")
        #expect(invalidResult == .failure(.invalidAPIKey))

        // Timeout maps to .timeout
        ConnectivityStubURLProtocol.setHandler { _ in
            throw URLError(.timedOut)
        }
        let timeoutResult = await coordinator.testAPIConnectivity(apiKey: "slow-key")
        #expect(timeoutResult == .failure(.timeout))
    }
}

/// Suite-isolated Seam 2 `URLProtocol` so parallel Swift Testing suites never race on `StubURLProtocol`'s static state.
private final class ConnectivityStubURLProtocol: URLProtocol, @unchecked Sendable {
    private struct State {
        var handler: StubURLProtocol.Handler?
        var recordedRequests: [RecordedHTTPRequest] = []
    }

    private static let lock = OSAllocatedUnfairLock(initialState: State())

    static func reset() {
        lock.withLock {
            $0.handler = nil
            $0.recordedRequests = []
        }
    }

    static func setHandler(_ handler: @escaping StubURLProtocol.Handler) {
        lock.withLock {
            $0.handler = handler
            $0.recordedRequests = []
        }
    }

    static var recordedRequests: [RecordedHTTPRequest] {
        lock.withLock { $0.recordedRequests }
    }

    static func makeSession(timeout: TimeInterval = 6.0) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ConnectivityStubURLProtocol.self]
        config.timeoutIntervalForRequest = timeout
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body: Data? = {
            if let data = request.httpBody { return data }
            guard let stream = request.httpBodyStream else { return nil }
            stream.open()
            defer { stream.close() }
            var collected = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            defer { buffer.deallocate() }
            while stream.hasBytesAvailable {
                let count = stream.read(buffer, maxLength: 4096)
                if count <= 0 { break }
                collected.append(buffer, count: count)
            }
            return collected.isEmpty ? nil : collected
        }()

        let recorded = RecordedHTTPRequest(
            url: request.url,
            method: request.httpMethod,
            headers: request.allHTTPHeaderFields ?? [:],
            body: body
        )

        let handler: StubURLProtocol.Handler? = Self.lock.withLock {
            $0.recordedRequests.append(recorded)
            return $0.handler
        }

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (response, data) = try handler(recorded)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

/// Thin Seam 1 adapter wrapping `FakeDesktopEnvironment` with real `UserDefaults` Exclusion List persistence.
@MainActor
private final class UserDefaultsBackedEnvironment: DesktopEnvironment {
    private let base = FakeDesktopEnvironment()
    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults) {
        self.userDefaults = userDefaults
    }

    var frontmostApp: AppIdentity? {
        get { base.frontmostApp }
        set { base.frontmostApp = newValue }
    }

    var accessibilitySelection: AccessibilitySelection? {
        get { base.accessibilitySelection }
        set { base.accessibilitySelection = newValue }
    }

    func isAccessibilityTrusted() -> Bool { base.isAccessibilityTrusted() }
    func isInputMonitoringTrusted() -> Bool { base.isInputMonitoringTrusted() }
    func openInputMonitoringSettings() { base.openInputMonitoringSettings() }
    func openAccessibilitySettings() { base.openAccessibilitySettings() }
    func readAccessibilitySelection() -> AccessibilitySelection? { base.readAccessibilitySelection() }
    func pasteboardChangeCount() -> Int { base.pasteboardChangeCount() }
    func snapshotPasteboard() -> PasteboardSnapshot { base.snapshotPasteboard() }
    func simulateCopyKeystroke() { base.simulateCopyKeystroke() }
    func pasteboardTypes() -> Set<String> { base.pasteboardTypes() }
    func readPasteboardPlainText() -> String? { base.readPasteboardPlainText() }
    func restorePasteboard(_ snapshot: PasteboardSnapshot, transientAndConcealed: Bool) {
        base.restorePasteboard(snapshot, transientAndConcealed: transientAndConcealed)
    }
    func writePlainTextToPasteboard(_ text: String) { base.writePlainTextToPasteboard(text) }
    func frontmostApplication() -> AppIdentity? { base.frontmostApplication() }
    func ownBundleIdentifier() -> String { base.ownBundleIdentifier() }
    func screenVisibleFrames() -> [CGRect] { base.screenVisibleFrames() }
    func loadAPIKey() throws -> String? { try base.loadAPIKey() }
    func saveAPIKey(_ key: String) throws { try base.saveAPIKey(key) }
    func deleteAPIKey() throws { try base.deleteAPIKey() }

    func loadExcludedBundleIDs() -> Set<String>? {
        ExclusionListStore.loadPersistedBundleIDs(from: userDefaults)
    }

    func saveExcludedBundleIDs(_ ids: Set<String>) {
        ExclusionListStore.savePersistedBundleIDs(ids, to: userDefaults)
    }

    func isLaunchAtLoginEnabled() -> Bool { base.isLaunchAtLoginEnabled() }
    func setLaunchAtLoginEnabled(_ enabled: Bool) throws { try base.setLaunchAtLoginEnabled(enabled) }
    func doubleClickInterval() -> TimeInterval { base.doubleClickInterval() }
    func scheduleTimer(after seconds: TimeInterval, action: @escaping @MainActor () -> Void) -> AnyObject {
        base.scheduleTimer(after: seconds, action: action)
    }
    func cancelTimer(_ token: AnyObject) { base.cancelTimer(token) }
    func sleep(milliseconds: UInt64) async { await base.sleep(milliseconds: milliseconds) }
}
