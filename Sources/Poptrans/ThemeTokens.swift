import AppKit
import PoptransCore
import SwiftUI

/// Property-wrapper alias for `SwiftUI.State` that bypasses macOS 27 SDK's `SwiftUIMacros.StateMacro`
/// (whose macro plugin is not shipped in CLT-only installations without Xcode.app).
typealias ViewState<Value> = SwiftUI.State<Value>

/// Adaptive Light/Dark C2 (`SplitTone`) visual tokens and geometry constants.
enum ThemeTokens {
    // MARK: - Geometry

    static let badgeDiameter: CGFloat = 32
    static let badgeLogoSize: CGFloat = 22

    static let cardWidth: CGFloat = CardResizeGeometry.defaultCardWidth
    static let cardMaxHeight: CGFloat = CardResizeGeometry.defaultCardMaxHeight
    static let cardSourceMaxHeight: CGFloat = CardResizeGeometry.defaultExpandedSourceMaxHeight
    static let cardCornerRadius: CGFloat = 13

    static let arrowWidth: CGFloat = 12
    static let arrowHeight: CGFloat = 7
    static let arrowOverlap: CGFloat = 1

    // MARK: - Colors (AppKit dynamic providers)

    static let cardSurfaceNS = dynamicColor(
        light: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        dark: NSColor(srgbRed: 0x1E / 255.0, green: 0x21 / 255.0, blue: 0x28 / 255.0, alpha: 1.0)
    )

    static let sourceBandNS = dynamicColor(
        light: NSColor(srgbRed: 0xF2 / 255.0, green: 0xF5 / 255.0, blue: 0xFA / 255.0, alpha: 1.0),
        dark: NSColor(srgbRed: 0x14 / 255.0, green: 0x17 / 255.0, blue: 0x1D / 255.0, alpha: 1.0)
    )

    static let cardBorderNS = dynamicColor(
        light: NSColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.17),
        dark: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.21)
    )

    static let dividerNS = dynamicColor(
        light: NSColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.085),
        dark: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.095)
    )

    static let primaryTextNS = dynamicColor(
        light: NSColor(srgbRed: 0x0F / 255.0, green: 0x17 / 255.0, blue: 0x2A / 255.0, alpha: 1.0),
        dark: NSColor(srgbRed: 0xF1 / 255.0, green: 0xF5 / 255.0, blue: 0xF9 / 255.0, alpha: 1.0)
    )

    static let sourceTextNS = dynamicColor(
        light: NSColor(srgbRed: 0x5B / 255.0, green: 0x66 / 255.0, blue: 0x78 / 255.0, alpha: 1.0),
        dark: NSColor(srgbRed: 0x9B / 255.0, green: 0xA7 / 255.0, blue: 0xBC / 255.0, alpha: 1.0)
    )

    static let mutedLabelNS = NSColor(srgbRed: 0x7C / 255.0, green: 0x87 / 255.0, blue: 0x9B / 255.0, alpha: 1.0)

    static let copyChipNS = dynamicColor(
        light: NSColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.055),
        dark: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.085)
    )

    static let copyChipHoverNS = dynamicColor(
        light: NSColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.11),
        dark: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.15)
    )

    static let copiedGreenNS = NSColor(srgbRed: 0x16 / 255.0, green: 0xA3 / 255.0, blue: 0x4A / 255.0, alpha: 1.0)
    static let cobaltNS = NSColor(srgbRed: 0x1B / 255.0, green: 0x66 / 255.0, blue: 0xEA / 255.0, alpha: 1.0)
    static let cobaltHoverNS = NSColor(srgbRed: 0x15 / 255.0, green: 0x55 / 255.0, blue: 0xCC / 255.0, alpha: 1.0)

    static let errorSurfaceNS = NSColor(srgbRed: 220 / 255.0, green: 38 / 255.0, blue: 38 / 255.0, alpha: 0.09)
    static let errorBorderNS = NSColor(srgbRed: 220 / 255.0, green: 38 / 255.0, blue: 38 / 255.0, alpha: 0.22)

    static let shimmerANS = dynamicColor(
        light: NSColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.06),
        dark: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.07)
    )

    static let shimmerBNS = dynamicColor(
        light: NSColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.13),
        dark: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.15)
    )

    static let badgeSurfaceNS = dynamicColor(
        light: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        dark: NSColor(srgbRed: 0x26 / 255.0, green: 0x2B / 255.0, blue: 0x35 / 255.0, alpha: 1.0)
    )

    static let badgeBorderNS = dynamicColor(
        light: NSColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.13),
        dark: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.19)
    )

    static let cardShadowPrimaryNS = dynamicColor(
        light: NSColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.16),
        dark: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.58)
    )

    static let cardShadowSecondaryNS = dynamicColor(
        light: NSColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.07),
        dark: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.38)
    )

    static let badgeShadowPrimaryNS = dynamicColor(
        light: NSColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.16),
        dark: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.52)
    )

    static let badgeShadowSecondaryNS = dynamicColor(
        light: NSColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.10),
        dark: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.36)
    )

    // MARK: - SwiftUI Colors

    static var cardSurface: Color { Color(nsColor: cardSurfaceNS) }
    static var sourceBand: Color { Color(nsColor: sourceBandNS) }
    static var cardBorder: Color { Color(nsColor: cardBorderNS) }
    static var divider: Color { Color(nsColor: dividerNS) }
    static var primaryText: Color { Color(nsColor: primaryTextNS) }
    static var sourceText: Color { Color(nsColor: sourceTextNS) }
    static var mutedLabel: Color { Color(nsColor: mutedLabelNS) }
    static var copyChip: Color { Color(nsColor: copyChipNS) }
    static var copyChipHover: Color { Color(nsColor: copyChipHoverNS) }
    static var copiedGreen: Color { Color(nsColor: copiedGreenNS) }
    static var cobalt: Color { Color(nsColor: cobaltNS) }
    static var cobaltHover: Color { Color(nsColor: cobaltHoverNS) }
    static var errorSurface: Color { Color(nsColor: errorSurfaceNS) }
    static var errorBorder: Color { Color(nsColor: errorBorderNS) }
    static var shimmerA: Color { Color(nsColor: shimmerANS) }
    static var shimmerB: Color { Color(nsColor: shimmerBNS) }
    static var badgeSurface: Color { Color(nsColor: badgeSurfaceNS) }
    static var badgeBorder: Color { Color(nsColor: badgeBorderNS) }
    static var cardShadowPrimary: Color { Color(nsColor: cardShadowPrimaryNS) }
    static var cardShadowSecondary: Color { Color(nsColor: cardShadowSecondaryNS) }
    static var badgeShadowPrimary: Color { Color(nsColor: badgeShadowPrimaryNS) }
    static var badgeShadowSecondary: Color { Color(nsColor: badgeShadowSecondaryNS) }

    private static func dynamicColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }
}
