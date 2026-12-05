import PoptransCore
import SwiftUI

/// Minimal `#2` Settings window allowing the user to store their Google Cloud Translation API Key
/// in macOS Keychain and check Accessibility permission so the tracer bullet is immediately runnable.
/// `#6` expands this with live connectivity testing and Exclusion List management.
struct SettingsView: View {
    let environment: any DesktopEnvironment

    @ViewState private var apiKeyInput: String = ""
    @ViewState private var statusMessage: String?
    @ViewState private var isAccessibilityTrusted: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Poptrans 设置")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                Text("Google Cloud Translation API Key")
                    .font(.subheadline.weight(.medium))
                HStack(spacing: 8) {
                    SecureField("粘贴你的 API Key", text: $apiKeyInput)
                        .textFieldStyle(.roundedBorder)
                    Button("保存") {
                        saveKey()
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("辅助功能权限")
                        .font(.subheadline.weight(.medium))
                    Text(isAccessibilityTrusted ? "已授权，可直接读取选中文本" : "未授权，请开启以读取系统选区")
                        .font(.caption)
                        .foregroundStyle(isAccessibilityTrusted ? .green : .secondary)
                }
                Spacer()
                Button("打开系统设置") {
                    environment.openAccessibilitySettings()
                }
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            apiKeyInput = (try? environment.loadAPIKey()) ?? ""
            isAccessibilityTrusted = environment.isAccessibilityTrusted()
        }
    }

    private func saveKey() {
        let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if trimmed.isEmpty {
                try environment.deleteAPIKey()
                statusMessage = "已从钥匙串清除 API Key"
            } else {
                try environment.saveAPIKey(trimmed)
                statusMessage = "已保存到 macOS 钥匙串"
            }
        } catch {
            statusMessage = "保存失败：\(error.localizedDescription)"
        }
    }
}
