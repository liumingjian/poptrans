import Foundation

/// Shares cloud admission between Selection translation and the Settings connection test.
@MainActor
public final class TranslationRouter {
    private let client: GoogleTranslationClient
    public let allowanceStore: CloudTranslationAllowanceStore
    public let cache: TranslationCache

    public init(client: GoogleTranslationClient, allowanceStore: CloudTranslationAllowanceStore, cache: TranslationCache) {
        self.client = client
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
        return try await client.translate(text: text, direction: direction, apiKey: apiKey)
    }

    public func testConnectivity(apiKey: String) async throws -> TranslationResult {
        try await translateGoogle(text: "Hello", direction: .zhCN, apiKey: apiKey)
    }
}
