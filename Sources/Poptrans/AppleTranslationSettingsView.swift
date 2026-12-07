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
    private enum DownloadTarget: Equatable {
        case core
        case additional(languageCode: String, localeIdentifier: String, displayName: String)

        func matchesAdditional(_ languageCode: String) -> Bool {
            if case let .additional(code, _, _) = self {
                return code == languageCode
            }
            return false
        }
    }

    private enum FeedbackScope: Equatable {
        case core
        case additional
    }

    private enum FeedbackTone: Equatable {
        case neutral
        case success
        case error

        var color: Color {
            switch self {
            case .neutral: .secondary
            case .success: ThemeTokens.copiedGreen
            case .error: .red
            }
        }
    }

    private struct PreparationFeedback: Equatable {
        let scope: FeedbackScope
        let message: String
        let tone: FeedbackTone
    }

    let coordinator: PoptransCoordinator

    @ViewState private var configuration: TranslationSession.Configuration?
    @ViewState private var activeDownload: DownloadTarget?
    @ViewState private var pendingInstallTarget: DownloadTarget?
    @ViewState private var feedback: PreparationFeedback?
    @ViewState private var isAdditionalLanguagesExpanded = false

    private var isPreparing: Bool { activeDownload != nil }

    var body: some View {
        let readiness = coordinator.localReadiness
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("英语 → 简体中文", value: readiness.englishToChinese.label)
            LabeledContent("简体中文 → 英语", value: readiness.chineseToEnglish.label)

            HStack(spacing: 8) {
                Button("下载英语和简体中文") {
                    startCoreDownload(readiness: readiness)
                }
                .buttonStyle(.bordered)
                .disabled(isCoreDownloadDisabled(readiness))

                if activeDownload == .core {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let feedback, feedback.scope == .core {
                Text(feedback.message)
                    .font(.caption)
                    .foregroundStyle(feedback.tone.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !readiness.isUnsupportedOS {
                DisclosureGroup(isExpanded: $isAdditionalLanguagesExpanded) {
                    additionalLanguagesContent(readiness: readiness)
                        .padding(.top, 6)
                } label: {
                    HStack {
                        Text("更多离线语言（译为简体中文）")
                            .font(.callout)
                        Spacer()
                        Text(readiness.additionalLanguagesSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                if let feedback, feedback.scope == .additional {
                    Text(feedback.message)
                        .font(.caption)
                        .foregroundStyle(feedback.tone.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.callout)
        .onChange(of: coordinator.localReadiness) { _, newReadiness in
            updatePendingFeedbackIfInstalled(readiness: newReadiness)
        }
        .translationTask(configuration) { session in
            let target = activeDownload
            defer {
                activeDownload = nil
                configuration = nil
            }
            do {
                try await session.prepareTranslation()
                guard !Task.isCancelled else { return }
                await coordinator.refreshLocalReadiness()
                guard !Task.isCancelled else { return }
                applyCompletionFeedback(for: target, readiness: coordinator.localReadiness)
            } catch {
                guard !Task.isCancelled else { return }
                await coordinator.refreshLocalReadiness()
                guard !Task.isCancelled else { return }
                applyFailureFeedback(for: target, readiness: coordinator.localReadiness)
            }
        }
    }

    @ViewBuilder
    private func additionalLanguagesContent(readiness: LocalTranslationReadiness) -> some View {
        let languages = readiness.additionalLanguages
        if languages.isEmpty {
            let emptyMessage = (readiness.englishToChinese == .checking || readiness.chineseToEnglish == .checking)
                ? "正在检查系统支持的离线语言…"
                : "当前系统没有额外的可下载离线语言。"
            Text(emptyMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .center)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(ThemeTokens.sourceBand)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(ThemeTokens.divider, lineWidth: 1)
                )
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(languages.enumerated()), id: \.element.id) { index, entry in
                        additionalLanguageRow(entry: entry)
                        if index < languages.count - 1 {
                            Divider()
                                .padding(.leading, 10)
                        }
                    }
                }
            }
            .frame(height: min(CGFloat(languages.count) * 34, 224))
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(ThemeTokens.sourceBand)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(ThemeTokens.divider, lineWidth: 1)
            )
        }
    }

    @ViewBuilder
    private func additionalLanguageRow(entry: LocalLanguageAvailability) -> some View {
        let isDownloadingThisLanguage = activeDownload?.matchesAdditional(entry.languageCode) == true
        HStack(spacing: 8) {
            Text(entry.localizedChineseName)
                .font(.callout)
                .lineLimit(1)

            Spacer()

            if isDownloadingThisLanguage {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.small)
                    Text("准备中…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if entry.status == .installed {
                Text(entry.status.label)
                    .font(.caption)
                    .foregroundStyle(ThemeTokens.copiedGreen)
            } else if entry.status == .missingModel {
                Text(entry.status.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("下载") {
                    startAdditionalDownload(for: entry)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isPreparing)
                .accessibilityLabel("下载\(entry.localizedChineseName)离线语言")
            } else {
                Text(entry.status.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func isCoreDownloadDisabled(_ readiness: LocalTranslationReadiness) -> Bool {
        isPreparing
            || readiness.isReady
            || (readiness.englishToChinese != .missingModel && readiness.chineseToEnglish != .missingModel)
    }

    private func startCoreDownload(readiness: LocalTranslationReadiness) {
        guard activeDownload == nil else { return }
        let direction: TranslationDirection = readiness.englishToChinese == .missingModel ? .zhCN : .en
        activeDownload = .core
        pendingInstallTarget = nil
        feedback = nil
        configuration = AppleLanguagePair(direction: direction).configuration
    }

    private func startAdditionalDownload(for entry: LocalLanguageAvailability) {
        guard activeDownload == nil, entry.status == .missingModel else { return }
        activeDownload = .additional(
            languageCode: entry.languageCode,
            localeIdentifier: entry.localeIdentifier,
            displayName: entry.localizedChineseName
        )
        pendingInstallTarget = nil
        feedback = nil
        configuration = AppleLanguagePair(
            sourceLanguageIdentifier: entry.localeIdentifier,
            direction: .zhCN
        ).configuration
    }

    private func applyCompletionFeedback(
        for target: DownloadTarget?,
        readiness: LocalTranslationReadiness
    ) {
        switch target {
        case .core, nil:
            if readiness.isReady {
                pendingInstallTarget = nil
                feedback = PreparationFeedback(
                    scope: .core,
                    message: "英语和简体中文离线语言已下载。",
                    tone: .success
                )
            } else {
                pendingInstallTarget = .core
                feedback = PreparationFeedback(
                    scope: .core,
                    message: "下载完成后将自动更新语言状态。",
                    tone: .neutral
                )
            }
        case let .additional(languageCode, _, displayName):
            if readiness.statusToSimplifiedChinese(for: languageCode) == .installed {
                pendingInstallTarget = nil
                feedback = PreparationFeedback(
                    scope: .additional,
                    message: "\(displayName)离线语言已下载。",
                    tone: .success
                )
            } else {
                pendingInstallTarget = target
                feedback = PreparationFeedback(
                    scope: .additional,
                    message: "已提交\(displayName)下载请求，下载完成后将自动更新语言状态。",
                    tone: .neutral
                )
            }
        }
    }

    private func applyFailureFeedback(
        for target: DownloadTarget?,
        readiness: LocalTranslationReadiness
    ) {
        switch target {
        case .core, nil:
            if readiness.isReady {
                pendingInstallTarget = nil
                feedback = PreparationFeedback(
                    scope: .core,
                    message: "英语和简体中文离线语言已下载。",
                    tone: .success
                )
            } else {
                pendingInstallTarget = nil
                feedback = PreparationFeedback(
                    scope: .core,
                    message: "未能完成语言准备，请重试或在系统设置的语言与地区中检查翻译语言。",
                    tone: .error
                )
            }
        case let .additional(languageCode, _, displayName):
            if readiness.statusToSimplifiedChinese(for: languageCode) == .installed {
                pendingInstallTarget = nil
                feedback = PreparationFeedback(
                    scope: .additional,
                    message: "\(displayName)离线语言已下载。",
                    tone: .success
                )
            } else {
                pendingInstallTarget = nil
                feedback = PreparationFeedback(
                    scope: .additional,
                    message: "未能完成\(displayName)下载，请重试或在系统设置的语言与地区中检查翻译语言。",
                    tone: .error
                )
            }
        }
    }

    private func updatePendingFeedbackIfInstalled(readiness: LocalTranslationReadiness) {
        guard let pending = pendingInstallTarget else { return }
        switch pending {
        case .core:
            if readiness.isReady {
                pendingInstallTarget = nil
                feedback = PreparationFeedback(
                    scope: .core,
                    message: "英语和简体中文离线语言已下载。",
                    tone: .success
                )
            }
        case let .additional(languageCode, _, displayName):
            if readiness.statusToSimplifiedChinese(for: languageCode) == .installed {
                pendingInstallTarget = nil
                feedback = PreparationFeedback(
                    scope: .additional,
                    message: "\(displayName)离线语言已下载。",
                    tone: .success
                )
            }
        }
    }
}
