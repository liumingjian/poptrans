import AppKit
import PoptransCore
import SwiftUI

/// Adaptive Light/Dark C2 (`SplitTone`) Translation Card displaying a recessed original-text band
/// (3-line collapsed by default with conditional `展开原文` / `收起` toggle) above the high-contrast
/// translated output, loading shimmer feedback, inline error with Retry, partial text selection,
/// and bottom-right translation-only `复制` / `已复制` chip.
struct TranslationCardView: View {
    private static let horizontalPadding: CGFloat = 14
    private static let sourceFontSize: CGFloat = 12.5
    private static let sourceLineSpacing: CGFloat = 3.5
    private static let sourceCollapsedLineLimit = 3
    private static let sourceBandChromeHeight: CGFloat = 58 // 20pt V pad + ~18pt micro-tag + ~20pt toggle
    private static let compactSourceBandChromeHeight: CGFloat = 28 // 12pt V pad + ~14pt inline header/toggle + 2pt spacing

    private static let translatedFontSize: CGFloat = 15
    private static let translatedLineSpacing: CGFloat = 6
    private static let translationBandChromeHeight: CGFloat = 59 // 13pt top + 12pt bottom + 10pt gap + ~24pt copy chip

    let state: PresentationState
    let side: PlacementSide
    let arrowOffsetX: CGFloat
    let cardWidth: CGFloat
    let manualHeight: CGFloat?
    let expandedSourceMaxHeight: CGFloat
    let isSourceExpanded: Bool
    let onToggleSourceExpanded: () -> Void
    let onRetry: () -> Void
    let onOpenSettings: () -> Void
    let onCopy: () -> Void

    init(
        state: PresentationState,
        side: PlacementSide,
        arrowOffsetX: CGFloat,
        cardWidth: CGFloat = ThemeTokens.cardWidth,
        manualHeight: CGFloat? = nil,
        expandedSourceMaxHeight: CGFloat = ThemeTokens.cardSourceMaxHeight,
        isSourceExpanded: Bool,
        onToggleSourceExpanded: @escaping () -> Void,
        onRetry: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onCopy: @escaping () -> Void
    ) {
        self.state = state
        self.side = side
        self.arrowOffsetX = arrowOffsetX
        self.cardWidth = cardWidth
        self.manualHeight = manualHeight
        self.expandedSourceMaxHeight = expandedSourceMaxHeight
        self.isSourceExpanded = isSourceExpanded
        self.onToggleSourceExpanded = onToggleSourceExpanded
        self.onRetry = onRetry
        self.onOpenSettings = onOpenSettings
        self.onCopy = onCopy
    }

    @ViewState private var isExpandHovered = false
    @ViewState private var isCopyHovered = false
    @ViewState private var isRetryHovered = false
    @ViewState private var didCopyRecently = false
    @ViewState private var copyResetTask: Task<Void, Never>?

    private var contentWidth: CGFloat {
        max(1, cardWidth - Self.horizontalPadding * 2)
    }

    private var isCompactHeight: Bool {
        guard let manualHeight else { return false }
        return manualHeight < 152
    }

    private var effectiveSourceBandMaxHeight: CGFloat {
        guard let manualHeight else {
            return expandedSourceMaxHeight
        }
        let minimumTranslationHeight: CGFloat = if manualHeight < 136 {
            72
        } else if manualHeight < 152 {
            84
        } else {
            96
        }
        let availableForSource = max(44, manualHeight - 1 - minimumTranslationHeight)
        return min(expandedSourceMaxHeight, availableForSource)
    }

    private func sourceExpandedScrollMaxHeight(inlineToggle: Bool) -> CGFloat {
        let chrome = inlineToggle ? Self.compactSourceBandChromeHeight : Self.sourceBandChromeHeight
        return max(18, effectiveSourceBandMaxHeight - chrome)
    }

    var body: some View {
        let sourceMetrics = Self.measureText(
            sourceText,
            width: contentWidth,
            fontSize: Self.sourceFontSize,
            lineSpacing: Self.sourceLineSpacing
        )

        VStack(alignment: .leading, spacing: -ThemeTokens.arrowOverlap) {
            if side == .below {
                pointerRow(fillColor: ThemeTokens.sourceBand)
                    .zIndex(2)
            }

            cardBody(sourceMetrics: sourceMetrics)

            if side == .above {
                pointerRow(fillColor: ThemeTokens.cardSurface)
                    .zIndex(2)
            }
        }
        .frame(width: cardWidth)
        .shadow(color: ThemeTokens.cardShadowPrimary, radius: 21, x: 0, y: 16)
        .shadow(color: ThemeTokens.cardShadowSecondary, radius: 5, x: 0, y: 3)
        .onChange(of: sourceText) { _, _ in
            isExpandHovered = false
        }
        .onChange(of: state) { _, _ in
            copyResetTask?.cancel()
            copyResetTask = nil
            didCopyRecently = false
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    private func pointerRow(fillColor: Color) -> some View {
        let maxLeadingPad = max(0, cardWidth - ThemeTokens.arrowWidth)
        let leadingPad = min(max(0, arrowOffsetX - ThemeTokens.arrowWidth / 2), maxLeadingPad)
        return HStack(spacing: 0) {
            Spacer().frame(width: leadingPad)
            PointerArrowView(
                side: side,
                fillColor: fillColor,
                borderColor: ThemeTokens.cardBorder
            )
            Spacer(minLength: 0)
        }
        .frame(width: cardWidth)
    }

    private func cardBody(sourceMetrics: TextMetrics) -> some View {
        let estimatedSourceHeight = Self.estimatedSourceBandHeight(
            metrics: sourceMetrics,
            isExpanded: isSourceExpanded,
            maxBandHeight: effectiveSourceBandMaxHeight,
            expandedScrollMaxHeight: sourceExpandedScrollMaxHeight(inlineToggle: isCompactHeight)
        )

        return VStack(alignment: .leading, spacing: 0) {
            sourceBand(metrics: sourceMetrics)
            Rectangle()
                .fill(ThemeTokens.divider)
                .frame(height: 1)
            translationBand(estimatedSourceHeight: estimatedSourceHeight)
        }
        .frame(width: cardWidth)
        .modifier(CardBodyHeightModifier(manualHeight: manualHeight, defaultMaxHeight: ThemeTokens.cardMaxHeight))
        .background(ThemeTokens.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: ThemeTokens.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ThemeTokens.cardCornerRadius, style: .continuous)
                .strokeBorder(ThemeTokens.cardBorder, lineWidth: 1)
        )
    }

    private func sourceBand(metrics: TextMetrics) -> some View {
        let canExpand = metrics.lineCount > Self.sourceCollapsedLineLimit
        let collapsedChrome: CGFloat = canExpand ? Self.sourceBandChromeHeight : 38
        let collapsedNeedsClamp = manualHeight != nil
            && (ceil(metrics.collapsedHeight) + collapsedChrome > effectiveSourceBandMaxHeight)
        let useInlineToggle = isCompactHeight || collapsedNeedsClamp
        let scrollMaxHeight = sourceExpandedScrollMaxHeight(inlineToggle: useInlineToggle)
        let collapsedLineLimit: Int = if isCompactHeight || (collapsedNeedsClamp && effectiveSourceBandMaxHeight < 64) {
            1
        } else if collapsedNeedsClamp {
            2
        } else {
            Self.sourceCollapsedLineLimit
        }

        return VStack(alignment: .leading, spacing: useInlineToggle ? 2 : 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(sourceTagTitle)
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(ThemeTokens.mutedLabel)
                    .lineLimit(1)

                if useInlineToggle && canExpand {
                    Spacer(minLength: 4)
                    sourceExpandToggleButton(topPadding: 0)
                }
            }

            if isSourceExpanded && canExpand {
                let expandedHeight = min(ceil(metrics.fullHeight) + 2, scrollMaxHeight)
                ScrollView(.vertical) {
                    Text(sourceText)
                        .font(.system(size: Self.sourceFontSize, weight: .regular))
                        .lineSpacing(Self.sourceLineSpacing)
                        .foregroundStyle(ThemeTokens.sourceText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(height: expandedHeight)
            } else {
                Text(sourceText)
                    .font(.system(size: Self.sourceFontSize, weight: .regular))
                    .lineSpacing(Self.sourceLineSpacing)
                    .foregroundStyle(ThemeTokens.sourceText)
                    .lineLimit(collapsedLineLimit)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: !(isCompactHeight || collapsedNeedsClamp))
                    .textSelection(.enabled)
            }

            if !useInlineToggle && canExpand {
                sourceExpandToggleButton(topPadding: 2)
            }
        }
        .padding(.vertical, useInlineToggle ? 6 : 10)
        .padding(.horizontal, Self.horizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxHeight: effectiveSourceBandMaxHeight, alignment: .topLeading)
        .clipped()
        .background(ThemeTokens.sourceBand)
    }

    private func sourceExpandToggleButton(topPadding: CGFloat) -> some View {
        Button(action: toggleSourceExpansion) {
            Text(isSourceExpanded ? "收起" : "展开原文")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isExpandHovered ? ThemeTokens.cobaltHover : ThemeTokens.cobalt)
                .underline(isExpandHovered)
                .padding(.top, topPadding)
        }
        .buttonStyle(.plain)
        .onHover { isExpandHovered = $0 }
    }

    @ViewBuilder
    private func translationBand(estimatedSourceHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: isCompactHeight ? 6 : 10) {
            switch state {
            case let .loading(_, direction, _):
                loadingContent(direction: direction)
            case let .translated(result, _):
                translatedContent(result: result, estimatedSourceHeight: estimatedSourceHeight)
            case let .error(_, _, message, _):
                errorContent(message: message)
            default:
                EmptyView()
            }
        }
        .padding(.top, isCompactHeight ? 6 : 13)
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.bottom, isCompactHeight ? 6 : 12)
        .frame(
            maxWidth: .infinity,
            maxHeight: manualHeight == nil ? nil : .infinity,
            alignment: .topLeading
        )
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

    private func translatedContent(
        result: TranslationResult,
        estimatedSourceHeight: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: isCompactHeight ? 6 : 10) {
            if manualHeight != nil {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: isCompactHeight ? 6 : 8) {
                        translatedBodyText(result.translatedText)
                        if let notice = result.allowanceFallbackNotice {
                            allowanceFallbackNoticeText(notice)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                let translatedMetrics = Self.measureText(
                    result.translatedText,
                    width: contentWidth,
                    fontSize: Self.translatedFontSize,
                    lineSpacing: Self.translatedLineSpacing
                )
                let noticeHeight = result.allowanceFallbackNotice == nil ? CGFloat.zero : 48
                let availableScrollHeight = max(
                    72,
                    ThemeTokens.cardMaxHeight - estimatedSourceHeight - 1 - Self.translationBandChromeHeight - noticeHeight
                )
                let naturalHeight = max(24, ceil(translatedMetrics.fullHeight) + 2)
                let idealHeight = min(naturalHeight, availableScrollHeight)
                let minHeight = min(idealHeight, 44)

                ScrollView(.vertical) {
                    translatedBodyText(result.translatedText)
                }
                .frame(minHeight: minHeight, idealHeight: idealHeight, maxHeight: availableScrollHeight)

                if let notice = result.allowanceFallbackNotice {
                    allowanceFallbackNoticeText(notice)
                }
            }

            translatedFooter(result: result)
        }
        .frame(maxWidth: .infinity, maxHeight: manualHeight == nil ? nil : .infinity, alignment: .topLeading)
    }

    private func translatedBodyText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: Self.translatedFontSize, weight: .regular))
            .lineSpacing(Self.translatedLineSpacing)
            .foregroundStyle(ThemeTokens.primaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func allowanceFallbackNoticeText(_ notice: String) -> some View {
        Text(notice)
            .font(.caption)
            .foregroundStyle(ThemeTokens.mutedLabel)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func translatedFooter(result: TranslationResult) -> some View {
        HStack {
            Text(result.engineLabel)
                .font(.caption)
                .foregroundStyle(ThemeTokens.mutedLabel)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(action: handleCopyTap) {
                HStack(spacing: 5) {
                    Image(systemName: didCopyRecently ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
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
            .help("复制译文")
            .onHover { isCopyHovered = $0 }
        }
        .layoutPriority(1)
    }

    private func errorContent(message: String) -> some View {
        Group {
            if manualHeight != nil {
                VStack(alignment: .leading, spacing: isCompactHeight ? 4 : 6) {
                    ScrollView(.vertical) {
                        errorMessageText(message)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    HStack(spacing: 10) {
                        Spacer(minLength: 0)
                        settingsErrorButton
                        retryErrorButton
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                HStack(alignment: .center, spacing: 10) {
                    errorMessageText(message)

                    VStack(spacing: 8) {
                        retryErrorButton
                        settingsErrorButton
                    }
                    .fixedSize()
                }
            }
        }
        .padding(.vertical, isCompactHeight ? 5 : 8)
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

    private func errorMessageText(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12.5, weight: .regular))
            .foregroundStyle(ThemeTokens.primaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var retryErrorButton: some View {
        Button(action: onRetry) {
            Text("重试")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.vertical, isCompactHeight ? 3 : 5)
                .padding(.horizontal, 11)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isRetryHovered ? ThemeTokens.cobaltHover : ThemeTokens.cobalt)
                )
        }
        .buttonStyle(.plain)
        .onHover { isRetryHovered = $0 }
    }

    private var settingsErrorButton: some View {
        Button("设置…", action: onOpenSettings)
            .buttonStyle(.borderless)
            .font(.caption)
    }

    // MARK: - Actions

    private func toggleSourceExpansion() {
        onToggleSourceExpanded()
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

    // MARK: - Derived State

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
        case let .translated(result, _): result.badgeLabel
        case let .error(_, direction, _, _): direction.badgeLabel
        case .badgeVisible, .idle: ""
        }
    }

    private var sourceTagTitle: String {
        directionLabel.isEmpty ? "原文" : "原文 · \(directionLabel)"
    }

    // MARK: - Deterministic Text Measurement

    private struct TextMetrics {
        let lineCount: Int
        let fullHeight: CGFloat
        let collapsedHeight: CGFloat
    }

    private static func measureText(
        _ text: String,
        width: CGFloat,
        fontSize: CGFloat,
        lineSpacing: CGFloat
    ) -> TextMetrics {
        guard !text.isEmpty, width > 0 else {
            return TextMetrics(lineCount: 0, fullHeight: 0, collapsedHeight: 0)
        }

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = lineSpacing
        paragraphStyle.lineBreakMode = .byWordWrapping

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
            .paragraphStyle: paragraphStyle,
        ]

        let storage = NSTextStorage(string: text, attributes: attributes)
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)

        layoutManager.ensureLayout(for: container)

        var lineCount = 0
        var collapsedHeight: CGFloat = 0
        let fullGlyphRange = layoutManager.glyphRange(for: container)
        layoutManager.enumerateLineFragments(forGlyphRange: fullGlyphRange) { rect, _, _, _, _ in
            lineCount += 1
            if lineCount <= Self.sourceCollapsedLineLimit {
                collapsedHeight = rect.maxY
            }
        }

        let fullHeight = layoutManager.usedRect(for: container).height
        return TextMetrics(
            lineCount: lineCount,
            fullHeight: fullHeight,
            collapsedHeight: collapsedHeight
        )
    }

    private static func estimatedSourceBandHeight(
        metrics: TextMetrics,
        isExpanded: Bool,
        maxBandHeight: CGFloat,
        expandedScrollMaxHeight: CGFloat
    ) -> CGFloat {
        let canExpand = metrics.lineCount > Self.sourceCollapsedLineLimit
        let baseChrome: CGFloat = 38 // 20pt vertical pad + ~18pt micro-tag + spacing
        let toggleChrome: CGFloat = canExpand ? 20 : 0
        let textHeight: CGFloat
        if isExpanded && canExpand {
            textHeight = min(ceil(metrics.fullHeight) + 2, expandedScrollMaxHeight)
        } else {
            textHeight = ceil(metrics.collapsedHeight) + 2
        }
        return min(maxBandHeight, baseChrome + toggleChrome + textHeight)
    }
}

private struct CardBodyHeightModifier: ViewModifier {
    let manualHeight: CGFloat?
    let defaultMaxHeight: CGFloat

    func body(content: Content) -> some View {
        if let manualHeight {
            content.frame(height: manualHeight, alignment: .topLeading)
        } else {
            content.frame(maxHeight: defaultMaxHeight)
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
