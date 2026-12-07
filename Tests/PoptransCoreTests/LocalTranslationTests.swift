import Foundation
import os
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
        #expect(result == TranslationResult(sourceText: "Hello world", translatedText: "你好世界", direction: .zhCN, detectedSourceLanguage: "en", engine: .apple))
        #expect(result.badgeLabel == "英语 → 中文")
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
        let result = TranslationResult(sourceText: "你好世界", translatedText: "Hello world", direction: .en, detectedSourceLanguage: "zh-Hans", engine: .apple)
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
        local.handler = { text, _, _ in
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
        let expected = TranslationResult(sourceText: "New selection", translatedText: "新选区", direction: .zhCN, detectedSourceLanguage: "en", engine: .apple)
        #expect(coordinator.state == .translated(expected, .point(.zero)))
        pending.complete()
        await first.value
        #expect(coordinator.state == .translated(expected, .point(.zero)))
        #expect(coordinator.translationCache.get(sourceText: "Old selection", direction: .zhCN) == nil)
    }

    @Test("Installed non-English local models translate to Simplified Chinese with zero Google traffic, localized Source Language badges, and cached Apple attribution")
    func installedNonEnglishLocalModelsAndCache() async throws {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        let local = FakeLocalEngine()
        local.readiness = LocalTranslationReadiness(
            englishToChinese: .installed,
            chineseToEnglish: .installed,
            additionalLanguages: [
                LocalLanguageAvailability(languageCode: "ja", status: .installed),
                LocalLanguageAvailability(languageCode: "ko", status: .installed),
                LocalLanguageAvailability(languageCode: "fr", status: .installed),
                LocalLanguageAvailability(languageCode: "ar", localeIdentifier: "ar-AE", status: .installed),
            ]
        )
        local.handler = { text, sourceIdentifier, direction in
            "[\(sourceIdentifier)->\(direction.rawValue)] \(text)"
        }
        let coordinator = PoptransCoordinator(
            environment: env,
            allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: RejectCloudProtocol.session()),
            localEngine: local
        )

        let cases: [(text: String, expectedCode: String, expectedLocale: String, expectedBadge: String)] = [
            ("日本語の翻訳", "ja", "ja", "日语 → 中文"),
            ("東京都渋谷区", "ja", "ja", "日语 → 中文"),
            ("안녕하세요", "ko", "ko", "韩语 → 中文"),
            ("韓國語 漢字 混用 문장", "ko", "ko", "韩语 → 中文"),
            ("Bonjour tout le monde", "fr", "fr", "法语 → 中文"),
            ("مرحبا بالعالم", "ar", "ar-AE", "阿拉伯语 → 中文"),
        ]

        let event = SelectionEvent(trigger: .drag, mouseLocation: .zero)
        for item in cases {
            env.accessibilitySelection = AccessibilitySelection(text: item.text)
            await coordinator.handleSelectionEvent(event)
            await coordinator.triggerBadgeClicked()

            guard case let .translated(result, _) = coordinator.state else {
                Issue.record("Expected local translation for \(item.text), got \(coordinator.state)")
                continue
            }
            #expect(result.engine == .apple)
            #expect(result.direction == .zhCN)
            #expect(result.detectedSourceLanguage == item.expectedCode)
            #expect(result.badgeLabel == item.expectedBadge)
            #expect(result.engineLabel == "Apple 本地翻译")
            #expect(local.recordedRequests.last?.sourceLanguageIdentifier == item.expectedLocale)

            let requestCountBeforeCacheHit = local.recordedRequests.count
            coordinator.dismiss()
            await coordinator.handleSelectionEvent(event)
            await coordinator.triggerBadgeClicked()

            guard case let .translated(cached, _) = coordinator.state else {
                Issue.record("Expected cached local translation for \(item.text)")
                continue
            }
            #expect(cached.isCached)
            #expect(cached.detectedSourceLanguage == item.expectedCode)
            #expect(cached.badgeLabel == item.expectedBadge)
            #expect(cached.engineLabel == "Apple 本地翻译 · 缓存")
            #expect(local.recordedRequests.count == requestCountBeforeCacheHit)
            coordinator.dismiss()
        }
    }

    @Test("Missing macOS-supported non-English language models fail with language-specific Chinese errors and never misroute to English")
    func missingNonEnglishModelsReportSpecificLanguageWithoutEnglishFallback() async throws {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        let local = FakeLocalEngine()
        local.readiness = FakeLocalEngine.appleSupportedReadiness(installedAdditional: [])

        let coordinator = PoptransCoordinator(
            environment: env,
            allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: RejectCloudProtocol.session()),
            localEngine: local
        )

        let cases: [(text: String, expectedCode: String, expectedLocalMessage: String)] = [
            ("日本語の翻訳", "ja", "Apple 本地翻译尚未下载日语模型，请在设置中下载。"),
            ("東京都渋谷区", "ja", "Apple 本地翻译尚未下载日语模型，请在设置中下载。"),
            ("안녕하세요", "ko", "Apple 本地翻译尚未下载韩语模型，请在设置中下载。"),
            ("Bonjour tout le monde", "fr", "Apple 本地翻译尚未下载法语模型，请在设置中下载。"),
            ("Guten Tag, wie geht es Ihnen?", "de", "Apple 本地翻译尚未下载德语模型，请在设置中下载。"),
            ("Привет, мир!", "ru", "Apple 本地翻译尚未下载俄语模型，请在设置中下载。"),
            ("สวัสดีชาวโลก", "th", "Apple 本地翻译尚未下载泰语模型，请在设置中下载。"),
        ]

        let event = SelectionEvent(trigger: .drag, mouseLocation: .zero)
        for item in cases {
            env.accessibilitySelection = AccessibilitySelection(text: item.text)
            await coordinator.handleSelectionEvent(event)
            await coordinator.triggerBadgeClicked()

            guard case let .error(_, direction, message, _) = coordinator.state else {
                Issue.record("Expected missing-model error for \(item.text), got \(coordinator.state)")
                continue
            }
            #expect(direction == .zhCN)
            #expect(message == TranslationError.unavailable(
                cloud: .missingAPIKey,
                local: .localModelMissingForLanguage(item.expectedCode)
            ).userMessage)
            #expect(message.contains(item.expectedLocalMessage))
            coordinator.dismiss()
        }

        #expect(local.recordedRequests.isEmpty)
    }

    @Test("Unsupported languages fail with language-specific unsupported errors instead of misrouting through English or another supported language")
    func unsupportedLanguagesReportSpecificLanguageWithoutMisrouting() async throws {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        let local = FakeLocalEngine()
        local.readiness = FakeLocalEngine.appleSupportedReadiness(installedAdditional: ["de", "pl"])
        local.handler = { text, sourceIdentifier, _ in
            "[\(sourceIdentifier)] \(text)"
        }

        let coordinator = PoptransCoordinator(
            environment: env,
            allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: RejectCloudProtocol.session()),
            localEngine: local
        )

        let unsupportedCases: [(text: String, expectedCode: String, expectedLocalMessage: String)] = [
            ("Γεια σας, πώς είστε;", "el", "Apple 本地翻译暂不支持希腊语，请检查 Google API Key 或额度设置。"),
            ("Καλημέρα", "el", "Apple 本地翻译暂不支持希腊语，请检查 Google API Key 或额度设置。"),
            ("Hej, hur mår du?", "sv", "Apple 本地翻译暂不支持瑞典语，请检查 Google API Key 或额度设置。"),
            ("Välkommen till Stockholm", "sv", "Apple 本地翻译暂不支持瑞典语，请检查 Google API Key 或额度设置。"),
            ("שלום עולם", "he", "Apple 本地翻译暂不支持希伯来语，请检查 Google API Key 或额度设置。"),
        ]

        let event = SelectionEvent(trigger: .drag, mouseLocation: .zero)
        for item in unsupportedCases {
            env.accessibilitySelection = AccessibilitySelection(text: item.text)
            await coordinator.handleSelectionEvent(event)
            await coordinator.triggerBadgeClicked()

            guard case let .error(_, direction, message, _) = coordinator.state else {
                Issue.record("Expected unsupported-language error for \(item.text), got \(coordinator.state)")
                continue
            }
            #expect(direction == .zhCN)
            #expect(message == TranslationError.unavailable(
                cloud: .missingAPIKey,
                local: .localUnsupportedLanguage(item.expectedCode)
            ).userMessage)
            #expect(message.contains(item.expectedLocalMessage))
            coordinator.dismiss()
        }
        #expect(local.recordedRequests.isEmpty)

        // English prose containing Greek math symbols still resolves to English, not Greek.
        env.accessibilitySelection = AccessibilitySelection(text: "Let α + β = 1 be a linear combination")
        await coordinator.handleSelectionEvent(event)
        await coordinator.triggerBadgeClicked()
        guard case let .translated(mathResult, _) = coordinator.state else {
            Issue.record("Expected English translation for English math sentence, got \(coordinator.state)")
            return
        }
        #expect(mathResult.detectedSourceLanguage == "en")
        #expect(mathResult.badgeLabel == "英语 → 中文")
        #expect(local.recordedRequests.map(\.sourceLanguageIdentifier) == ["en"])
    }

    @Test("Short Latin safeguard falls back to installed English when an uninstalled Latin language is guessed with low confidence")
    func shortLatinSafeguardProtectsOfflineEnglishLookup() async throws {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        let local = FakeLocalEngine()
        local.readiness = FakeLocalEngine.appleSupportedReadiness(installedAdditional: [])
        local.handler = { text, sourceIdentifier, _ in
            "[\(sourceIdentifier)] \(text)"
        }

        let coordinator = PoptransCoordinator(
            environment: env,
            allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: RejectCloudProtocol.session()),
            localEngine: local
        )

        let englishWords = ["cat", "menu", "Hi!!", "test", "hotel", "badge", "cache", "cursor"]
        let event = SelectionEvent(trigger: .drag, mouseLocation: .zero)
        for word in englishWords {
            env.accessibilitySelection = AccessibilitySelection(text: word)
            await coordinator.handleSelectionEvent(event)
            await coordinator.triggerBadgeClicked()

            guard case let .translated(result, _) = coordinator.state else {
                Issue.record("Expected English fallback for '\(word)', got \(coordinator.state)")
                continue
            }
            #expect(result.engine == .apple)
            #expect(result.detectedSourceLanguage == "en")
            #expect(result.badgeLabel == "英语 → 中文")
            #expect(local.recordedRequests.last?.sourceLanguageIdentifier == "en")
            coordinator.dismiss()
        }
        #expect(local.recordedRequests.count == englishWords.count)
    }

    @Test("Same-language guard never submits zh-Hans or zh-Hant toward zh-Hans and picks the strongest non-Chinese candidate on mixed selections")
    func sameLanguageGuardAndMixedSelections() async throws {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        let local = FakeLocalEngine()
        local.readiness = FakeLocalEngine.appleSupportedReadiness(installedAdditional: ["ja", "fr"])
        local.handler = { text, sourceIdentifier, direction in
            "[\(sourceIdentifier)->\(direction.rawValue)] \(text)"
        }

        let coordinator = PoptransCoordinator(
            environment: env,
            allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: RejectCloudProtocol.session()),
            localEngine: local
        )

        let event = SelectionEvent(trigger: .drag, mouseLocation: .zero)

        // Mixed Chinese + English/code routed to .zhCN resolve to English, never zh-* or false ja.
        let mixedEnglishCases = [
            "URLSession timeoutIntervalForRequest 中文",
            "ab中文",
            "错误码 HTTP 500 Internal Server Error",
        ]
        for text in mixedEnglishCases {
            env.accessibilitySelection = AccessibilitySelection(text: text)
            await coordinator.handleSelectionEvent(event)
            await coordinator.triggerBadgeClicked()
            guard case let .translated(result, _) = coordinator.state else {
                Issue.record("Expected English fallback for mixed selection '\(text)', got \(coordinator.state)")
                continue
            }
            #expect(result.direction == .zhCN)
            #expect(result.detectedSourceLanguage == "en")
            #expect(result.badgeLabel == "英语 → 中文")
            #expect(local.recordedRequests.last?.sourceLanguageIdentifier == "en")
            coordinator.dismiss()
        }

        // Mixed Chinese + French routed to .zhCN resolves to French, never zh-* or ja.
        env.accessibilitySelection = AccessibilitySelection(text: "错误提示 Bonjour tout le monde")
        await coordinator.handleSelectionEvent(event)
        await coordinator.triggerBadgeClicked()
        guard case let .translated(mixedFrench, _) = coordinator.state else {
            Issue.record("Expected French local translation for mixed Chinese+French, got \(coordinator.state)")
            return
        }
        #expect(mixedFrench.detectedSourceLanguage == "fr")
        #expect(mixedFrench.badgeLabel == "法语 → 中文")
        #expect(local.recordedRequests.last?.sourceLanguageIdentifier == "fr")
        coordinator.dismiss()

        // Traditional Chinese routes to .en and translates via zh-Hans -> en, never zh-Hant -> zh-Hans.
        env.accessibilitySelection = AccessibilitySelection(text: "繁體中文介面設定")
        await coordinator.handleSelectionEvent(event)
        await coordinator.triggerBadgeClicked()
        guard case let .translated(traditionalResult, _) = coordinator.state else {
            Issue.record("Expected Traditional Chinese to translate to English, got \(coordinator.state)")
            return
        }
        #expect(traditionalResult.direction == .en)
        #expect(traditionalResult.badgeLabel == "中文 → 英文")
        #expect(local.recordedRequests.last?.sourceLanguageIdentifier == "zh-Hans")
        #expect(local.recordedRequests.last?.direction == .en)
        coordinator.dismiss()

        // Chinese + digits routed to .zhCN (zero non-Chinese letters) must never submit zh-Hans -> zh-Hans.
        let requestsBeforeDigitsChinese = local.recordedRequests.count
        env.accessibilitySelection = AccessibilitySelection(text: "123 中文")
        await coordinator.handleSelectionEvent(event)
        await coordinator.triggerBadgeClicked()
        guard case let .error(_, direction, message, _) = coordinator.state else {
            Issue.record("Expected same-language guard error for '123 中文', got \(coordinator.state)")
            return
        }
        #expect(direction == .zhCN)
        #expect(message == TranslationError.unavailable(cloud: .missingAPIKey, local: .localUnsupportedLanguages).userMessage)
        #expect(local.recordedRequests.count == requestsBeforeDigitsChinese)
        coordinator.dismiss()

        // Direct identifier invariant: even when Chinese dominates a mixed selection on .zhCN,
        // pick the non-Chinese Latin candidate ("en") rather than zh-* or false Japanese,
        // and reject pure Simplified/Traditional Chinese on .zhCN outright.
        #expect(
            LocalSourceLanguageIdentifier.resolve(
                text: "你好世界！繁體中文介面設定 foo",
                direction: .zhCN,
                readiness: local.readiness
            ) == .resolved(languageCode: "en", localeIdentifier: "en")
        )
        #expect(
            LocalSourceLanguageIdentifier.resolve(
                text: "你好世界",
                direction: .zhCN,
                readiness: local.readiness
            ) == .failure(.localUnsupportedLanguages)
        )
        #expect(
            LocalSourceLanguageIdentifier.resolve(
                text: "繁體中文介面設定",
                direction: .zhCN,
                readiness: local.readiness
            ) == .failure(.localUnsupportedLanguages)
        )

        // Verify no zh-* source was ever submitted toward .zhCN.
        #expect(local.recordedRequests.allSatisfy { req in
            !(req.direction == .zhCN && LocalTranslationReadiness.baseLanguageCode(for: req.sourceLanguageIdentifier) == "zh")
        })
    }

    @Test("When both Google and Apple fail on a non-English Selection, both reasons surface with strictly one Google request and zero caching")
    func dualEngineFailureSurfacesBothReasonsWithSingleCloudRequest() async throws {
        let env = FakeDesktopEnvironment()
        let local = FakeLocalEngine()
        local.readiness = FakeLocalEngine.appleSupportedReadiness(installedAdditional: [])
        let allowance = CloudTranslationAllowanceStore.testConfirmed()
        let coordinator = PoptransCoordinator(
            environment: env,
            allowanceStore: allowance,
            translationClient: GoogleTranslationClient(session: LocalFallbackCloudStubProtocol.makeSession()),
            localEngine: local
        )

        let event = SelectionEvent(trigger: .drag, mouseLocation: .zero)

        // Google times out + French model missing -> both errors shown, strictly 1 Google request, never retried or cached.
        LocalFallbackCloudStubProtocol.setHandler { _ in throw URLError(.timedOut) }
        env.accessibilitySelection = AccessibilitySelection(text: "Bonjour tout le monde")
        await coordinator.handleSelectionEvent(event)
        await coordinator.triggerBadgeClicked()
        guard case let .error(_, _, frenchError, _) = coordinator.state else {
            Issue.record("Expected dual-engine error for French, got \(coordinator.state)")
            return
        }
        #expect(frenchError == TranslationError.unavailable(
            cloud: .timeout,
            local: .localModelMissingForLanguage("fr")
        ).userMessage)
        #expect(LocalFallbackCloudStubProtocol.recordedRequests.count == 1)
        #expect(local.recordedRequests.isEmpty)
        #expect(coordinator.translationCache.count == 0)
        coordinator.dismiss()

        // Google HTTP 500 + Greek unsupported -> both errors shown, strictly 1 Google request, never cached.
        LocalFallbackCloudStubProtocol.setHandler { request in
            StubURLProtocol.makeJSONResponse(
                url: request.url!,
                statusCode: 500,
                body: #"{"error":{"code":500,"message":"Service unavailable"}}"#
            )
        }
        env.accessibilitySelection = AccessibilitySelection(text: "Γεια σας, πώς είστε;")
        await coordinator.handleSelectionEvent(event)
        await coordinator.triggerBadgeClicked()
        guard case let .error(_, _, greekError, _) = coordinator.state else {
            Issue.record("Expected dual-engine error for Greek, got \(coordinator.state)")
            return
        }
        #expect(greekError == TranslationError.unavailable(
            cloud: .httpError(statusCode: 500, message: "Service unavailable"),
            local: .localUnsupportedLanguage("el")
        ).userMessage)
        #expect(LocalFallbackCloudStubProtocol.recordedRequests.count == 1)
        #expect(local.recordedRequests.isEmpty)
        #expect(coordinator.translationCache.count == 0)
    }

    @Test("Cancelling or superseding a multi-language local translation prevents late publication or cache pollution")
    func cancelAndSupersedeMultilingualLocalTranslation() async throws {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        let local = FakeLocalEngine()
        local.readiness = FakeLocalEngine.appleSupportedReadiness(installedAdditional: ["ja", "fr"])
        let pending = SuspendedLocalResult()
        local.handler = { text, sourceIdentifier, _ in
            if sourceIdentifier == "ja" {
                return await pending.waitForResult()
            }
            return "[\(sourceIdentifier)] \(text)"
        }

        let coordinator = PoptransCoordinator(
            environment: env,
            allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: RejectCloudProtocol.session()),
            localEngine: local
        )
        let event = SelectionEvent(trigger: .drag, mouseLocation: .zero)

        // Start Japanese translation, then dismiss (cancel) before completion.
        env.accessibilitySelection = AccessibilitySelection(text: "日本語の翻訳")
        await coordinator.handleSelectionEvent(event)
        let cancelledTask = Task { await coordinator.triggerBadgeClicked() }
        while !pending.isWaiting { await Task.yield() }
        coordinator.dismiss()
        pending.complete(with: "日语翻译")
        await cancelledTask.value
        #expect(coordinator.state == .idle)
        #expect(coordinator.translationCache.get(sourceText: "日本語の翻訳", direction: .zhCN) == nil)

        // Start another Japanese translation, then supersede it with French.
        env.accessibilitySelection = AccessibilitySelection(text: "今日は天気がいい")
        await coordinator.handleSelectionEvent(event)
        let supersededTask = Task { await coordinator.triggerBadgeClicked() }
        while !pending.isWaiting { await Task.yield() }

        env.accessibilitySelection = AccessibilitySelection(text: "Bonjour tout le monde")
        await coordinator.handleSelectionEvent(event)
        await coordinator.triggerBadgeClicked()
        guard case let .translated(frenchResult, _) = coordinator.state else {
            pending.complete(with: "今天天气不错")
            await supersededTask.value
            Issue.record("Expected French local result, got \(coordinator.state)")
            return
        }
        #expect(frenchResult.detectedSourceLanguage == "fr")
        #expect(frenchResult.badgeLabel == "法语 → 中文")

        pending.complete(with: "今天天气不错")
        await supersededTask.value
        #expect(coordinator.state == .translated(frenchResult, .point(.zero)))
        #expect(coordinator.translationCache.get(sourceText: "今日は天気がいい", direction: .zhCN) == nil)
    }

    @Test("macOS 14 UnavailableLocalEngine leaves Google handling all languages within allowance and reports unsupported OS on local fallback")
    func macOS14UnavailableLocalEnginePreserved() async throws {
        let env = FakeDesktopEnvironment()
        let allowance = CloudTranslationAllowanceStore.testConfirmed()
        let coordinator = PoptransCoordinator(
            environment: env,
            allowanceStore: allowance,
            translationClient: GoogleTranslationClient(session: LocalFallbackCloudStubProtocol.makeSession()),
            localEngine: UnavailableLocalEngine()
        )
        await coordinator.refreshLocalReadiness()
        #expect(coordinator.localReadiness == .unsupportedOS)

        LocalFallbackCloudStubProtocol.setHandler { request in
            let payload = try #require(try request.jsonObject())
            let source = payload["q"] as? String ?? ""
            let detected = source.contains("日本語") ? "ja" : "el"
            let bodyData = try JSONSerialization.data(withJSONObject: [
                "data": ["translations": [["translatedText": "译:\(source)", "detectedSourceLanguage": detected]]],
            ])
            return StubURLProtocol.makeJSONResponse(
                url: request.url!,
                statusCode: 200,
                body: String(decoding: bodyData, as: UTF8.self)
            )
        }

        let event = SelectionEvent(trigger: .drag, mouseLocation: .zero)
        for (text, expectedBadge) in [("日本語の翻訳", "日语 → 中文"), ("Γεια σας, πώς είστε;", "希腊语 → 中文")] {
            env.accessibilitySelection = AccessibilitySelection(text: text)
            await coordinator.handleSelectionEvent(event)
            await coordinator.triggerBadgeClicked()
            guard case let .translated(result, _) = coordinator.state else {
                Issue.record("Expected Google translation on macOS 14 for \(text), got \(coordinator.state)")
                continue
            }
            #expect(result.engine == .google)
            #expect(result.badgeLabel == expectedBadge)
            coordinator.dismiss()
        }

        // Without API key on macOS 14, local fallback reports unsupported OS cleanly.
        env.storedAPIKey = nil
        env.accessibilitySelection = AccessibilitySelection(text: "Bonjour tout le monde")
        await coordinator.handleSelectionEvent(event)
        await coordinator.triggerBadgeClicked()
        guard case let .error(_, _, message, _) = coordinator.state else {
            Issue.record("Expected unsupported OS error on macOS 14 without key, got \(coordinator.state)")
            return
        }
        #expect(message == TranslationError.unavailable(cloud: .missingAPIKey, local: .localUnsupportedOS).userMessage)
    }

    @Test("LocalTranslationReadiness keeps core-only onboarding gate and deduplicates English, Chinese, and unsupported entries")
    func readinessDeduplicationAndCoreOnlyOnboarding() async {
        let env = FakeDesktopEnvironment()
        env.storedAPIKey = nil
        let local = FakeLocalEngine()
        local.readiness = LocalTranslationReadiness(
            englishToChinese: .installed,
            chineseToEnglish: .installed,
            additionalLanguages: [
                LocalLanguageAvailability(languageCode: "en", status: .installed),
                LocalLanguageAvailability(languageCode: "en-GB", status: .missingModel),
                LocalLanguageAvailability(languageCode: "zh", status: .unsupported),
                LocalLanguageAvailability(languageCode: "zh-TW", status: .unsupported),
                LocalLanguageAvailability(languageCode: "el", status: .unsupported),
                LocalLanguageAvailability(languageCode: "ja", status: .missingModel),
                LocalLanguageAvailability(languageCode: "ja-JP", status: .installed),
                LocalLanguageAvailability(languageCode: "fr", status: .missingModel),
                LocalLanguageAvailability(languageCode: "ar", localeIdentifier: "ar-AE", status: .installed),
            ]
        )

        let coordinator = PoptransCoordinator(
            environment: env,
            allowanceStore: .testConfirmed(),
            localEngine: local
        )
        await coordinator.refreshLocalReadiness()

        // Core en <-> zh-Hans satisfies onboarding even while additional languages remain uninstalled.
        #expect(coordinator.localReadiness.isReady)
        #expect(!coordinator.shouldShowOnboardingOnLaunch())

        let additional = coordinator.localReadiness.additionalLanguages
        #expect(additional.count == 3)
        #expect(Set(additional.map(\.languageCode)) == Set(["ja", "fr", "ar"]))
        #expect(coordinator.localReadiness.installedAdditionalLanguageCount == 2)
        #expect(coordinator.localReadiness.statusToSimplifiedChinese(for: "ja") == .installed)
        #expect(coordinator.localReadiness.statusToSimplifiedChinese(for: "fr") == .missingModel)
        #expect(coordinator.localReadiness.statusToSimplifiedChinese(for: "ar") == .installed)
        #expect(coordinator.localReadiness.localeIdentifierToSimplifiedChinese(for: "ar") == "ar-AE")
        #expect(coordinator.localReadiness.statusToSimplifiedChinese(for: "el") == .unsupported)
        #expect(coordinator.localReadiness.statusToSimplifiedChinese(for: "zh-Hant") == .unsupported)
    }

}

@MainActor
final class FakeLocalEngine: LocalTranslationEngine {
    struct Request: Equatable {
        let text: String
        let sourceLanguageIdentifier: String
        let direction: TranslationDirection
    }

    var readiness = LocalTranslationReadiness(englishToChinese: .installed, chineseToEnglish: .installed)
    var recordedRequests: [Request] = []
    var requests: [TranslationDirection] { recordedRequests.map(\.direction) }
    var handler: ((String, String, TranslationDirection) async throws -> String)?

    static let defaultAdditionalLanguageSpecs: [(code: String, locale: String)] = [
        ("ja", "ja"), ("ko", "ko"), ("fr", "fr"), ("de", "de"), ("es", "es"),
        ("it", "it"), ("pt", "pt"), ("nl", "nl"), ("pl", "pl"), ("tr", "tr"),
        ("id", "id"), ("vi", "vi"), ("ru", "ru"), ("uk", "uk"), ("ar", "ar-AE"),
        ("th", "th"), ("hi", "hi"),
    ]

    static func appleSupportedReadiness(
        englishToChinese: LocalLanguageStatus = .installed,
        chineseToEnglish: LocalLanguageStatus = .installed,
        installedAdditional: Set<String> = []
    ) -> LocalTranslationReadiness {
        LocalTranslationReadiness(
            englishToChinese: englishToChinese,
            chineseToEnglish: chineseToEnglish,
            additionalLanguages: defaultAdditionalLanguageSpecs.map { spec in
                LocalLanguageAvailability(
                    languageCode: spec.code,
                    localeIdentifier: spec.locale,
                    status: installedAdditional.contains(spec.code) ? .installed : .missingModel
                )
            }
        )
    }

    func checkReadiness() async -> LocalTranslationReadiness { readiness }

    func translate(
        text: String,
        sourceLanguageIdentifier: String,
        direction: TranslationDirection
    ) async throws -> String {
        recordedRequests.append(
            Request(text: text, sourceLanguageIdentifier: sourceLanguageIdentifier, direction: direction)
        )
        if let handler { return try await handler(text, sourceLanguageIdentifier, direction) }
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

    func complete(with text: String = "旧选区") {
        continuation?.resume(returning: text)
        continuation = nil
    }
}

private final class LocalFallbackCloudStubProtocol: URLProtocol, @unchecked Sendable {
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
        config.protocolClasses = [LocalFallbackCloudStubProtocol.self]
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
