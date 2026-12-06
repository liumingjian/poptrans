import AppKit
import PoptransCore
import SwiftUI

/// Directional `12×7pt` pointer arrow overlapping the panel edge by `1pt` to eliminate any hairline seam.
struct PointerArrowView: View {
    let side: PlacementSide
    let fillColor: Color
    let borderColor: Color

    var body: some View {
        ZStack {
            PointerFillShape(side: side)
                .fill(fillColor)
            PointerStrokeShape(side: side)
                .stroke(borderColor, style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
        }
        .frame(width: ThemeTokens.arrowWidth, height: ThemeTokens.arrowHeight)
    }
}

private struct PointerFillShape: Shape {
    let side: PlacementSide

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch side {
        case .above:
            // Panel above selection -> arrow at bottom pointing down
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.closeSubpath()
        case .below:
            // Panel below selection -> arrow at top pointing up
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

private struct PointerStrokeShape: Shape {
    let side: PlacementSide

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch side {
        case .above:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        case .below:
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        }
        return path
    }
}

/// Compact `32×32pt` circular Logo 2 Trigger Badge with directional pointer arrow and no text label.
struct TriggerBadgeView: View {
    let side: PlacementSide
    let onTap: () -> Void

    @ViewState private var isHovered = false
    @ViewState private var isPressed = false
    @ViewState private var hasAppeared = false

    private static let cachedLogoImage: NSImage = LogoArtwork.makeBadgeLogoImage(
        size: ThemeTokens.badgeLogoSize,
        includeSquircle: false
    )

    var body: some View {
        VStack(spacing: -ThemeTokens.arrowOverlap) {
            if side == .below {
                PointerArrowView(
                    side: .below,
                    fillColor: ThemeTokens.badgeSurface,
                    borderColor: ThemeTokens.badgeBorder
                )
                .zIndex(1)
            }

            Button(action: onTap) {
                ZStack {
                    Circle()
                        .fill(ThemeTokens.badgeSurface)
                    Image(nsImage: Self.cachedLogoImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: ThemeTokens.badgeLogoSize, height: ThemeTokens.badgeLogoSize)
                    Circle()
                        .strokeBorder(ThemeTokens.badgeBorder, lineWidth: 1)
                }
                .frame(width: ThemeTokens.badgeDiameter, height: ThemeTokens.badgeDiameter)
            }
            .buttonStyle(.plain)
            .help("翻译选中文本")
            .accessibilityLabel("翻译选中文本")
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in isPressed = true }
                    .onEnded { _ in isPressed = false }
            )

            if side == .above {
                PointerArrowView(
                    side: .above,
                    fillColor: ThemeTokens.badgeSurface,
                    borderColor: ThemeTokens.badgeBorder
                )
                .zIndex(1)
            }
        }
        .scaleEffect(effectiveScale)
        .opacity(hasAppeared ? 1.0 : 0.0)
        .shadow(color: ThemeTokens.badgeShadowPrimary, radius: 7, x: 0, y: 4)
        .shadow(color: ThemeTokens.badgeShadowSecondary, radius: 1.5, x: 0, y: 1)
        .onAppear {
            withAnimation(.easeOut(duration: 0.14)) {
                hasAppeared = true
            }
        }
    }

    private var effectiveScale: CGFloat {
        if !hasAppeared { return 0.96 }
        if isPressed { return 0.96 }
        if isHovered { return 1.06 }
        return 1.0
    }
}
