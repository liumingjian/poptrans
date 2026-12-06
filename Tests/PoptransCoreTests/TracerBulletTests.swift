import Foundation
import PoptransCore
import Testing

@Suite("Poptrans Tracer Bullet", .serialized)
struct TracerBulletTests {
    // MARK: - Slice 1: Translation Direction Detection

    @Test("Chinese-dominant selection routes to English")
    func chineseDominantRoutesToEnglish() {
        #expect(TranslationDirectionDetector.detect(for: "你好，世界！") == .en)
        #expect(TranslationDirectionDetector.detect(for: "这是一个 Swift 测试，包含少量 API。") == .en)
    }

    @Test("English, other languages, and English-heavy technical text route to Simplified Chinese")
    func nonChineseDominantRoutesToSimplifiedChinese() {
        #expect(TranslationDirectionDetector.detect(for: "Hello, world!") == .zhCN)
        #expect(TranslationDirectionDetector.detect(for: "Bonjour tout le monde") == .zhCN)
        #expect(TranslationDirectionDetector.detect(for: "URLSession timeoutIntervalForRequest 中文") == .zhCN)
        // Exactly 50% CJK is NOT > 50%, so it routes to zh-CN
        #expect(TranslationDirectionDetector.detect(for: "ab中文") == .zhCN)
    }

    // MARK: - Slice 2: Google Cloud Translation v2 HTTP Client (Seam 2)

    @Test("GoogleTranslationClient sends POST v2 JSON with format=text, target, and API key")
    func googleClientSendsExpectedV2RequestAndParsesResponse() async throws {
        StubURLProtocol.setHandler { request in
            let url = try #require(request.url)
            return StubURLProtocol.makeJSONResponse(
                url: url,
                statusCode: 200,
                body: #"{"data":{"translations":[{"translatedText":"你好，世界！"}]}}"#
            )
        }

        let client = GoogleTranslationClient(session: StubURLProtocol.makeSession())
        let result = try await client.translate(
            text: "Hello, world!",
            direction: .zhCN,
            apiKey: "AIzaSyExampleKey"
        )

        #expect(result == TranslationResult(
            sourceText: "Hello, world!",
            translatedText: "你好，世界！",
            direction: .zhCN
        ))

        let recorded = try #require(StubURLProtocol.recordedRequests.first)
        #expect(recorded.method == "POST")
        let components = try #require(recorded.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        #expect(components.scheme == "https")
        #expect(components.host == "translation.googleapis.com")
        #expect(components.path == "/language/translate/v2")
        #expect(components.queryItems?.first(where: { $0.name == "key" })?.value == "AIzaSyExampleKey")

        let payload = try #require(try recorded.jsonObject())
        #expect(payload["q"] as? String == "Hello, world!")
        #expect(payload["target"] as? String == "zh-CN")
        #expect(payload["format"] as? String == "text")
    }

    @Test("GoogleTranslationClient default session uses 6-second timeout")
    func googleClientDefaultSessionHasSixSecondTimeout() {
        let client = GoogleTranslationClient()
        #expect(client.timeoutInterval == 6.0)
    }

    @Test("GoogleTranslationClient maps timeout, invalid API key, and HTTP errors")
    func googleClientMapsErrors() async {
        let client = GoogleTranslationClient(session: StubURLProtocol.makeSession())

        // Timeout
        StubURLProtocol.setHandler { _ in
            throw URLError(.timedOut)
        }
        await #expect(throws: TranslationError.timeout) {
            _ = try await client.translate(text: "Hello", direction: .zhCN, apiKey: "key")
        }

        // Invalid API key (400 API key not valid)
        StubURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: request.url!,
                statusCode: 400,
                body: #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key."}}"#
            )
        }
        await #expect(throws: TranslationError.invalidAPIKey) {
            _ = try await client.translate(text: "Hello", direction: .zhCN, apiKey: "bad-key")
        }

        // HTTP 500 server error
        StubURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: request.url!,
                statusCode: 500,
                body: #"{"error":{"code":500,"message":"Internal error"}}"#
            )
        }
        await #expect(throws: TranslationError.httpError(statusCode: 500, message: "Internal error")) {
            _ = try await client.translate(text: "Hello", direction: .zhCN, apiKey: "key")
        }

        // Missing API key
        await #expect(throws: TranslationError.missingAPIKey) {
            _ = try await client.translate(text: "Hello", direction: .zhCN, apiKey: "   ")
        }
    }

    // MARK: - Slice 3A: End-to-End AX Selection -> Trigger Badge -> Click -> Translated

    @MainActor
    @Test("AX selection shows Trigger Badge without touching clipboard and clicking translates end-to-end")
    func endToEndAXSelectionToTranslatedCard() async throws {
        let env = FakeDesktopEnvironment()
        let selectionBounds = CGRect(x: 200, y: 500, width: 140, height: 22)
        env.accessibilitySelection = AccessibilitySelection(
            text: "Graceful degradation",
            bounds: selectionBounds
        )
        env.storedAPIKey = "AIzaSyLiveTestKey"

        StubURLProtocol.setHandler { request in
            let url = try #require(request.url)
            return StubURLProtocol.makeJSONResponse(
                url: url,
                statusCode: 200,
                body: #"{"data":{"translations":[{"translatedText":"优雅降级"}]}}"#
            )
        }

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: StubURLProtocol.makeSession())
        )
        var observedStates: [PresentationState] = []
        coordinator.onStateChange = { observedStates.append($0) }

        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 340, y: 510))
        )

        let expectedSnapshot = SelectionSnapshot(
            text: "Graceful degradation",
            sourceApp: env.frontmostApp
        )
        let expectedAnchor = AnchorRect(rect: selectionBounds)

        #expect(coordinator.state == .badgeVisible(expectedSnapshot, expectedAnchor))
        // Zero clipboard interaction on AX path
        #expect(env.snapshotPasteboardCallCount == 0)
        #expect(env.simulateCopyCallCount == 0)
        #expect(env.readPasteboardPlainTextCallCount == 0)

        await coordinator.triggerBadgeClicked()

        let expectedResult = TranslationResult(
            sourceText: "Graceful degradation",
            translatedText: "优雅降级",
            direction: .zhCN
        )
        #expect(coordinator.state == .translated(expectedResult, expectedAnchor))

        // Verify state progression went through badgeVisible -> loading -> translated
        #expect(observedStates == [
            .badgeVisible(expectedSnapshot, expectedAnchor),
            .loading(expectedSnapshot, .zhCN, expectedAnchor),
            .translated(expectedResult, expectedAnchor),
        ])

        // Verify HTTP request carried format=text, target=zh-CN, and Keychain API key
        let recorded = try #require(StubURLProtocol.recordedRequests.first)
        let components = try #require(recorded.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        #expect(components.queryItems?.first(where: { $0.name == "key" })?.value == "AIzaSyLiveTestKey")
        let payload = try #require(try recorded.jsonObject())
        #expect(payload["q"] as? String == "Graceful degradation")
        #expect(payload["target"] as? String == "zh-CN")
        #expect(payload["format"] as? String == "text")
    }

    @MainActor
    @Test("Double-click and triple-click AX selections fall back to mouse location when AX bounds are absent")
    func doubleAndTripleClickWithoutAXBoundsUseMouseAnchor() async {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(text: "代码审查", bounds: nil)

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: StubURLProtocol.makeSession())
        )

        let clickPoint = CGPoint(x: 420, y: 610)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: clickPoint)
        )
        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "代码审查", sourceApp: env.frontmostApp),
            .point(clickPoint)
        ))

        let triplePoint = CGPoint(x: 500, y: 640)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .tripleClick, mouseLocation: triplePoint)
        )
        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "代码审查", sourceApp: env.frontmostApp),
            .point(triplePoint)
        ))
    }

    // MARK: - Slice 3B: Chinese -> EN, Inline Error + Retry, Dismissal, Self-Window Isolation & Copy

    @MainActor
    @Test("Chinese selection translates to English with target=en")
    func chineseSelectionTranslatesToEnglishEndToEnd() async throws {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(text: "优雅降级")

        StubURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: request.url!,
                statusCode: 200,
                body: #"{"data":{"translations":[{"translatedText":"Graceful degradation"}]}}"#
            )
        }

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: StubURLProtocol.makeSession())
        )
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 100, y: 200))
        )
        await coordinator.triggerBadgeClicked()

        let recorded = try #require(StubURLProtocol.recordedRequests.first)
        let payload = try #require(try recorded.jsonObject())
        #expect(payload["target"] as? String == "en")
        #expect(payload["format"] as? String == "text")

        #expect(coordinator.state == .translated(
            TranslationResult(
                sourceText: "优雅降级",
                translatedText: "Graceful degradation",
                direction: .en
            ),
            .point(CGPoint(x: 100, y: 200))
        ))
    }

    @MainActor
    @Test("Timeout and invalid API key enter inline error state and Retry recovers to translated")
    func errorStateAndRetryRecovery() async throws {
        let env = FakeDesktopEnvironment()
        let anchorBounds = CGRect(x: 120, y: 340, width: 80, height: 20)
        env.accessibilitySelection = AccessibilitySelection(text: "Resilience", bounds: anchorBounds)

        StubURLProtocol.setHandler { _ in
            throw URLError(.timedOut)
        }

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: StubURLProtocol.makeSession())
        )
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 200, y: 350))
        )
        await coordinator.triggerBadgeClicked()

        guard case let .error(snapshot, direction, message, anchor) = coordinator.state else {
            Issue.record("Expected .error state after timeout, got \(coordinator.state)")
            return
        }
        #expect(snapshot.text == "Resilience")
        #expect(direction == .zhCN)
        #expect(message == TranslationError.unavailable(cloud: .timeout, local: .localUnsupportedOS).userMessage)
        #expect(anchor == AnchorRect(rect: anchorBounds))

        // Retry succeeds
        StubURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: request.url!,
                statusCode: 200,
                body: #"{"data":{"translations":[{"translatedText":"韧性"}]}}"#
            )
        }

        await coordinator.retryTranslation()

        #expect(coordinator.state == .translated(
            TranslationResult(sourceText: "Resilience", translatedText: "韧性", direction: .zhCN),
            AnchorRect(rect: anchorBounds)
        ))
    }

    @MainActor
    @Test("Missing API key enters inline error state without making any HTTP request")
    func missingAPIKeyShowsInlineErrorWithoutNetworkCall() async {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        env.accessibilitySelection = AccessibilitySelection(text: "Hello")
        StubURLProtocol.reset()

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: StubURLProtocol.makeSession())
        )
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 50, y: 60))
        )
        await coordinator.triggerBadgeClicked()

        guard case let .error(_, _, message, _) = coordinator.state else {
            Issue.record("Expected .error state when API key is missing, got \(coordinator.state)")
            return
        }
        #expect(message == TranslationError.unavailable(cloud: .missingAPIKey, local: .localUnsupportedOS).userMessage)
        #expect(StubURLProtocol.recordedRequests.isEmpty)
    }

    @MainActor
    @Test("Outside click and Esc immediately dismiss active badge or translation card to idle")
    func outsideClickAndEscapeDismissToIdle() async {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(text: "Dismiss me")

        StubURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: request.url!,
                statusCode: 200,
                body: #"{"data":{"translations":[{"translatedText":"关闭我"}]}}"#
            )
        }

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: StubURLProtocol.makeSession())
        )

        // Dismiss badge via Esc
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 10, y: 20))
        )
        #expect(coordinator.state != .idle)
        coordinator.handleDismissal(.escapeKey)
        #expect(coordinator.state == .idle)

        // Dismiss translated card via outside click
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 10, y: 20))
        )
        await coordinator.triggerBadgeClicked()
        #expect(coordinator.state != .idle)
        coordinator.handleDismissal(.outsideClick)
        #expect(coordinator.state == .idle)
    }

    @MainActor
    @Test("Selection events inside Poptrans's own panel are ignored and do not disturb open card")
    func ownWindowSelectionIsIgnored() async {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(text: "Keep open")

        StubURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: request.url!,
                statusCode: 200,
                body: #"{"data":{"translations":[{"translatedText":"保持打开"}]}}"#
            )
        }

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: StubURLProtocol.makeSession())
        )
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 10, y: 20))
        )
        await coordinator.triggerBadgeClicked()
        let openState = coordinator.state

        // Simulate user highlighting text inside the Translation Card itself
        env.accessibilitySelection = AccessibilitySelection(text: "保持")
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 15, y: 25), isFromOwnWindow: true)
        )
        #expect(coordinator.state == openState)

        // Copy chip writes only translated text
        #expect(coordinator.copyTranslatedText() == true)
        #expect(env.writtenPlainTexts == ["保持打开"])
    }

    @MainActor
    @Test("HTTP 403 invalid API key renders inline error inside coordinator without alert")
    func invalidAPIKeyEntersCoordinatorErrorState() async {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(text: "Unauthorized")

        StubURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: request.url!,
                statusCode: 403,
                body: #"{"error":{"code":403,"message":"The request is missing a valid API key."}}"#
            )
        }

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: StubURLProtocol.makeSession())
        )
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 40, y: 80))
        )
        await coordinator.triggerBadgeClicked()

        guard case let .error(snapshot, direction, message, _) = coordinator.state else {
            Issue.record("Expected .error state on HTTP 403, got \(coordinator.state)")
            return
        }
        #expect(snapshot.text == "Unauthorized")
        #expect(direction == .zhCN)
        #expect(message == TranslationError.unavailable(cloud: .invalidAPIKey, local: .localUnsupportedOS).userMessage)
    }
}
