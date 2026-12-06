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
        return try await client.translate(text: text, direction: direction, apiKey: apiKey)
    }

    public func checkLocalReadiness() async -> LocalTranslationReadiness {
        await localEngine.checkReadiness()
    }

    public func translateSelection(text: String, direction: TranslationDirection, apiKey: String?) async throws -> TranslationResult {
        do {
            return try await translateGoogle(text: text, direction: direction, apiKey: apiKey ?? "")
        } catch let cloudError as TranslationError {
            switch cloudError {
            case .missingAPIKey, .cloudAllowance:
                try Task.checkCancellation()
                return try await translateLocal(text: text, direction: direction, cloudError: cloudError)
            default:
                throw cloudError
            }
        }
    }

    private func translateLocal(text: String, direction: TranslationDirection, cloudError: TranslationError) async throws -> TranslationResult {
        do {
            let readiness = await localEngine.checkReadiness()
            try Task.checkCancellation()
            if let error = readiness.status(for: direction).error { throw error }
            let translated = try await localEngine.translate(text: text, direction: direction)
            try Task.checkCancellation()
            return TranslationResult(sourceText: text, translatedText: translated, direction: direction, engine: .apple)
        } catch {
            try Task.checkCancellation()
            throw TranslationError.unavailable(cloud: cloudError, local: error as? TranslationError ?? .localFailure)
        }
    }

    public func testConnectivity(apiKey: String) async throws -> TranslationResult {
        try await translateGoogle(text: "Hello", direction: .zhCN, apiKey: apiKey)
    }
}
