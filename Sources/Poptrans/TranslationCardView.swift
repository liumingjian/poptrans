import PoptransCore
import SwiftUI

/// Adaptive Light/Dark C2 (`SplitTone`) Translation Card displaying original text above translated output,
/// loading shimmer feedback, inline error with Retry, and one-click translation copy.
struct TranslationCardView: View {
    let state: PresentationState
    let side: PlacementSide
    let arrowOffsetX: CGFloat
    let onRetry: () -> Void
    let onCopy: () -> Void

    @ViewState private var isCopyHovered = false
    @ViewState private var didCopyRecently = false
    @ViewState private var copyResetTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: -ThemeTokens.arrowOverlap) {
            if side == .below {
                pointerRow(fillColor: ThemeTokens.sourceBand)
                    .zIndex(2)
            }

            cardBody

            if side == .above {
                pointerRow(fillColor: ThemeTokens.cardSurface)
                    .zIndex(2)
            }
        }
        .frame(width: ThemeTokens.cardWidth)
        .shadow(color: ThemeTokens.cardShadowPrimary, radius: 21, x: 0, y: 16)
        .shadow(color: ThemeTokens.cardShadowSecondary, radius: 5, x: 0, y: 3)
        .onDisappear {
            copyResetTask?.cancel()
        }
    }

    private func pointerRow(fillColor: Color) -> some View {
        let leadingPad = max(0, arrowOffsetX - ThemeTokens.arrowWidth / 2)
        return HStack(spacing: 0) {
            Spacer().frame(width: leadingPad)
            PointerArrowView(
                side: side,
                fillColor: fillColor,
                borderColor: ThemeTokens.cardBorder
            )
            Spacer(minLength: 0)
        }
        .frame(width: ThemeTokens.cardWidth)
    }

    @ViewBuilder
    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            sourceBand
            Rectangle()
                .fill(ThemeTokens.divider)
                .frame(height: 1)
            translationBand
        }
        .frame(width: ThemeTokens.cardWidth)
        .frame(maxHeight: ThemeTokens.cardMaxHeight)
        .background(ThemeTokens.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: ThemeTokens.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ThemeTokens.cardCornerRadius, style: .continuous)
                .strokeBorder(ThemeTokens.cardBorder, lineWidth: 1)
        )
    }

    private var sourceBand: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("原文 · \(directionLabel)")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(ThemeTokens.mutedLabel)

            ScrollView(.vertical) {
                Text(sourceText)
                    .font(.system(size: 12.5, weight: .regular))
                    .lineSpacing(4)
                    .foregroundStyle(ThemeTokens.sourceText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: ThemeTokens.cardSourceMaxHeight - 36)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ThemeTokens.sourceBand)
    }

    @ViewBuilder
    private var translationBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch state {
            case let .loading(_, direction, _):
                loadingContent(direction: direction)
            case let .translated(result, _):
                translatedContent(result: result)
            case let .error(_, _, message, _):
                errorContent(message: message)
            default:
                EmptyView()
            }
        }
        .padding(.top, 13)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ThemeTokens.cardSurface)
    }

    private func loadingContent(direction: TranslationDirection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ShimmerBar(widthFraction: 0.94)
            ShimmerBar(widthFraction: 0.82)
            ShimmerBar(widthFraction: 0.55)

            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
                    .frame(width: 12, height: 12)
                Text("正在翻译（\(direction.badgeLabel)）…")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(ThemeTokens.mutedLabel)
            }
            .padding(.top, 4)
        }
    }

    private func translatedContent(result: TranslationResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.vertical) {
                Text(result.translatedText)
                    .font(.system(size: 15, weight: .regular))
                    .lineSpacing(6)
                    .foregroundStyle(ThemeTokens.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 168)

            HStack {
                Spacer()
                Button(action: handleCopyTap) {
                    HStack(spacing: 5) {
                        Image(systemName: didCopyRecently ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                        Text(didCopyRecently ? "已复制" : "复制")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(didCopyRecently ? ThemeTokens.copiedGreen : ThemeTokens.primaryText)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 10)
                    .background(
                        Capsule()
                            .fill(isCopyHovered ? ThemeTokens.copyChipHover : ThemeTokens.copyChip)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(ThemeTokens.divider, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .onHover { isCopyHovered = $0 }
            }
        }
    }

    private func errorContent(message: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(message)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(ThemeTokens.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onRetry) {
                Text("重试")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(ThemeTokens.cobalt)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(ThemeTokens.errorSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(ThemeTokens.errorBorder, lineWidth: 1)
        )
    }

    private func handleCopyTap() {
        onCopy()
        didCopyRecently = true
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1800))
            if !Task.isCancelled {
                didCopyRecently = false
            }
        }
    }

    private var sourceText: String {
        switch state {
        case let .loading(snapshot, _, _): snapshot.text
        case let .translated(result, _): result.sourceText
        case let .error(snapshot, _, _, _): snapshot.text
        case let .badgeVisible(snapshot, _): snapshot.text
        case .idle: ""
        }
    }

    private var directionLabel: String {
        switch state {
        case let .loading(_, direction, _): direction.badgeLabel
        case let .translated(result, _): result.direction.badgeLabel
        case let .error(_, direction, _, _): direction.badgeLabel
        case .badgeVisible, .idle: ""
        }
    }
}

private struct ShimmerBar: View {
    let widthFraction: CGFloat
    @ViewState private var phase = false

    var body: some View {
        GeometryReader { proxy in
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(phase ? ThemeTokens.shimmerB : ThemeTokens.shimmerA)
                .frame(width: proxy.size.width * widthFraction, height: 13)
        }
        .frame(height: 13)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                phase = true
            }
        }
    }
}
