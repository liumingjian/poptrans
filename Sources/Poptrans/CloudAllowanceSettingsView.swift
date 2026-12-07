import AppKit
import PoptransCore
import SwiftUI

struct CloudAllowanceSettingsView: View {
    let store: CloudTranslationAllowanceStore

    @StateObject private var inputs = AllowanceInputs()

    var body: some View {
        let usage = store.snapshot
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Google 月度翻译额度")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Link("Google Cloud Billing", destination: URL(string: "https://console.cloud.google.com/billing")!)
                    .font(.caption)
            }

            HStack {
                TextField("0–500,000", text: $inputs.limit)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 100)
                    .accessibilityLabel("每月字符额度")
                Text("字符 / 月")
                    .font(.caption)
                Button("保存") {
                    update {
                        let raw = inputs.limit.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let limit = Int(raw) else { throw CloudAllowanceError.invalidLimit }
                        try store.setLimit(limit)
                        inputs.limit = String(store.snapshot.limit)
                    }
                }
                .disabled(!usage.isAvailable)
                Spacer()
                Text("默认 480,000 · 0 停用 Google")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if usage.isAvailable {
                ProgressView(value: usage.progress)
                    .tint(usage.isNearLimit ? .orange : .accentColor)
                Text("估算已用 \(usage.used.formatted()) 字符 · 剩余 \(usage.remaining.formatted()) 字符")
                    .font(.caption)
                Text("下次重置：\(usage.nextReset.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if usage.limit == 0 {
                    Text("Google 翻译已停用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if usage.isExhausted {
                    Text("本月 Google 翻译额度已用完，后续未缓存请求仅允许本地翻译。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if usage.isNearLimit {
                    Text("本月 Google 翻译额度已使用 90% 以上。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if usage.openingUsageStatus == .deferred {
                    Text("本月已暂停 Google 翻译，下个账单月自动启用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                calibrationSection(usage: usage)
            } else {
                Text(CloudAllowanceError.unavailable.localizedDescription)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if let feedback = inputs.feedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Text("估算包含本机请求与手动校准值。实际费用以 Google Cloud Billing 为准。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            store.refresh()
            inputs.limit = String(store.snapshot.limit)
            inputs.opening = String(store.snapshot.openingUsage)
        }
        .onChange(of: usage.openingUsage) { _, newValue in
            inputs.opening = String(newValue)
        }
    }

    @ViewBuilder
    private func calibrationSection(usage: CloudAllowanceSnapshot) -> some View {
        DisclosureGroup(
            usage.openingUsage > 0
                ? "校准本月其他来源用量（当前 +\(usage.openingUsage.formatted())）"
                : "校准本月其他来源用量（可选）",
            isExpanded: $inputs.isCalibrationExpanded
        ) {
            HStack(spacing: 8) {
                TextField("0", text: $inputs.opening)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 100)
                    .accessibilityLabel("本月其他来源已用字符")
                Text("字符")
                    .font(.caption)
                Button("应用") {
                    update {
                        let raw = inputs.opening.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let opening = Int(raw) else { throw CloudAllowanceError.invalidOpeningUsage }
                        try store.setOpeningUsage(opening)
                        inputs.opening = String(store.snapshot.openingUsage)
                    }
                }
                Spacer()
            }
            .padding(.top, 4)
        }
        .font(.caption)
    }

    private func update(_ action: () throws -> Void) {
        do {
            try action()
            inputs.feedback = nil
        } catch {
            inputs.feedback = error.localizedDescription
        }
    }
}

@MainActor
private final class AllowanceInputs: ObservableObject {
    @Published var limit = ""
    @Published var opening = ""
    @Published var isCalibrationExpanded = false
    @Published var feedback: String?
}
