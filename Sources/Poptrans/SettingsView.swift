import AppKit
import PoptransCore
import SwiftUI

/// Settings and first-run onboarding for translation, exclusions, and permissions.
struct SettingsView: View {
    let coordinator: PoptransCoordinator
    var onAccessibilityGranted: (@MainActor () -> Void)? = nil

    private enum FeedbackTone {
        case neutral
        case success
        case error
    }

    @ViewState private var apiKeyInput: String = ""
    @ViewState private var apiFeedbackMessage: String?
    @ViewState private var apiFeedbackTone: FeedbackTone = .neutral
    @ViewState private var isTestingConnectivity: Bool = false
    @ViewState private var isAccessibilityTrusted: Bool = false
    @ViewState private var isInputMonitoringTrusted: Bool = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerSection

                Divider()

                apiKeySection

                Divider()

                CloudAllowanceSettingsView(store: coordinator.allowanceStore)

                Divider()

                AppleTranslationSettingsView(coordinator: coordinator)

                Divider()

                exclusionListSection

                Divider()

                accessibilitySection

                inputMonitoringSection
            }
            .padding(20)
        }
        .frame(width: 460, height: 680)
        .onAppear {
            apiKeyInput = coordinator.loadSavedAPIKey() ?? ""
            let trusted = coordinator.environment.isAccessibilityTrusted()
            isAccessibilityTrusted = trusted
            isInputMonitoringTrusted = coordinator.environment.isInputMonitoringTrusted()
            if trusted {
                onAccessibilityGranted?()
            }
        }
        .task {
            while !Task.isCancelled {
                coordinator.allowanceStore.refresh()
                await coordinator.refreshLocalReadiness()
                let trusted = coordinator.environment.isAccessibilityTrusted()
                let becameTrusted = !isAccessibilityTrusted && trusted
                isAccessibilityTrusted = trusted
                isInputMonitoringTrusted = coordinator.environment.isInputMonitoringTrusted()
                if becameTrusted {
                    onAccessibilityGranted?()
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 12) {
            Image(nsImage: LogoArtwork.makeBadgeLogoImage(size: 34, includeSquircle: true))
                .resizable()
                .interpolation(.high)
                .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text("Poptrans 设置")
                    .font(.headline)
                Text(
                    coordinator.shouldShowOnboardingOnLaunch()
                        ? "准备 Apple 本地翻译或配置 Google 翻译，并授予系统权限。"
                        : "配置已就绪，Poptrans 会在非屏蔽应用中自动响应划词翻译。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Section 1: Google Cloud Translation API Key + Connectivity Test

    private var apiKeySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Google Cloud Translation API Key")
                .font(.subheadline.weight(.medium))

            HStack(spacing: 8) {
                SecureField("粘贴你的 API Key（保存至 macOS 钥匙串）", text: $apiKeyInput)
                    .textFieldStyle(.roundedBorder)

                Button("保存") {
                    saveKey()
                }
                .buttonStyle(.borderedProminent)

                Button {
                    runConnectivityTest()
                } label: {
                    if isTestingConnectivity {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.small)
                            Text("测试中")
                        }
                    } else {
                        Text("测试连接")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isTestingConnectivity)
            }

            if let apiFeedbackMessage {
                Text(apiFeedbackMessage)
                    .font(.caption)
                    .foregroundStyle(feedbackColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Section 2: Exclusion List Viewer & Remover

    private var exclusionListSection: some View {
        let excludedIDs = coordinator.exclusionStore.sortedExcludedBundleIDs

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("屏蔽应用列表（Exclusion List）")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text("\(excludedIDs.count) 个应用")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if excludedIDs.isEmpty {
                Text("当前无屏蔽应用，Poptrans 将在所有应用中启用划词翻译。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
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
                        ForEach(Array(excludedIDs.enumerated()), id: \.element) { index, bundleID in
                            let displayName = resolvedDisplayName(for: bundleID)
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(displayName)
                                        .font(.callout)
                                        .lineLimit(1)
                                    if displayName != bundleID {
                                        Text(bundleID)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }

                                Spacer()

                                Button("移除") {
                                    coordinator.removeExclusion(bundleID: bundleID)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(ThemeTokens.cobalt)
                                .font(.caption.weight(.medium))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)

                            if index < excludedIDs.count - 1 {
                                Divider()
                                    .padding(.leading, 10)
                            }
                        }
                    }
                }
                .frame(height: 156)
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
    }

    // MARK: - Section 3: Live Accessibility Permission Status

    private var accessibilitySection: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isAccessibilityTrusted ? ThemeTokens.copiedGreen : Color.orange)
                        .frame(width: 8, height: 8)
                    Text("辅助功能权限")
                        .font(.subheadline.weight(.medium))
                }
                Text(
                    isAccessibilityTrusted
                        ? "已授权，可直接读取系统选中文本与位置。"
                        : "未授权，请在“隐私与安全性 → 辅助功能”中勾选 Poptrans。"
                )
                .font(.caption)
                .foregroundStyle(isAccessibilityTrusted ? ThemeTokens.copiedGreen : .secondary)
            }

            Spacer()

            Button("打开系统设置") {
                coordinator.environment.openAccessibilitySettings()
            }
            .buttonStyle(.bordered)
        }
    }

    private var inputMonitoringSection: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isInputMonitoringTrusted ? ThemeTokens.copiedGreen : Color.orange)
                        .frame(width: 8, height: 8)
                    Text("输入监控权限")
                        .font(.subheadline.weight(.medium))
                }
                Text(
                    isInputMonitoringTrusted
                        ? "已授权，可响应划词和按键关闭。"
                        : "请在“隐私与安全性 → 输入监控”中开启 Poptrans，然后重新启动。"
                )
                .font(.caption)
                .foregroundStyle(isInputMonitoringTrusted ? ThemeTokens.copiedGreen : .secondary)
            }
            Spacer()
            Button("打开系统设置") {
                coordinator.environment.openInputMonitoringSettings()
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - Helpers


    private var feedbackColor: Color {
        switch apiFeedbackTone {
        case .neutral: .secondary
        case .success: ThemeTokens.copiedGreen
        case .error: .red
        }
    }

    private func saveKey() {
        let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try coordinator.saveAPIKey(trimmed)
            apiKeyInput = trimmed
            if trimmed.isEmpty {
                apiFeedbackMessage = "已从 macOS 钥匙串清除 API Key。"
                apiFeedbackTone = .neutral
            } else {
                apiFeedbackMessage = "API Key 已安全保存到 macOS 登录钥匙串。"
                apiFeedbackTone = .success
            }
        } catch {
            apiFeedbackMessage = "保存失败：\(error.localizedDescription)"
            apiFeedbackTone = .error
        }
    }

    private func runConnectivityTest() {
        let candidateKey = apiKeyInput
        isTestingConnectivity = true
        apiFeedbackMessage = "正在测试 Google Cloud Translation API v2 连通性…"
        apiFeedbackTone = .neutral

        Task { @MainActor in
            let result = await coordinator.testAPIConnectivity(apiKey: candidateKey)
            isTestingConnectivity = false
            switch result {
            case let .success(translation):
                apiFeedbackMessage = "连接成功（\(translation.sourceText) → \(translation.translatedText)）"
                apiFeedbackTone = .success
            case let .failure(error):
                apiFeedbackMessage = "连接失败：\(error.userMessage)"
                apiFeedbackTone = .error
            }
        }
    }

    private func resolvedDisplayName(for bundleID: String) -> String {
        if let known = coordinator.exclusionStore.displayName(for: bundleID) {
            return known
        }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
           let bundle = Bundle(url: appURL)
        {
            if let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
               !displayName.isEmpty
            {
                return displayName
            }
            if let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
               !name.isEmpty
            {
                return name
            }
            return appURL.deletingPathExtension().lastPathComponent
        }
        return bundleID
    }
}
