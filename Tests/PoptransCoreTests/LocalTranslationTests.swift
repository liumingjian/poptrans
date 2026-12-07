import Foundation
import PoptransCore
import Testing

@Suite("Local Translation", .serialized)
@MainActor
struct LocalTranslationTests {
    @Test("A zero cloud allowance translates a Selection locally without cloud traffic")
    func zeroAllowance() async throws {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(text: "Hello world")
        let allowance = CloudTranslationAllowanceStore.testConfirmed()
        try allowance.setLimit(0)
        let local = FakeLocalEngine()
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: allowance,
            translationClient: GoogleTranslationClient(session: RejectCloudProtocol.session()),
            localEngine: local)

        await coordinator.handleSelectionEvent(SelectionEvent(trigger: .drag, mouseLocation: .zero))
        await coordinator.triggerBadgeClicked()
        guard case let .translated(result, _) = coordinator.state else {
            Issue.record("Expected local translation, got \(coordinator.state)")
            return
        }
        #expect(result == TranslationResult(sourceText: "Hello world", translatedText: "你好世界", direction: .zhCN, engine: .apple))
        #expect(result.engineLabel == "Apple 本地翻译")
        #expect(allowance.snapshot.used == 0)
        #expect(local.requests == [.zhCN])
    }
    @Test("Without a Google API Key, Chinese translates to English and the cache retains Apple attribution")
    func noKeyAndCache() async throws {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        env.accessibilitySelection = AccessibilitySelection(text: "你好世界")
        let allowance = CloudTranslationAllowanceStore.testConfirmed()
        let local = FakeLocalEngine()
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: allowance,
            translationClient: GoogleTranslationClient(session: RejectCloudProtocol.session()), localEngine: local)

        let event = SelectionEvent(trigger: .drag, mouseLocation: .zero)
        await coordinator.handleSelectionEvent(event)
        await coordinator.triggerBadgeClicked()
        let result = TranslationResult(sourceText: "你好世界", translatedText: "Hello world", direction: .en, engine: .apple)
        #expect(coordinator.state == .translated(result, .point(.zero)))
        #expect(coordinator.copyTranslatedText())
        #expect(env.writtenPlainTexts == ["Hello world"])
        coordinator.dismiss()
        await coordinator.handleSelectionEvent(event)
        await coordinator.triggerBadgeClicked()

        #expect(coordinator.state == .translated(result.asCached(), .point(.zero)))
        #expect(result.asCached().engineLabel == "Apple 本地翻译 · 缓存")
        #expect(local.requests == [.en])
        #expect(allowance.snapshot.used == 0)
    }

    @Test("Missing models and unsupported OS explain why translation is unavailable")
    func unavailableLocal() async throws {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        env.accessibilitySelection = AccessibilitySelection(text: "Hello world")
        let allowance = CloudTranslationAllowanceStore.testConfirmed()
        let local = FakeLocalEngine()
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: allowance,
            translationClient: GoogleTranslationClient(session: RejectCloudProtocol.session()), localEngine: local)

        for (status, error) in [(LocalLanguageStatus.missingModel, TranslationError.localModelMissing),
                                 (.unsupportedOS, .localUnsupportedOS), (.unsupported, .localUnsupportedLanguages)] {
            local.readiness = LocalTranslationReadiness(englishToChinese: status, chineseToEnglish: status)
            await coordinator.handleSelectionEvent(SelectionEvent(trigger: .drag, mouseLocation: .zero))
            await coordinator.triggerBadgeClicked()
            guard case let .error(_, _, message, _) = coordinator.state else {
                Issue.record("Expected local error for \(status)")
                continue
            }
            #expect(message == TranslationError.unavailable(cloud: .missingAPIKey, local: error).userMessage)
        }

        #expect(local.requests.isEmpty)
        #expect(allowance.snapshot.used == 0)
    }

    @Test("Local readiness satisfies translation onboarding, but both desktop permissions remain required")
    func localOnboarding() async {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        let local = FakeLocalEngine()
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed(), localEngine: local)
        #expect(coordinator.shouldShowOnboardingOnLaunch())
        await coordinator.refreshLocalReadiness()
        #expect(coordinator.localReadiness.isReady)
        #expect(!coordinator.shouldShowOnboardingOnLaunch())

        env.accessibilityTrusted = false
        #expect(coordinator.shouldShowOnboardingOnLaunch())
        env.accessibilityTrusted = true
        env.inputMonitoringTrusted = false
        #expect(coordinator.shouldShowOnboardingOnLaunch())
        env.inputMonitoringTrusted = true

        local.readiness = .unsupportedOS
        await coordinator.refreshLocalReadiness()
        #expect(coordinator.localReadiness == .unsupportedOS)
        #expect(coordinator.shouldShowOnboardingOnLaunch())
    }

    @Test("A superseded Selection cannot publish or cache a late local translation")
    func supersededLocal() async throws {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        env.accessibilitySelection = AccessibilitySelection(text: "Old selection")
        let local = FakeLocalEngine()
        let pending = SuspendedLocalResult()
        local.handler = { text, _ in
            if text == "Old selection" { return await pending.waitForResult() }
            return "新选区"
        }
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: RejectCloudProtocol.session()), localEngine: local)
        let event = SelectionEvent(trigger: .drag, mouseLocation: .zero)
        await coordinator.handleSelectionEvent(event)
        let first = Task { await coordinator.triggerBadgeClicked() }
        while !pending.isWaiting { await Task.yield() }

        env.accessibilitySelection = AccessibilitySelection(text: "New selection")
        await coordinator.handleSelectionEvent(event)
        await coordinator.triggerBadgeClicked()
        let expected = TranslationResult(sourceText: "New selection", translatedText: "新选区", direction: .zhCN, engine: .apple)
        #expect(coordinator.state == .translated(expected, .point(.zero)))
        pending.complete()
        await first.value
        #expect(coordinator.state == .translated(expected, .point(.zero)))
        #expect(coordinator.translationCache.get(sourceText: "Old selection", direction: .zhCN) == nil)
    }

}

@MainActor
final class FakeLocalEngine: LocalTranslationEngine {
    var readiness = LocalTranslationReadiness(englishToChinese: .installed, chineseToEnglish: .installed)
    var requests: [TranslationDirection] = []
    var handler: ((String, TranslationDirection) async throws -> String)?

    func checkReadiness() async -> LocalTranslationReadiness { readiness }

    func translate(text: String, direction: TranslationDirection) async throws -> String {
        requests.append(direction)
        if let handler { return try await handler(text, direction) }
        return direction == .zhCN ? "你好世界" : "Hello world"
    }
}

private final class RejectCloudProtocol: URLProtocol, @unchecked Sendable {
    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RejectCloudProtocol.self]
        return URLSession(configuration: config)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Issue.record("Unexpected Google request")
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

@MainActor
private final class SuspendedLocalResult {
    private var continuation: CheckedContinuation<String, Never>?
    var isWaiting: Bool { continuation != nil }

    func waitForResult() async -> String {
        await withCheckedContinuation { continuation = $0 }
    }

    func complete() {
        continuation?.resume(returning: "旧选区")
        continuation = nil
    }
}
