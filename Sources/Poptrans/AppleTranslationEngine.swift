import Foundation
import Observation
import PoptransCore
import SwiftUI
@preconcurrency import Translation

@available(macOS 15, *)
struct AppleLanguagePair {
    let source: Locale.Language
    let target: Locale.Language

    init(direction: TranslationDirection) {
        let english = Locale.Language(identifier: "en")
        let chinese = Locale.Language(identifier: "zh-Hans")
        source = direction == .en ? chinese : english
        target = direction == .en ? english : chinese
    }

    var configuration: TranslationSession.Configuration {
        .init(source: source, target: target)
    }

    func readiness() async -> LocalLanguageStatus {
        switch await LanguageAvailability().status(from: source, to: target) {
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
        let direction: TranslationDirection
    }

    private(set) var viewRequest: ViewRequest?
    @ObservationIgnored private var isSessionRunning = false
    @ObservationIgnored private var sourceText: String?
    @ObservationIgnored private var continuation: CheckedContinuation<String, Error>?
    @ObservationIgnored private var startupTimeout: Task<Void, Never>?

    func checkReadiness() async -> LocalTranslationReadiness {
        let englishToChinese = await AppleLanguagePair(direction: .zhCN).readiness()
        let chineseToEnglish = await AppleLanguagePair(direction: .en).readiness()
        return LocalTranslationReadiness(englishToChinese: englishToChinese, chineseToEnglish: chineseToEnglish)
    }

    func translate(text: String, direction: TranslationDirection) async throws -> String {
        let pair = AppleLanguagePair(direction: direction)
        if let error = await pair.readiness().error { throw error }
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
                if let error = await pair.readiness().error { throw error }
                throw PoptransCore.TranslationError.localFailure
            }
        }

        // macOS 15 requires a SwiftUI-provided session. The attached Translation Card
        // owns the session. The router waits for the result, never stores the session.
        if let request = viewRequest {
            finish(id: request.id, result: .failure(CancellationError()))
        }
        let request = ViewRequest(id: UUID(), direction: direction)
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
            let readiness = await AppleLanguagePair(direction: request.direction).readiness()
            try Task.checkCancellation()
            guard viewRequest == request else { return }
            if let error = readiness.error { throw error }
            let response = try await session.translate(text)
            try Task.checkCancellation()
            finish(id: request.id, result: .success(response.targetText))
        } catch {
            finish(id: request.id, result: .failure(error))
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
                .translationTask(AppleLanguagePair(direction: request.direction).configuration) { session in
                    await engine.run(request: request, session: session)
                }
                .onDisappear { engine.viewRemoved(request: request) }
                .id(request.id)
        }
    }
}
