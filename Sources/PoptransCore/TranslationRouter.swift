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

    public func cachedResult(text: String, direction: TranslationDirection) -> TranslationResult? {
        guard let result = cache.get(sourceText: text, direction: direction) else { return nil }
        return result.asCached()
    }

    public func translateGoogle(text: String, direction: TranslationDirection, apiKey: String) async throws -> TranslationResult {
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

    public func translateSelection(text: String, direction: TranslationDirection, apiKey: String?) async throws -> TranslationResult {
        try Task.checkCancellation()
        if let cached = cachedResult(text: text, direction: direction) { return cached }
        do {
            return try await translateGoogle(text: text, direction: direction, apiKey: apiKey ?? "")
        } catch let cloudError as TranslationError {
            try Task.checkCancellation()
            return try await translateLocal(text: text, direction: direction, cloudError: cloudError)
        }
    }

    private func translateLocal(text: String, direction: TranslationDirection, cloudError: TranslationError) async throws -> TranslationResult {
        let nextReset = allowanceStore.snapshot.nextReset
        do {
            let readiness = await localEngine.checkReadiness()
            try Task.checkCancellation()
            if let error = readiness.status(for: direction).error { throw error }
            let translated = try await localEngine.translate(text: text, direction: direction)
            try Task.checkCancellation()
            let notice: String?
            if case let .cloudAllowance(error) = cloudError {
                notice = allowanceStore.claimFallbackNotice(error: error, nextReset: nextReset)
            } else {
                notice = nil
            }
            return TranslationResult(sourceText: text, translatedText: translated, direction: direction, engine: .apple, allowanceFallbackNotice: notice)
        } catch {
            try Task.checkCancellation()
            throw TranslationError.unavailable(cloud: cloudError, local: error as? TranslationError ?? .localFailure)
        }
    }

    public func testConnectivity(apiKey: String) async throws -> TranslationResult {
        try await translateGoogle(text: "Hello", direction: .zhCN, apiKey: apiKey)
    }
}
