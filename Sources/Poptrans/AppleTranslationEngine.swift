import Foundation
import Observation
import PoptransCore
import SwiftUI
@preconcurrency import Translation

@available(macOS 15, *)
struct AppleLanguagePair: Equatable {
    let source: Locale.Language
    let target: Locale.Language
    let sourceLanguageCode: String

    init(direction: TranslationDirection) {
        let english = Locale.Language(identifier: "en")
        let chinese = Locale.Language(identifier: "zh-Hans")
        source = direction == .en ? chinese : english
        target = direction == .en ? english : chinese
        sourceLanguageCode = direction == .en ? "zh-Hans" : "en"
    }

    init(sourceLanguageIdentifier: String, direction: TranslationDirection) {
        let normalizedSource = TranslationDirection.normalizeLanguageCode(sourceLanguageIdentifier)
            ?? sourceLanguageIdentifier
        source = Locale.Language(identifier: normalizedSource)
        target = Locale.Language(identifier: direction == .en ? "en" : "zh-Hans")
        sourceLanguageCode = LocalTranslationReadiness.baseLanguageCode(for: normalizedSource) ?? normalizedSource
    }

    var configuration: TranslationSession.Configuration {
        .init(source: source, target: target)
    }

    func readiness() async -> LocalLanguageStatus {
        // Defense-in-depth same-language guard: never query or submit zh-* -> zh-Hans.
        if target.languageCode?.identifier.lowercased() == "zh",
           source.languageCode?.identifier.lowercased() == "zh"
        {
            return .unsupported
        }
        return Self.mapStatus(await LanguageAvailability().status(from: source, to: target))
    }

    static func mapStatus(_ status: LanguageAvailability.Status) -> LocalLanguageStatus {
        switch status {
        case .installed: .installed
        case .supported: .missingModel
        case .unsupported: .unsupported
        @unknown default: .unsupported
        }
    }
}

@available(macOS 15, *)
@Observable
@MainActor
final class AppleTranslationEngine: LocalTranslationEngine {
    struct ViewRequest: Equatable {
        let id: UUID
        let sourceLanguageIdentifier: String
        let direction: TranslationDirection
    }

    private(set) var viewRequest: ViewRequest?
    @ObservationIgnored private var isSessionRunning = false
    @ObservationIgnored private var sourceText: String?
    @ObservationIgnored private var continuation: CheckedContinuation<String, Error>?
    @ObservationIgnored private var startupTimeout: Task<Void, Never>?

    func checkReadiness() async -> LocalTranslationReadiness {
        let availability = LanguageAvailability()
        let english = Locale.Language(identifier: "en")
        let chinese = Locale.Language(identifier: "zh-Hans")

        let englishToChinese = AppleLanguagePair.mapStatus(await availability.status(from: english, to: chinese))
        let chineseToEnglish = AppleLanguagePair.mapStatus(await availability.status(from: chinese, to: english))

        let supportedLanguages = await availability.supportedLanguages
        var additionalLanguages: [LocalLanguageAvailability] = []
        additionalLanguages.reserveCapacity(supportedLanguages.count)

        for language in supportedLanguages {
            guard !Task.isCancelled else { break }
            guard let baseCode = language.languageCode?.identifier.lowercased(),
                  baseCode != "en",
                  baseCode != "zh"
            else {
                continue
            }
            let status = AppleLanguagePair.mapStatus(await availability.status(from: language, to: chinese))
            guard status != .unsupported else { continue }
            additionalLanguages.append(
                LocalLanguageAvailability(
                    languageCode: baseCode,
                    localeIdentifier: language.minimalIdentifier,
                    status: status
                )
            )
        }

        return LocalTranslationReadiness(
            englishToChinese: englishToChinese,
            chineseToEnglish: chineseToEnglish,
            additionalLanguages: additionalLanguages
        )
    }

    func translate(
        text: String,
        sourceLanguageIdentifier: String,
        direction: TranslationDirection
    ) async throws -> String {
        let pair = AppleLanguagePair(sourceLanguageIdentifier: sourceLanguageIdentifier, direction: direction)
        if let error = await pair.readiness().error(forSourceLanguageCode: pair.sourceLanguageCode) {
            throw error
        }
        try Task.checkCancellation()

        if #available(macOS 26, *) {
            let session = TranslationSession(installedSource: pair.source, target: pair.target)
            do {
                return try await withTaskCancellationHandler {
                    let response = try await session.translate(text)
                    try Task.checkCancellation()
                    return response.targetText
                } onCancel: {
                    Task { @MainActor in session.cancel() }
                }
            } catch {
                try Task.checkCancellation()
                if let error = await pair.readiness().error(forSourceLanguageCode: pair.sourceLanguageCode) {
                    throw error
                }
                throw PoptransCore.TranslationError.localFailure
            }
        }

        // macOS 15 requires a SwiftUI-provided session. The attached Translation Card
        // owns the session. The router waits for the result, never stores the session.
        if let request = viewRequest {
            finish(id: request.id, result: .failure(CancellationError()))
        }
        let request = ViewRequest(
            id: UUID(),
            sourceLanguageIdentifier: sourceLanguageIdentifier,
            direction: direction
        )
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.continuation = continuation
                sourceText = text
                viewRequest = request
                startupTimeout = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(for: .seconds(10))
                        self?.finish(id: request.id, result: .failure(PoptransCore.TranslationError.localFailure))
                    } catch {}
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finish(id: request.id, result: .failure(CancellationError()))
            }
        }
    }

    func run(request: ViewRequest, session: TranslationSession) async {
        guard viewRequest == request, !isSessionRunning, let text = sourceText else { return }
        isSessionRunning = true
        startupTimeout?.cancel()
        startupTimeout = nil
        do {
            let pair = AppleLanguagePair(
                sourceLanguageIdentifier: request.sourceLanguageIdentifier,
                direction: request.direction
            )
            let readiness = await pair.readiness()
            try Task.checkCancellation()
            guard viewRequest == request else { return }
            if let error = readiness.error(forSourceLanguageCode: pair.sourceLanguageCode) { throw error }
            let response = try await session.translate(text)
            try Task.checkCancellation()
            finish(id: request.id, result: .success(response.targetText))
        } catch {
            if Task.isCancelled || error is CancellationError {
                finish(id: request.id, result: .failure(CancellationError()))
                return
            }
            if error is PoptransCore.TranslationError {
                finish(id: request.id, result: .failure(error))
                return
            }
            let pair = AppleLanguagePair(
                sourceLanguageIdentifier: request.sourceLanguageIdentifier,
                direction: request.direction
            )
            if let readinessError = await pair.readiness().error(forSourceLanguageCode: pair.sourceLanguageCode) {
                finish(id: request.id, result: .failure(readinessError))
                return
            }
            finish(id: request.id, result: .failure(PoptransCore.TranslationError.localFailure))
        }
    }

    func viewRemoved(request: ViewRequest) {
        finish(id: request.id, result: .failure(PoptransCore.TranslationError.localFailure))
    }

    private func finish(id: UUID, result: Result<String, Error>) {
        guard viewRequest?.id == id else { return }
        let completion = continuation
        continuation = nil
        isSessionRunning = false
        sourceText = nil
        startupTimeout?.cancel()
        startupTimeout = nil
        viewRequest = nil
        completion?.resume(with: result)
    }
}

@available(macOS 15, *)
struct AppleTranslationTaskHost: View {
    let engine: AppleTranslationEngine

    var body: some View {
        if let request = engine.viewRequest {
            Color.clear
                .frame(width: 0, height: 0)
                .translationTask(
                    AppleLanguagePair(
                        sourceLanguageIdentifier: request.sourceLanguageIdentifier,
                        direction: request.direction
                    ).configuration
                ) { session in
                    await engine.run(request: request, session: session)
                }
                .onDisappear { engine.viewRemoved(request: request) }
                .id(request.id)
        }
    }
}
