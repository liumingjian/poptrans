import Foundation

/// Shares cloud admission between Selection translation and the Settings connection test.
@MainActor
public final class TranslationRouter {
    private let localEngine: any LocalTranslationEngine
    private let client: GoogleTranslationClient
    public let allowanceStore: CloudTranslationAllowanceStore
    public let cache: TranslationCache

    public init(client: GoogleTranslationClient, allowanceStore: CloudTranslationAllowanceStore, cache: TranslationCache, localEngine: any LocalTranslationEngine = UnavailableLocalEngine()) {
        self.client = client
        self.localEngine = localEngine
        self.allowanceStore = allowanceStore
        self.cache = cache
    }

    enum SelectionRoute {
        case cached(TranslationResult)
        case uncached(@MainActor (String?) async throws -> TranslationResult)
    }

    /// Resolve the cache synchronously so a cache hit can skip the loading state.
    func prepareSelection(text: String, direction: TranslationDirection) -> SelectionRoute {
        if let result = cache.get(sourceText: text, direction: direction) {
            return .cached(result.asCached())
        }
        return .uncached { apiKey in
            try await self.translateUncachedSelection(text: text, direction: direction, apiKey: apiKey)
        }
    }

    private func translateGoogle(text: String, direction: TranslationDirection, apiKey: String) async throws -> TranslationResult {
        try Task.checkCancellation()
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranslationError.missingAPIKey
        }
        do {
            try allowanceStore.reserve(text: text)
        } catch let error as CloudAllowanceError {
            throw TranslationError.cloudAllowance(error)
        }
        try Task.checkCancellation()
        let result = try await client.translate(text: text, direction: direction, apiKey: apiKey)
        try Task.checkCancellation()
        return result
    }

    public func checkLocalReadiness() async -> LocalTranslationReadiness {
        await localEngine.checkReadiness()
    }

    private func translateUncachedSelection(text: String, direction: TranslationDirection, apiKey: String?) async throws -> TranslationResult {
        try Task.checkCancellation()
        let result: TranslationResult
        do {
            result = try await translateGoogle(text: text, direction: direction, apiKey: apiKey ?? "")
        } catch let cloudError as TranslationError {
            try Task.checkCancellation()
            result = try await translateLocal(text: text, direction: direction, cloudError: cloudError)
        }
        try Task.checkCancellation()
        cache.set(result)
        return result
    }

    private func translateLocal(text: String, direction: TranslationDirection, cloudError: TranslationError) async throws -> TranslationResult {
        let nextReset = allowanceStore.snapshot.nextReset
        do {
            let readiness = await localEngine.checkReadiness()
            try Task.checkCancellation()
            let resolvedLanguageCode: String
            let resolvedLocaleIdentifier: String
            switch LocalSourceLanguageIdentifier.resolve(text: text, direction: direction, readiness: readiness) {
            case let .resolved(languageCode, localeIdentifier):
                resolvedLanguageCode = languageCode
                resolvedLocaleIdentifier = localeIdentifier
            case let .failure(error):
                throw error
            }
            let translated = try await localEngine.translate(
                text: text,
                sourceLanguageIdentifier: resolvedLocaleIdentifier,
                direction: direction
            )
            try Task.checkCancellation()
            let notice: String?
            if case let .cloudAllowance(error) = cloudError {
                notice = allowanceStore.claimFallbackNotice(error: error, nextReset: nextReset)
            } else {
                notice = nil
            }
            return TranslationResult(
                sourceText: text,
                translatedText: translated,
                direction: direction,
                detectedSourceLanguage: resolvedLanguageCode,
                engine: .apple,
                allowanceFallbackNotice: notice
            )
        } catch {
            try Task.checkCancellation()
            throw TranslationError.unavailable(cloud: cloudError, local: error as? TranslationError ?? .localFailure)
        }
    }

    public func testConnectivity(apiKey: String) async throws -> TranslationResult {
        try await translateGoogle(text: "Hello", direction: .zhCN, apiKey: apiKey)
    }
}
