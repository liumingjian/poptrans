import PoptransCore
import SwiftUI
@preconcurrency import Translation

struct AppleTranslationSettingsView: View {
    let coordinator: PoptransCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Apple 本地翻译")
                .font(.subheadline.weight(.medium))

            if #available(macOS 15, *) {
                AppleLanguagePreparationView(coordinator: coordinator)
            } else {
                Text("需要 macOS 15 或更新版本。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

@available(macOS 15, *)
private struct AppleLanguagePreparationView: View {
    let coordinator: PoptransCoordinator
    @ViewState private var configuration: TranslationSession.Configuration?
    @ViewState private var isPreparing = false
    @ViewState private var feedback: String?

    var body: some View {
        let readiness = coordinator.localReadiness
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("英语 → 简体中文", value: readiness.englishToChinese.label)
            LabeledContent("简体中文 → 英语", value: readiness.chineseToEnglish.label)
            HStack {
                Button("下载英语和简体中文") {
                    isPreparing = true
                    feedback = nil
                    let direction: TranslationDirection = readiness.englishToChinese == .missingModel ? .zhCN : .en
                    configuration = AppleLanguagePair(direction: direction).configuration
                }
                .buttonStyle(.bordered)
                .disabled(isPreparing || readiness.isReady ||
                          (readiness.englishToChinese != .missingModel && readiness.chineseToEnglish != .missingModel))
                if isPreparing { ProgressView().controlSize(.small) }
            }
            if let feedback {
                Text(feedback).font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .translationTask(configuration) { session in
            defer {
                isPreparing = false
                configuration = nil
            }
            do {
                try await session.prepareTranslation()
                guard !Task.isCancelled else { return }
                feedback = "下载完成后将自动更新语言状态。"
            } catch {
                guard !Task.isCancelled else { return }
                feedback = "未能完成语言准备，请重试或在系统设置的语言与地区中检查翻译语言。"
            }
            await coordinator.refreshLocalReadiness()
        }
    }
}
