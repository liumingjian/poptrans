import Foundation

/// Seam 2 client for Google Cloud Translation API v2 (Basic).
/// Uses `URLSessionConfiguration.default` (inherits macOS system proxy) and a 6-second request timeout.
public final class GoogleTranslationClient: Sendable {
    public static let defaultTimeout: TimeInterval = 6.0
    public static let endpointURLString = "https://translation.googleapis.com/language/translate/v2"

    public let timeoutInterval: TimeInterval
    private let session: URLSession

    public init(
        session: URLSession? = nil,
        timeoutInterval: TimeInterval = GoogleTranslationClient.defaultTimeout
    ) {
        self.timeoutInterval = timeoutInterval
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = timeoutInterval
            config.timeoutIntervalForResource = timeoutInterval
            self.session = URLSession(configuration: config)
        }
    }

    public func translate(
        text: String,
        direction: TranslationDirection,
        apiKey: String
    ) async throws -> TranslationResult {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw TranslationError.missingAPIKey
        }

        guard var components = URLComponents(string: Self.endpointURLString) else {
            throw TranslationError.networkError("Invalid endpoint URL")
        }
        components.queryItems = [URLQueryItem(name: "key", value: trimmedKey)]
        guard let url = components.url else {
            throw TranslationError.networkError("Invalid endpoint URL")
        }

        var request = URLRequest(url: url, timeoutInterval: timeoutInterval)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")

        let payload = TranslateRequestBody(q: text, target: direction.rawValue, format: "text")
        request.httpBody = try JSONEncoder().encode(payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .timedOut {
                throw TranslationError.timeout
            }
            if error.code == .cancelled {
                throw CancellationError()
            }
            throw TranslationError.networkError(error.localizedDescription)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TranslationError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TranslationError.decodingError
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw mapHTTPError(statusCode: httpResponse.statusCode, data: data)
        }

        guard let decoded = try? JSONDecoder().decode(TranslateResponseBody.self, from: data),
              let translatedText = decoded.data.translations.first?.translatedText
        else {
            throw TranslationError.decodingError
        }

        return TranslationResult(
            sourceText: text,
            translatedText: translatedText,
            direction: direction
        )
    }

    /// Lightweight connectivity verification used by Settings (#6).
    public func testConnectivity(apiKey: String) async throws -> TranslationResult {
        try await translate(text: "Hello", direction: .zhCN, apiKey: apiKey)
    }

    private func mapHTTPError(statusCode: Int, data: Data) -> TranslationError {
        let apiError = (try? JSONDecoder().decode(GoogleErrorEnvelope.self, from: data))?.error
        let apiMessage = apiError?.message
        let reasons = apiError?.errors?.compactMap(\.reason).map { $0.lowercased() } ?? []
        let quotaReasons = ["dailylimitexceeded", "userratelimitexceeded", "ratelimitexceeded", "quotaexceeded"]
        let quotaMessage = apiMessage?.lowercased() ?? ""
        if statusCode == 429 || apiError?.status == "RESOURCE_EXHAUSTED"
            || reasons.contains(where: { quotaReasons.contains($0) })
            || (statusCode == 403 && (quotaMessage.contains("limit exceeded") || quotaMessage.contains("quota exceeded"))) {
            return .quotaExceeded
        }
        if statusCode == 401 || statusCode == 403 {
            return .invalidAPIKey
        }
        if statusCode == 400,
           let lower = apiMessage?.lowercased(),
           lower.contains("api key") || lower.contains("key invalid")
        {
            return .invalidAPIKey
        }
        return .httpError(statusCode: statusCode, message: apiMessage)
    }
}

private struct TranslateRequestBody: Encodable {
    let q: String
    let target: String
    let format: String
}

private struct TranslateResponseBody: Decodable {
    struct DataPayload: Decodable {
        struct Translation: Decodable {
            let translatedText: String
        }
        let translations: [Translation]
    }
    let data: DataPayload
}

private struct GoogleErrorEnvelope: Decodable {
    struct GoogleError: Decodable {
        let code: Int?
        let message: String?
        let status: String?
        struct Detail: Decodable { let reason: String? }
        let errors: [Detail]?
    }
    let error: GoogleError
}
