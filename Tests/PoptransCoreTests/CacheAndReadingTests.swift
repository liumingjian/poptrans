import CoreGraphics
import Foundation
import os
import PoptransCore
import Testing

/// Suite-local Seam 2 `URLProtocol` stub so `CacheAndReadingTests` never races with other
/// top-level Swift Testing suites that share `StubURLProtocol` concurrently.
private final class CacheTestURLProtocol: URLProtocol, @unchecked Sendable {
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
        config.protocolClasses = [CacheTestURLProtocol.self]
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

@Suite("Translation Cache, Reading Ergonomics & Translation-Only Copy", .serialized)
struct CacheAndReadingTests {
    // MARK: - Helpers

    @MainActor
    private func makeCoordinator(env: FakeDesktopEnvironment) -> PoptransCoordinator {
        PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: CacheTestURLProtocol.makeSession())
        )
    }

    @MainActor
    private func selectAndTranslate(
        _ text: String,
        at point: CGPoint = CGPoint(x: 200, y: 500),
        coordinator: PoptransCoordinator,
        env: FakeDesktopEnvironment
    ) async {
        env.accessibilitySelection = AccessibilitySelection(text: text, bounds: nil)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: point)
        )
        await coordinator.triggerBadgeClicked()
    }

    private func installEchoTranslator() {
        CacheTestURLProtocol.setHandler { request in
            let url = try #require(request.url)
            let payload = try #require(try request.jsonObject())
            let source = payload["q"] as? String ?? ""
            let target = payload["target"] as? String ?? "zh-CN"
            let translated = "[\(target)] \(source)"
            let bodyData = try JSONSerialization.data(withJSONObject: [
                "data": [
                    "translations": [
                        ["translatedText": translated],
                    ],
                ],
            ])
            let body = String(decoding: bodyData, as: UTF8.self)
            return StubURLProtocol.makeJSONResponse(url: url, statusCode: 200, body: body)
        }
    }

    // MARK: - Slice 1: Cache Hit Bypasses HTTP Network

    @MainActor
    @Test("Repeated translation hits in-memory Translation Cache with zero redundant HTTP requests")
    func repeatedTranslationHitsCacheWithZeroHTTPRequests() async throws {
        let env = FakeDesktopEnvironment()
        installEchoTranslator()
        let coordinator = makeCoordinator(env: env)

        let firstPoint = CGPoint(x: 180, y: 420)
        await selectAndTranslate("Graceful degradation", at: firstPoint, coordinator: coordinator, env: env)

        let expectedResult = TranslationResult(
            sourceText: "Graceful degradation",
            translatedText: "[zh-CN] Graceful degradation",
            direction: .zhCN
        )
        #expect(coordinator.state == .translated(expectedResult, .point(firstPoint)))
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)

        // Dismiss and re-select the same text at a new anchor
        coordinator.handleDismissal(.escapeKey)
        #expect(coordinator.state == .idle)

        var observedStates: [PresentationState] = []
        coordinator.onStateChange = { observedStates.append($0) }

        let secondPoint = CGPoint(x: 520, y: 310)
        await selectAndTranslate("Graceful degradation", at: secondPoint, coordinator: coordinator, env: env)

        // Served immediately from cache at the new anchor without entering .loading or issuing HTTP
        #expect(coordinator.state == .translated(expectedResult.asCached(), .point(secondPoint)))
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(observedStates == [
            .badgeVisible(
                SelectionSnapshot(text: "Graceful degradation", sourceApp: env.frontmostApp),
                .point(secondPoint)
            ),
            .translated(expectedResult.asCached(), .point(secondPoint)),
        ])
    }

    // MARK: - Slice 2: Normalized Source Text & Direction Keying

    @MainActor
    @Test("Cache keys normalize surrounding whitespace and keep Translation Directions distinct")
    func cacheKeysNormalizeWhitespaceAndSeparateDirections() async {
        let env = FakeDesktopEnvironment()
        installEchoTranslator()
        let coordinator = makeCoordinator(env: env)

        // First selection with surrounding whitespace -> normalized & cached under (zh-CN)
        await selectAndTranslate("  Idempotent sync \n", coordinator: coordinator, env: env)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(coordinator.translationCache.count == 1)

        // Re-selecting trimmed form hits cache
        coordinator.handleDismissal(.escapeKey)
        await selectAndTranslate("Idempotent sync", coordinator: coordinator, env: env)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)

        // Chinese selection routes to .en and gets its own cache entry
        coordinator.handleDismissal(.escapeKey)
        await selectAndTranslate("  幂等同步  ", coordinator: coordinator, env: env)
        #expect(CacheTestURLProtocol.recordedRequests.count == 2)
        #expect(coordinator.translationCache.count == 2)

        // Same Chinese text without whitespace hits cache
        coordinator.handleDismissal(.escapeKey)
        await selectAndTranslate("幂等同步", coordinator: coordinator, env: env)
        #expect(CacheTestURLProtocol.recordedRequests.count == 2)

        // Verify direct normalized lookup and distinct direction separation on the cache boundary
        #expect(coordinator.translationCache.get(sourceText: "\tIdempotent sync\n", direction: .zhCN)?.translatedText == "[zh-CN] Idempotent sync")
        #expect(coordinator.translationCache.get(sourceText: "Idempotent sync", direction: .en) == nil)
    }

    // MARK: - Slice 3: 100-Entry LRU Eviction & Recency Promotion

    @MainActor
    @Test("Translation Cache enforces 100-entry LRU capacity and promotes hits before evicting oldest unused item")
    func translationCacheEnforces100EntryLRUAndPromotesHits() async {
        let env = FakeDesktopEnvironment()
        installEchoTranslator()
        let coordinator = makeCoordinator(env: env)
        #expect(coordinator.translationCache.capacity == 100)

        // Fill cache to exact 100-item capacity
        for index in 1...100 {
            await selectAndTranslate("term-\(index)", coordinator: coordinator, env: env)
            coordinator.handleDismissal(.escapeKey)
        }
        #expect(CacheTestURLProtocol.recordedRequests.count == 100)
        #expect(coordinator.translationCache.count == 100)

        // Touch term-1 so it becomes Most Recently Used; term-2 is now Least Recently Used
        await selectAndTranslate("term-1", coordinator: coordinator, env: env)
        coordinator.handleDismissal(.escapeKey)
        #expect(CacheTestURLProtocol.recordedRequests.count == 100)

        // Insert 101st item -> must evict term-2 (LRU), keeping term-1
        await selectAndTranslate("term-101", coordinator: coordinator, env: env)
        coordinator.handleDismissal(.escapeKey)
        #expect(CacheTestURLProtocol.recordedRequests.count == 101)
        #expect(coordinator.translationCache.count == 100)

        // term-1 must still be cached (0 additional HTTP requests)
        await selectAndTranslate("term-1", coordinator: coordinator, env: env)
        coordinator.handleDismissal(.escapeKey)
        #expect(CacheTestURLProtocol.recordedRequests.count == 101)

        // term-2 must have been evicted (triggers a fresh HTTP request)
        await selectAndTranslate("term-2", coordinator: coordinator, env: env)
        #expect(CacheTestURLProtocol.recordedRequests.count == 102)
        #expect(coordinator.translationCache.count == 100)
    }

    // MARK: - Slice 4: Errors Never Cached & Session-Only In-Memory Guarantee

    @MainActor
    @Test("Failed translations are never cached; Retry recovery caches only successful results")
    func failedTranslationsAreNeverCachedAndRetryCachesSuccess() async {
        let env = FakeDesktopEnvironment()
        let coordinator = makeCoordinator(env: env)

        // First attempt times out
        CacheTestURLProtocol.setHandler { _ in
            throw URLError(.timedOut)
        }
        await selectAndTranslate("Transient outage", coordinator: coordinator, env: env)
        guard case .error = coordinator.state else {
            Issue.record("Expected .error state after timeout, got \(coordinator.state)")
            return
        }
        #expect(coordinator.translationCache.count == 0)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)

        // Second attempt (dismiss + re-select) returns HTTP 500 -> still must not be cached
        coordinator.handleDismissal(.escapeKey)
        CacheTestURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: request.url!,
                statusCode: 500,
                body: #"{"error":{"code":500,"message":"Backend unavailable"}}"#
            )
        }
        await selectAndTranslate("Transient outage", coordinator: coordinator, env: env)
        guard case .error = coordinator.state else {
            Issue.record("Expected .error state after HTTP 500, got \(coordinator.state)")
            return
        }
        #expect(coordinator.copyTranslatedText() == false)
        #expect(env.writtenPlainTexts.isEmpty)
        #expect(coordinator.translationCache.count == 0)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)

        // Retry succeeds -> result is cached
        installEchoTranslator()
        await coordinator.retryTranslation()
        #expect(coordinator.state == .translated(
            TranslationResult(
                sourceText: "Transient outage",
                translatedText: "[zh-CN] Transient outage",
                direction: .zhCN
            ),
            .point(CGPoint(x: 200, y: 500))
        ))
        #expect(coordinator.translationCache.count == 1)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)

        // Next selection of the same text hits the cache with zero outbound HTTP requests
        coordinator.handleDismissal(.escapeKey)
        await selectAndTranslate("Transient outage", coordinator: coordinator, env: env)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
    }

    @MainActor
    @Test("Translation Cache is strictly session-only in memory and clears on new session")
    func translationCacheIsSessionOnlyWithZeroPersistence() async {
        let env = FakeDesktopEnvironment()
        installEchoTranslator()

        let firstSession = makeCoordinator(env: env)
        await selectAndTranslate("Ephemeral session entry", coordinator: firstSession, env: env)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(firstSession.translationCache.count == 1)

        // A fresh coordinator sharing the same DesktopEnvironment simulates app relaunch:
        // nothing was persisted to disk or environment, so it must call HTTP again.
        let relaunchedSession = makeCoordinator(env: env)
        #expect(relaunchedSession.translationCache.count == 0)
        await selectAndTranslate("Ephemeral session entry", coordinator: relaunchedSession, env: env)
        #expect(CacheTestURLProtocol.recordedRequests.count == 2)
    }

    // MARK: - Slice 5: Translation-Only Copy Behavior

    @MainActor
    @Test("Copy chip writes only translated text (never original) and no-ops outside translated state")
    func copyWritesOnlyTranslatedTextAndNoOpsOutsideTranslatedState() async {
        let env = FakeDesktopEnvironment()
        CacheTestURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: request.url!,
                statusCode: 200,
                body: #"{"data":{"translations":[{"translatedText":"每个同步步骤都必须保持幂等。"}]}}"#
            )
        }
        let coordinator = makeCoordinator(env: env)

        // Idle -> copy must no-op
        #expect(coordinator.copyTranslatedText() == false)
        #expect(env.writtenPlainTexts.isEmpty)

        // Badge visible -> copy must no-op
        env.accessibilitySelection = AccessibilitySelection(
            text: "Every sync step must remain idempotent.",
            bounds: nil
        )
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 150, y: 400))
        )
        #expect(coordinator.copyTranslatedText() == false)
        #expect(env.writtenPlainTexts.isEmpty)

        // Translated -> copies ONLY translatedText, keeps card open
        await coordinator.triggerBadgeClicked()
        let openCardState = coordinator.state
        #expect(coordinator.copyTranslatedText() == true)
        #expect(env.writtenPlainTexts == ["每个同步步骤都必须保持幂等。"])
        #expect(env.writtenPlainTexts.allSatisfy { !$0.contains("Every sync step") })
        #expect(coordinator.state == openCardState)

        // Cache-hit card -> also copies ONLY translatedText with 0 extra HTTP requests
        coordinator.handleDismissal(.escapeKey)
        await selectAndTranslate("Every sync step must remain idempotent.", coordinator: coordinator, env: env)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(coordinator.copyTranslatedText() == true)
        #expect(env.writtenPlainTexts == [
            "每个同步步骤都必须保持幂等。",
            "每个同步步骤都必须保持幂等。",
        ])
    }

    // MARK: - Slice 6: Self-Selection Suppression & Card Reading Stability

    @MainActor
    @Test("Selecting text, scrolling, or pressing Cmd+C inside Translation Card neither dismisses nor re-triggers capture")
    func readingAndPartialSelectionInsideCardDoNotDismissOrRetrigger() async {
        let env = FakeDesktopEnvironment()
        installEchoTranslator()
        let coordinator = makeCoordinator(env: env)

        let source = "Line one of a long source paragraph.\nLine two with details.\nLine three continues.\nLine four overflows."
        await selectAndTranslate(source, at: CGPoint(x: 240, y: 480), coordinator: coordinator, env: env)
        let openState = coordinator.state
        let initialAXReads = env.readAccessibilitySelectionCallCount
        let initialSnapshots = env.snapshotPasteboardCallCount
        let initialCopies = env.simulateCopyCallCount

        // Drag, double-click, and triple-click inside the Translation Card itself
        for trigger in [SelectionTriggerKind.drag, .doubleClick, .tripleClick] {
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: trigger, mouseLocation: CGPoint(x: 260, y: 500), isFromOwnWindow: true)
            )
            #expect(coordinator.state == openState)
        }

        // Even if macOS reports Poptrans itself as frontmost while the user selects inside the card
        env.frontmostApp = AppIdentity(bundleIdentifier: env.ownBundleID, localizedName: "Poptrans")
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 265, y: 505), isFromOwnWindow: false)
        )
        #expect(coordinator.state == openState)

        // Zero side effects on AX or clipboard during self-selection
        #expect(env.readAccessibilitySelectionCallCount == initialAXReads)
        #expect(env.snapshotPasteboardCallCount == initialSnapshots)
        #expect(env.simulateCopyCallCount == initialCopies)

        // Pressing Cmd+C (.keyPress) or scrolling long text (.scroll) keeps the card open
        coordinator.handleDismissal(.keyPress)
        #expect(coordinator.state == openState)
        coordinator.handleDismissal(.scroll)
        #expect(coordinator.state == openState)
    }
}

extension CacheAndReadingTests {
    @MainActor
    @Test("Allowance applies to Selection, cache hit, and connection test at exact boundaries")
    func allowanceAppliesToGoogleEntryPoints() async throws {
        let env = FakeDesktopEnvironment()
        installEchoTranslator()
        let coordinator = makeCoordinator(env: env)
        try coordinator.allowanceStore.setLimit(100)

        await selectAndTranslate(String(repeating: "a", count: 101), coordinator: coordinator, env: env)
        #expect(CacheTestURLProtocol.recordedRequests.isEmpty)
        guard case let .error(_, _, message, _) = coordinator.state else {
            Issue.record("Expected oversized Selection error")
            return
        }
        #expect(message == TranslationError.unavailable(cloud: .cloudAllowance(.insufficientRemaining(100)), local: .localUnsupportedOS).userMessage)
        await coordinator.retryTranslation()
        #expect(CacheTestURLProtocol.recordedRequests.isEmpty)

        coordinator.dismiss()
        let exact = String(repeating: "a", count: 100)
        await selectAndTranslate(exact, coordinator: coordinator, env: env)
        #expect(coordinator.allowanceStore.snapshot.used == 100)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        guard case let .translated(result, _) = coordinator.state else {
            Issue.record("Expected admitted translation")
            return
        }
        #expect(result.engineLabel == "Google 翻译")
        coordinator.dismiss()
        await selectAndTranslate(exact, coordinator: coordinator, env: env)
        guard case let .translated(cached, _) = coordinator.state else {
            Issue.record("Expected cached translation")
            return
        }
        #expect(cached.engineLabel == "Google 翻译 · 缓存")
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(coordinator.allowanceStore.snapshot.used == 100)
        #expect(await coordinator.testAPIConnectivity(apiKey: "test-key") == .failure(.cloudAllowance(.exhausted)))
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
    }

    @MainActor
    @Test("Failed Google requests retain reservations and retries use remaining allowance")
    func failedRequestsRetainReservations() async throws {
        let env = FakeDesktopEnvironment()
        let coordinator = makeCoordinator(env: env)
        try coordinator.allowanceStore.setLimit(8)
        CacheTestURLProtocol.setHandler { _ in throw URLError(.timedOut) }
        await selectAndTranslate("Hi!!", coordinator: coordinator, env: env)
        #expect(coordinator.allowanceStore.snapshot.used == 4)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        await coordinator.retryTranslation()
        #expect(coordinator.allowanceStore.snapshot.used == 8)
        #expect(CacheTestURLProtocol.recordedRequests.count == 2)
        await coordinator.retryTranslation()
        #expect(CacheTestURLProtocol.recordedRequests.count == 2)
        #expect(coordinator.allowanceStore.snapshot.used == 8)
    }

    @MainActor
    @Test("Google connection test reserves actual text and recognizes quota errors")
    func connectivityQuotaErrorRetainsReservation() async throws {
        let coordinator = makeCoordinator(env: FakeDesktopEnvironment())
        try coordinator.allowanceStore.setLimit(5)
        CacheTestURLProtocol.setHandler { request in
            return StubURLProtocol.makeJSONResponse(
                url: request.url!, statusCode: 403,
                body: #"{"error":{"code":403,"message":"Daily Limit Exceeded","errors":[{"reason":"dailyLimitExceeded"}]}}"#
            )
        }
        #expect(await coordinator.testAPIConnectivity(apiKey: "test-key") == .failure(.quotaExceeded))
        #expect(coordinator.allowanceStore.snapshot.used == 5)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(try CacheTestURLProtocol.recordedRequests.first?.jsonObject()?["q"] as? String == "Hello")
        #expect(await coordinator.testAPIConnectivity(apiKey: "test-key") == .failure(.cloudAllowance(.exhausted)))
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
    }
}

extension CacheAndReadingTests {
    @MainActor
    @Test("Google usage counts the source as sent and persists across API Key changes")
    func exactSubmittedCodePointsAndKeyChange() async throws {
        let env = FakeDesktopEnvironment()
        installEchoTranslator()
        let coordinator = makeCoordinator(env: env)
        let source = "e\u{301} 中! 👨‍👩‍👧‍👦"
        await selectAndTranslate(" \n" + source + "\t ", coordinator: coordinator, env: env)
        #expect(coordinator.allowanceStore.snapshot.used == 13)
        let submitted = try #require(try CacheTestURLProtocol.recordedRequests.first?.jsonObject()?["q"] as? String)
        #expect(Array(submitted.unicodeScalars) == Array(source.unicodeScalars))
        try coordinator.saveAPIKey("different-key")
        #expect(coordinator.allowanceStore.snapshot.used == 13)
        try coordinator.allowanceStore.setLimit(18)
        guard case .success = await coordinator.testAPIConnectivity(apiKey: "different-key") else {
            Issue.record("Expected admitted connection test")
            return
        }
        #expect(coordinator.allowanceStore.snapshot.used == 18)
    }
}

extension CacheAndReadingTests {
    @MainActor
    @Test("Cloud timeout falls back once, preserves attribution, and allows Google on a later cache miss")
    func transientCloudFallback() async throws {
        let env = FakeDesktopEnvironment()
        let local = FakeLocalEngine()
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: CacheTestURLProtocol.makeSession()), localEngine: local)
        CacheTestURLProtocol.setHandler { _ in throw URLError(.timedOut) }
        await selectAndTranslate("Transient outage", coordinator: coordinator, env: env)
        guard case let .translated(result, _) = coordinator.state else {
            Issue.record("Expected Apple result after timeout")
            return
        }
        #expect(result.engine == .apple)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(local.requests == [.zhCN])
        #expect(coordinator.allowanceStore.snapshot.used == 16)
        await selectAndTranslate("Transient outage", coordinator: coordinator, env: env)
        guard case let .translated(cached, _) = coordinator.state else {
            Issue.record("Expected cached Apple result")
            return
        }
        #expect(cached.engineLabel == "Apple 本地翻译 · 缓存")
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(local.requests == [.zhCN])
        installEchoTranslator()
        await selectAndTranslate("Cloud is back", coordinator: coordinator, env: env)
        guard case let .translated(recovered, _) = coordinator.state else {
            Issue.record("Expected Google result")
            return
        }
        #expect(recovered.engine == .google)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(local.requests == [.zhCN])
    }
}

extension CacheAndReadingTests {
    @MainActor
    @Test("Allowance fallback notice distinguishes oversized Selection, persists across relaunch, and resets with the billing month")
    func monthlyFallbackNotice() async throws {
        let env = FakeDesktopEnvironment()
        let local = FakeLocalEngine()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("poptrans-notice-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        var now = try #require(ISO8601DateFormatter().date(from: "2026-01-31T20:00:00Z"))
        let allowance = CloudTranslationAllowanceStore(fileURL: url, now: { now })
        try allowance.setOpeningUsage(0)
        try allowance.setLimit(10)
        installEchoTranslator()
        let client = GoogleTranslationClient(session: CacheTestURLProtocol.makeSession())
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: allowance, translationClient: client, localEngine: local)
        await selectAndTranslate("Oversized selection", coordinator: coordinator, env: env)
        guard case let .translated(oversized, _) = coordinator.state else {
            Issue.record("Expected local translation")
            return
        }
        #expect(oversized.allowanceFallbackNotice?.contains("10") == true)
        #expect(!allowance.snapshot.isExhausted)
        await selectAndTranslate("Oversized selection", coordinator: coordinator, env: env)
        guard case let .translated(cached, _) = coordinator.state else {
            Issue.record("Expected cached local translation")
            return
        }
        #expect(cached.allowanceFallbackNotice == nil)
        #expect(CacheTestURLProtocol.recordedRequests.isEmpty)

        // Reopening the app in the same billing month must not repeat the notice.
        let reopened = CloudTranslationAllowanceStore(fileURL: url, now: { now })
        let next = PoptransCoordinator(environment: env, allowanceStore: reopened, translationClient: client, localEngine: local)
        await selectAndTranslate("Still oversized", coordinator: next, env: env)
        guard case let .translated(repeated, _) = next.state else {
            Issue.record("Expected local translation after relaunch")
            return
        }
        #expect(repeated.allowanceFallbackNotice == nil)
        await selectAndTranslate("012345678a", coordinator: next, env: env)
        #expect(reopened.snapshot.isExhausted)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        await selectAndTranslate("Exhausted", coordinator: next, env: env)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        now = try #require(ISO8601DateFormatter().date(from: "2026-02-01T08:00:01Z"))
        await selectAndTranslate("New month!", coordinator: next, env: env)
        guard case let .translated(cloud, _) = next.state else {
            Issue.record("Expected Google in new billing month")
            return
        }
        #expect(cloud.engine == .google)
        #expect(reopened.snapshot.isExhausted)
        #expect(CacheTestURLProtocol.recordedRequests.count == 2)
        await selectAndTranslate("New limit reached", coordinator: next, env: env)
        guard case let .translated(exhausted, _) = next.state else {
            Issue.record("Expected Apple after new month exhausted")
            return
        }
        #expect(exhausted.allowanceFallbackNotice?.contains("已用完") == true)
        #expect(CacheTestURLProtocol.recordedRequests.count == 2)
    }
}

extension CacheAndReadingTests {
    @MainActor
    @Test("Network and Google service errors trigger exactly one local attempt")
    func cloudErrorsFallBack() async throws {
        for code in [0, 401, 403, 429, 500, 200] {
            let env = FakeDesktopEnvironment()
            let local = FakeLocalEngine()
            let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed(),
                translationClient: GoogleTranslationClient(session: CacheTestURLProtocol.makeSession()), localEngine: local)
            CacheTestURLProtocol.setHandler { request in
                if code == 0 { throw URLError(.notConnectedToInternet) }
                return StubURLProtocol.makeJSONResponse(url: request.url!, statusCode: code, body: "{}")
            }
            await selectAndTranslate("Cloud failure", coordinator: coordinator, env: env)
            guard case let .translated(result, _) = coordinator.state else {
                Issue.record("Expected Apple result for \(code)")
                continue
            }
            #expect(result.engine == .apple)
            #expect(local.requests == [.zhCN])
            #expect(CacheTestURLProtocol.recordedRequests.count == 1)
            #expect(coordinator.allowanceStore.snapshot.used == 13)
        }
    }

    @MainActor
    @Test("Failed local attempt explains both errors, then Retry obeys exhausted allowance")
    func retryCannotBypassExhaustion() async throws {
        let env = FakeDesktopEnvironment()
        let local = FakeLocalEngine()
        local.handler = { _, _ in throw TranslationError.localFailure }
        let allowance = CloudTranslationAllowanceStore.testConfirmed()
        try allowance.setLimit(5)
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: allowance,
            translationClient: GoogleTranslationClient(session: CacheTestURLProtocol.makeSession()), localEngine: local)
        CacheTestURLProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(url: request.url!, statusCode: 429, body: "{}")
        }
        await selectAndTranslate("Hello", coordinator: coordinator, env: env)
        guard case let .error(_, _, message, _) = coordinator.state else {
            Issue.record("Expected combined error")
            return
        }
        #expect(message == TranslationError.unavailable(cloud: .quotaExceeded, local: .localFailure).userMessage)
        #expect(local.requests == [.zhCN])
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(allowance.snapshot.isExhausted)
        #expect(await coordinator.testAPIConnectivity(apiKey: "stub-key") == .failure(.cloudAllowance(.exhausted)))
        #expect(local.requests == [.zhCN])

        local.readiness = .unsupportedOS
        await coordinator.retryTranslation()
        guard case let .error(_, _, retryMessage, _) = coordinator.state else {
            Issue.record("Expected unsupported OS error")
            return
        }
        #expect(retryMessage == TranslationError.unavailable(cloud: .cloudAllowance(.exhausted), local: .localUnsupportedOS).userMessage)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        local.readiness = LocalTranslationReadiness(englishToChinese: .installed, chineseToEnglish: .installed)
        local.handler = nil
        await coordinator.retryTranslation()
        guard case let .translated(result, _) = coordinator.state else {
            Issue.record("Expected local recovery")
            return
        }
        #expect(result.engine == .apple)
        #expect(result.allowanceFallbackNotice?.contains("已用完") == true)
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(local.requests == [.zhCN, .zhCN])
    }

    @MainActor
    @Test("Superseded cloud request cannot begin fallback or replace a newer local result")
    func supersededCloudCannotFallback() async throws {
        let env = FakeDesktopEnvironment()
        let local = FakeLocalEngine()
        let allowance = CloudTranslationAllowanceStore.testConfirmed()
        try allowance.setLimit(13)
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: allowance,
            translationClient: GoogleTranslationClient(session: CacheTestURLProtocol.makeSession()), localEngine: local)
        let finishCloud = DispatchSemaphore(value: 0)
        CacheTestURLProtocol.setHandler { _ in
            _ = finishCloud.wait(timeout: .now() + 5)
            throw URLError(.notConnectedToInternet)
        }

        env.accessibilitySelection = AccessibilitySelection(text: "Old selection")
        await coordinator.handleSelectionEvent(SelectionEvent(trigger: .drag, mouseLocation: .zero))
        let first = Task { await coordinator.triggerBadgeClicked() }
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        while CacheTestURLProtocol.recordedRequests.isEmpty && clock.now < deadline {
            await Task.yield()
        }
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(allowance.snapshot.isExhausted)
        // Concurrent Settings connection test shares the already-reserved allowance.
        #expect(await coordinator.testAPIConnectivity(apiKey: "stub-key") == .failure(.cloudAllowance(.exhausted)))
        await selectAndTranslate("New selection", coordinator: coordinator, env: env)
        guard case let .translated(result, _) = coordinator.state else {
            finishCloud.signal()
            await first.value
            Issue.record("Expected newer local result")
            return
        }
        #expect(result.sourceText == "New selection")
        #expect(result.engine == .apple)
        finishCloud.signal()
        await first.value
        #expect(local.requests == [.zhCN])
        #expect(CacheTestURLProtocol.recordedRequests.count == 1)
        #expect(coordinator.state == .translated(result, .point(CGPoint(x: 200, y: 500))))
        #expect(coordinator.translationCache.get(sourceText: "Old selection", direction: .zhCN) == nil)
        #expect(allowance.snapshot.used == 13)
    }
}

extension CacheAndReadingTests {
    @MainActor
    @Test("Unreadable allowance disables Google and permits whole Selection local fallback")
    func failedAdmissionFallsBack() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("poptrans-corrupt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("invalid".utf8).write(to: url)
        let allowance = CloudTranslationAllowanceStore(fileURL: url)
        let env = FakeDesktopEnvironment()
        let local = FakeLocalEngine()
        installEchoTranslator()
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: allowance,
            translationClient: GoogleTranslationClient(session: CacheTestURLProtocol.makeSession()), localEngine: local)
        await selectAndTranslate("Entire Selection", coordinator: coordinator, env: env)
        guard case let .translated(result, _) = coordinator.state else {
            Issue.record("Expected Apple translation when allowance is unreadable")
            return
        }
        #expect(result.sourceText == "Entire Selection")
        #expect(result.engine == .apple)
        #expect(!allowance.snapshot.isAvailable)
        #expect(CacheTestURLProtocol.recordedRequests.isEmpty)
        #expect(local.requests == [.zhCN])
    }
}
