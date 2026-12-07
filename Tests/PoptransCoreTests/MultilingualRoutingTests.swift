import CoreGraphics
import Foundation
import os
import PoptransCore
import Testing

/// Suite-local Seam 2 `URLProtocol` stub so `MultilingualRoutingTests` never races with other
/// Swift Testing suites running in parallel.
private final class MultilingualStubURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (RecordedHTTPRequest) throws -> (HTTPURLResponse, Data)

    private struct State {
        var handler: Handler?
        var recordedRequests: [RecordedHTTPRequest] = []
    }

    private static let lock = OSAllocatedUnfairLock(initialState: State())

    static func setHandler(_ handler: @escaping Handler) {
        lock.withLock { state in
            state.handler = handler
            state.recordedRequests = []
        }
    }

    static var recordedRequests: [RecordedHTTPRequest] {
        lock.withLock { $0.recordedRequests }
    }

    static func makeSession(timeout: TimeInterval = 6.0) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MultilingualStubURLProtocol.self]
        config.timeoutIntervalForRequest = timeout
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let recorded = RecordedHTTPRequest(
            url: request.url,
            method: request.httpMethod,
            headers: request.allHTTPHeaderFields ?? [:],
            body: Self.readBody(from: request)
        )

        let handler: Handler? = Self.lock.withLock { state in
            state.recordedRequests.append(recorded)
            return state.handler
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

    private static func readBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data.isEmpty ? nil : data
    }
}

@Suite("Multilingual Routing, Google Source Detection & Localized Badges", .serialized)
@MainActor
struct MultilingualRoutingTests {
    private func makeCoordinator(
        env: FakeDesktopEnvironment = FakeDesktopEnvironment(),
        allowanceStore: CloudTranslationAllowanceStore = .testConfirmed()
    ) -> (PoptransCoordinator, FakeDesktopEnvironment) {
        let coordinator = PoptransCoordinator(
            environment: env,
            allowanceStore: allowanceStore,
            translationClient: GoogleTranslationClient(session: MultilingualStubURLProtocol.makeSession())
        )
        return (coordinator, env)
    }

    private func selectAndTranslate(
        _ text: String,
        coordinator: PoptransCoordinator,
        env: FakeDesktopEnvironment
    ) async {
        env.accessibilitySelection = AccessibilitySelection(text: text, bounds: nil)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 200, y: 400))
        )
        await coordinator.triggerBadgeClicked()
    }

    private func installTranslator(
        detectedLanguage: @escaping @Sendable (String, String) -> String? = { _, _ in nil }
    ) {
        MultilingualStubURLProtocol.setHandler { request in
            let url = try #require(request.url)
            let payload = try #require(try request.jsonObject())
            let source = payload["q"] as? String ?? ""
            let target = payload["target"] as? String ?? ""
            var translation: [String: Any] = ["translatedText": "[\(target)] \(source)"]
            if let detected = detectedLanguage(source, target) {
                translation["detectedSourceLanguage"] = detected
            }
            let bodyData = try JSONSerialization.data(withJSONObject: [
                "data": ["translations": [translation]],
            ])
            return StubURLProtocol.makeJSONResponse(
                url: url,
                statusCode: 200,
                body: String(decoding: bodyData, as: UTF8.self)
            )
        }
    }

    // MARK: - Slice 1: Japanese Kana vs Isolated Kana Quote in Chinese Prose

    @Test("Kana-bearing Japanese routes to zh-CN even when Kanji exceed 50%, while isolated Kana quotes in Chinese prose route to en")
    func kanaRoutingAndIsolatedChineseProseQuote() async throws {
        installTranslator()
        let (coordinator, env) = makeCoordinator()

        let japaneseSelections = [
            "日本語の翻訳",
            "今日は天気がいい",
            "国際連合安全保障理事会の決議",
        ]
        for text in japaneseSelections {
            await selectAndTranslate(text, coordinator: coordinator, env: env)
            let payload = try #require(try MultilingualStubURLProtocol.recordedRequests.last?.jsonObject())
            #expect(payload["target"] as? String == "zh-CN", "Expected zh-CN for \(text)")
            #expect(payload["source"] == nil, "Google v2 request must omit source for \(text)")
            coordinator.dismiss()
        }

        let chineseProseQuotingKana = [
            "他说了「ありがとう」之后就走了，我们继续讨论今天的架构设计方案吧。",
            "日语里的「の」相当于中文的「的」，非常常见。",
        ]
        for text in chineseProseQuotingKana {
            await selectAndTranslate(text, coordinator: coordinator, env: env)
            let payload = try #require(try MultilingualStubURLProtocol.recordedRequests.last?.jsonObject())
            #expect(payload["target"] as? String == "en", "Expected en for \(text)")
            #expect(payload["source"] == nil, "Google v2 request must omit source for \(text)")
            coordinator.dismiss()
        }
    }

    // MARK: - Slice 2: Pure-Kanji Japanese vs Simplified/Traditional Chinese & Mixed Chinese+Code

    @Test("Pure-Kanji Japanese routes to zh-CN while Simplified Chinese, Traditional Chinese, mixed Chinese+code, and 2-char homographs route to en")
    func pureKanjiJapaneseVsChineseAndMixedCode() async throws {
        installTranslator()
        let (coordinator, env) = makeCoordinator()

        let pureKanjiJapanese = [
            "東京都渋谷区",
            "経済産業省",
            "新幹線",
        ]
        for text in pureKanjiJapanese {
            await selectAndTranslate(text, coordinator: coordinator, env: env)
            let payload = try #require(try MultilingualStubURLProtocol.recordedRequests.last?.jsonObject())
            #expect(payload["target"] as? String == "zh-CN", "Expected zh-CN for \(text)")
            #expect(payload["source"] == nil)
            coordinator.dismiss()
        }

        let chineseSelections = [
            "你好，世界！",
            "繁體中文介面設定",
            "今天学习了 Swift 的 async/await 并发模型",
            "使用 URLSession 发送 POST 请求并解析 JSON 响应",
            "手紙",
            "大学",
        ]
        for text in chineseSelections {
            await selectAndTranslate(text, coordinator: coordinator, env: env)
            let payload = try #require(try MultilingualStubURLProtocol.recordedRequests.last?.jsonObject())
            #expect(payload["target"] as? String == "en", "Expected en for \(text)")
            #expect(payload["source"] == nil)
            coordinator.dismiss()
        }
    }

    // MARK: - Slice 3: Korean, Non-Chinese Scripts, and English-Heavy Technical Snippets

    @Test("Korean (Hangul and Hanja-mixed), European, Cyrillic, Arabic, Thai, Vietnamese, and English-heavy code route to zh-CN")
    func nonChineseScriptsAndEnglishHeavyCodeRouteToSimplifiedChinese() async throws {
        installTranslator()
        let (coordinator, env) = makeCoordinator()

        let nonChineseSelections = [
            "Hello, world!",
            "안녕하세요",
            "韓國語 漢字 混用 문장",
            "Bonjour tout le monde",
            "Guten Tag, wie geht es Ihnen?",
            "Hola, ¿cómo estás?",
            "Привет, мир!",
            "مرحبا بالعالم",
            "สวัสดีชาวโลก",
            "Xin chào thế giới",
            "URLSession timeoutIntervalForRequest 中文",
            "In Swift, async/await simplifies concurrency (并发)",
            "ab中文",
        ]

        for text in nonChineseSelections {
            await selectAndTranslate(text, coordinator: coordinator, env: env)
            let payload = try #require(try MultilingualStubURLProtocol.recordedRequests.last?.jsonObject())
            #expect(payload["target"] as? String == "zh-CN", "Expected zh-CN for \(text)")
            #expect(payload["source"] == nil)
            coordinator.dismiss()
        }
    }

    // MARK: - Slice 4: Google detectedSourceLanguage Decoding & Localized Chinese Badges

    @Test("Loading and pre-detection error show 自动 → 中文 or 中文 → 英文, then update to localized Chinese Source Language after Google responds")
    func googleDetectedSourceLanguageAndLocalizedBadges() async throws {
        let cases: [(text: String, reportedCode: String, expectedNormalized: String, expectedLoadingBadge: String, expectedTranslatedBadge: String)] = [
            ("Hello, world!", "en", "en", "自动 → 中文", "英语 → 中文"),
            ("Good morning", "en_US", "en-US", "自动 → 中文", "英语 → 中文"),
            ("日本語の翻訳", "ja", "ja", "自动 → 中文", "日语 → 中文"),
            ("Bonjour tout le monde", "fr", "fr", "自动 → 中文", "法语 → 中文"),
            ("Привет, мир!", "ru", "ru", "自动 → 中文", "俄语 → 中文"),
            ("안녕하세요", "ko", "ko", "自动 → 中文", "韩语 → 中文"),
            ("مرحبا بالعالم", "ar", "ar", "自动 → 中文", "阿拉伯语 → 中文"),
            ("สวัสดีชาวโลก", "th", "th", "自动 → 中文", "泰语 → 中文"),
            ("你好，世界！", "zh-CN", "zh-CN", "中文 → 英文", "中文 → 英文"),
            ("繁體中文介面設定", "zh-TW", "zh-TW", "中文 → 英文", "中文 → 英文"),
        ]

        let (coordinator, env) = makeCoordinator()
        var loadingDirections: [TranslationDirection] = []
        coordinator.onStateChange = { state in
            if case let .loading(_, direction, _) = state {
                loadingDirections.append(direction)
            }
        }

        for item in cases {
            loadingDirections.removeAll()
            installTranslator { _, _ in item.reportedCode }
            await selectAndTranslate(item.text, coordinator: coordinator, env: env)

            let loadingDirection = try #require(loadingDirections.first, "Expected .loading state for \(item.text)")
            #expect(loadingDirection.badgeLabel == item.expectedLoadingBadge)

            guard case let .translated(result, _) = coordinator.state else {
                Issue.record("Expected .translated state for \(item.text), got \(coordinator.state)")
                continue
            }
            #expect(result.detectedSourceLanguage == item.expectedNormalized)
            #expect(result.badgeLabel == item.expectedTranslatedBadge)
            #expect(result.engineLabel == "Google 翻译")
            coordinator.dismiss()
        }

        // Pre-detection error state also uses 自动 → 中文 (or 中文 → 英文)
        MultilingualStubURLProtocol.setHandler { _ in throw URLError(.timedOut) }
        await selectAndTranslate("Bonjour", coordinator: coordinator, env: env)
        guard case let .error(_, zhErrorDirection, _, _) = coordinator.state else {
            Issue.record("Expected .error state after timeout")
            return
        }
        #expect(zhErrorDirection.badgeLabel == "自动 → 中文")
        coordinator.dismiss()

        await selectAndTranslate("你好世界", coordinator: coordinator, env: env)
        guard case let .error(_, enErrorDirection, _, _) = coordinator.state else {
            Issue.record("Expected .error state after timeout for Chinese")
            return
        }
        #expect(enErrorDirection.badgeLabel == "中文 → 英文")
    }

    // MARK: - Slice 5: Fallback Badge for Omitted, Unformattable, or Same-Language Simplified Chinese Source

    @Test("Missing, unformattable, pseudo-language, or Simplified Chinese source codes on zh-CN selections fall back to 自动 → 中文")
    func badgeFallsBackToAutoWhenSourceUnusableOrSameLanguage() async throws {
        let fallbackCodes: [String?] = [
            nil,
            "",
            "   ",
            "und",
            "zxx",
            "mul",
            "root",
            "zzz",
            "123",
            "???",
            "zh",
            "zh-CN",
            "zh_CN",
            "zh-Hans",
            "zh-Hans-CN",
            "zh-SG",
        ]

        let (coordinator, env) = makeCoordinator()
        for (index, reportedCode) in fallbackCodes.enumerated() {
            installTranslator { _, _ in reportedCode }
            await selectAndTranslate("Fallback sample \(index)", coordinator: coordinator, env: env)
            guard case let .translated(result, _) = coordinator.state else {
                Issue.record("Expected .translated state for fallback case \(String(describing: reportedCode))")
                continue
            }
            #expect(result.badgeLabel == "自动 → 中文", "Expected 自动 → 中文 for \(String(describing: reportedCode)), got \(result.badgeLabel)")
            #expect(result.badgeLabel != "中文 → 中文")
            coordinator.dismiss()
        }

        // Traditional Chinese reported on a zh-CN-targeted mixed selection must not show 中文 → 中文
        for traditionalCode in ["zh-TW", "zh-Hant", "zh-HK"] {
            installTranslator { _, _ in traditionalCode }
            await selectAndTranslate("Traditional sample \(traditionalCode)", coordinator: coordinator, env: env)
            guard case let .translated(result, _) = coordinator.state else {
                Issue.record("Expected .translated state for \(traditionalCode)")
                continue
            }
            #expect(result.badgeLabel == "繁体中文 → 中文")
            #expect(result.badgeLabel != "中文 → 中文")
            coordinator.dismiss()
        }
    }

    // MARK: - Slice 6: Translation Cache Retains Detected Source Language & Engine Attribution

    @Test("Translation Cache hits retain detectedSourceLanguage, localized badge, and cached Google attribution with zero network or allowance cost")
    func translationCacheRetainsDetectedSourceLanguageAndAttribution() async throws {
        installTranslator { source, _ in
            source.contains("日本語") ? "ja" : "fr"
        }
        let allowance = CloudTranslationAllowanceStore.testConfirmed()
        let (coordinator, env) = makeCoordinator(allowanceStore: allowance)

        await selectAndTranslate("日本語の翻訳", coordinator: coordinator, env: env)
        guard case let .translated(firstResult, _) = coordinator.state else {
            Issue.record("Expected initial Japanese translation")
            return
        }
        #expect(firstResult.detectedSourceLanguage == "ja")
        #expect(firstResult.badgeLabel == "日语 → 中文")
        #expect(firstResult.engineLabel == "Google 翻译")
        #expect(MultilingualStubURLProtocol.recordedRequests.count == 1)
        let usageAfterFirst = allowance.snapshot.used
        #expect(usageAfterFirst == "日本語の翻訳".unicodeScalars.count)

        // Dismiss and re-select (with surrounding whitespace) -> cache hit
        coordinator.dismiss()
        await selectAndTranslate("  日本語の翻訳 \n", coordinator: coordinator, env: env)
        guard case let .translated(cachedResult, _) = coordinator.state else {
            Issue.record("Expected cached Japanese translation")
            return
        }
        #expect(cachedResult.isCached)
        #expect(cachedResult.detectedSourceLanguage == "ja")
        #expect(cachedResult.badgeLabel == "日语 → 中文")
        #expect(cachedResult.engineLabel == "Google 翻译 · 缓存")
        #expect(MultilingualStubURLProtocol.recordedRequests.count == 1)
        #expect(allowance.snapshot.used == usageAfterFirst)

        // Second language also cached independently with its own Source Language
        coordinator.dismiss()
        await selectAndTranslate("Bonjour tout le monde", coordinator: coordinator, env: env)
        coordinator.dismiss()
        await selectAndTranslate("Bonjour tout le monde", coordinator: coordinator, env: env)
        guard case let .translated(cachedFrench, _) = coordinator.state else {
            Issue.record("Expected cached French translation")
            return
        }
        #expect(cachedFrench.isCached)
        #expect(cachedFrench.detectedSourceLanguage == "fr")
        #expect(cachedFrench.badgeLabel == "法语 → 中文")
        #expect(cachedFrench.engineLabel == "Google 翻译 · 缓存")
        #expect(MultilingualStubURLProtocol.recordedRequests.count == 2)
    }

    // MARK: - Slice 7: Cloud Allowance Counting, Billing-Month Reset, & Connectivity Test Invariance

    @Test("Multilingual Google requests preserve exact code-point allowance counting, billing-month reset, and connectivity test contract")
    func multilingualRequestsPreserveAllowanceAndConnectivityContract() async throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("poptrans-multilingual-allowance-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: storeURL) }

        var now = try #require(ISO8601DateFormatter().date(from: "2026-03-31T20:00:00Z"))
        let allowance = CloudTranslationAllowanceStore(fileURL: storeURL, now: { now })
        try allowance.setLimit(16)

        installTranslator { source, _ in
            if source == "Hello" { return "en" }
            if source.contains("東京都") { return "ja" }
            return "ru"
        }
        let (coordinator, env) = makeCoordinator(allowanceStore: allowance)

        // Connectivity test reserves 5 scalars ("Hello"), omits "source", and decodes detectedSourceLanguage
        let connectivity = await coordinator.testAPIConnectivity(apiKey: "live-key")
        guard case let .success(connectivityResult) = connectivity else {
            Issue.record("Expected connectivity test to succeed, got \(connectivity)")
            return
        }
        #expect(connectivityResult.detectedSourceLanguage == "en")
        #expect(connectivityResult.badgeLabel == "英语 → 中文")
        #expect(allowance.snapshot.used == 5)
        let connPayload = try #require(try MultilingualStubURLProtocol.recordedRequests.first?.jsonObject())
        #expect(connPayload["q"] as? String == "Hello")
        #expect(connPayload["target"] as? String == "zh-CN")
        #expect(connPayload["format"] as? String == "text")
        #expect(connPayload["source"] == nil)

        // Japanese pure-Kanji (6 scalars) -> total used = 11
        await selectAndTranslate("東京都渋谷区", coordinator: coordinator, env: env)
        #expect(allowance.snapshot.used == 11)
        coordinator.dismiss()

        // Oversized Russian selection (12 scalars > 5 remaining) is blocked without HTTP call
        await selectAndTranslate("Привет, мир!", coordinator: coordinator, env: env)
        #expect(MultilingualStubURLProtocol.recordedRequests.count == 2)
        guard case .error = coordinator.state else {
            Issue.record("Expected allowance error for oversized Russian selection")
            return
        }
        coordinator.dismiss()

        // Cross Pacific billing-month boundary -> allowance resets to 0 and Russian selection succeeds
        now = try #require(ISO8601DateFormatter().date(from: "2026-04-01T07:00:01Z"))
        await selectAndTranslate("Привет, мир!", coordinator: coordinator, env: env)
        guard case let .translated(russianResult, _) = coordinator.state else {
            Issue.record("Expected Russian translation after billing-month reset, got \(coordinator.state)")
            return
        }
        #expect(russianResult.detectedSourceLanguage == "ru")
        #expect(russianResult.badgeLabel == "俄语 → 中文")
        #expect(allowance.snapshot.used == "Привет, мир!".unicodeScalars.count)
    }
}
