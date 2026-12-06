import AppKit
import CoreGraphics
import SwiftUI

/// Renders Poptrans Logo 2 (overlapping `文` / `A` cards) and the `16×16pt` monochrome menu-bar template icon.
enum LogoArtwork {
    /// Renders full-color Logo 2 at `size` (scaled from the canonical `100×100` SVG coordinate space).
    @MainActor
    static func makeBadgeLogoImage(size: CGFloat = ThemeTokens.badgeLogoSize, includeSquircle: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let scale = rect.width / 100.0
            ctx.saveGState()
            ctx.scaleBy(x: scale, y: scale)
            drawFullColorLogo2(in: ctx, includeSquircle: includeSquircle)
            ctx.restoreGState()
            return true
        }
        image.isTemplate = false
        return image
    }

    /// Renders the `16×16pt` monochrome template icon for the macOS menu bar (`isTemplate = true`).
    @MainActor
    static func makeMenuBarTemplateIcon(dimmed: Bool = false) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            if dimmed {
                ctx.setAlpha(0.44)
            }
            drawMenuBarTemplateMark(in: ctx)
            ctx.restoreGState()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Poptrans"
        return image
    }

    // MARK: - Canonical 100×100 Full-Color Logo 2

    private static func drawFullColorLogo2(in ctx: CGContext, includeSquircle: Bool) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        if includeSquircle {
            let squircleRect = CGRect(x: 3, y: 3, width: 94, height: 94)
            let squirclePath = CGPath(roundedRect: squircleRect, cornerWidth: 22, cornerHeight: 22, transform: nil)
            ctx.saveGState()
            ctx.addPath(squirclePath)
            ctx.clip()
            if let gradient = CGGradient(
                colorsSpace: colorSpace,
                colors: [
                    CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
                    CGColor(srgbRed: 0xEE / 255.0, green: 0xF2 / 255.0, blue: 0xF7 / 255.0, alpha: 1.0),
                ] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 50, y: 3), end: CGPoint(x: 50, y: 97), options: [])
            }
            ctx.restoreGState()

            ctx.addPath(squirclePath)
            ctx.setStrokeColor(CGColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.09))
            ctx.setLineWidth(1.5)
            ctx.strokePath()
        }

        // Rear card (`文`): translate(38, 45) rotate(-13°)
        ctx.saveGState()
        ctx.translateBy(x: 38, y: 45)
        ctx.rotate(by: -13.0 * .pi / 180.0)

        let rearRect = CGRect(x: -21, y: -26, width: 42, height: 51)
        let rearPath = CGPath(roundedRect: rearRect, cornerWidth: 7.5, cornerHeight: 7.5, transform: nil)
        ctx.saveGState()
        ctx.addPath(rearPath)
        ctx.clip()
        if let rearGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(srgbRed: 0xD2 / 255.0, green: 0xDB / 255.0, blue: 0xE7 / 255.0, alpha: 1.0),
                CGColor(srgbRed: 0xC1 / 255.0, green: 0xCD / 255.0, blue: 0xE0 / 255.0, alpha: 1.0),
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(rearGradient, start: CGPoint(x: -21, y: -26), end: CGPoint(x: 21, y: 25), options: [])
        }
        ctx.restoreGState()

        // `文` glyph (#1A2E50)
        let wenColor = CGColor(srgbRed: 0x1A / 255.0, green: 0x2E / 255.0, blue: 0x50 / 255.0, alpha: 1.0)
        ctx.setFillColor(wenColor)
        ctx.setStrokeColor(wenColor)

        // Top dot polygon
        let dot = CGMutablePath()
        dot.move(to: CGPoint(x: -2.2, y: -17.5))
        dot.addLine(to: CGPoint(x: 2.4, y: -17.5))
        dot.addLine(to: CGPoint(x: 3.8, y: -11.5))
        dot.addLine(to: CGPoint(x: -0.8, y: -11.5))
        dot.closeSubpath()
        ctx.addPath(dot)
        ctx.fillPath()

        // Crossbar
        let crossbar = CGPath(
            roundedRect: CGRect(x: -14, y: -10.5, width: 28, height: 4.4),
            cornerWidth: 0.6,
            cornerHeight: 0.6,
            transform: nil
        )
        ctx.addPath(crossbar)
        ctx.fillPath()

        // Curved strokes
        ctx.setLineWidth(4.5)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: -8.5, y: -8))
        ctx.addCurve(
            to: CGPoint(x: 13, y: 15),
            control1: CGPoint(x: -5.5, y: 2.5),
            control2: CGPoint(x: 2.5, y: 10.5)
        )
        ctx.move(to: CGPoint(x: 8.5, y: -8))
        ctx.addCurve(
            to: CGPoint(x: -13, y: 15),
            control1: CGPoint(x: 5.5, y: 2.5),
            control2: CGPoint(x: -2.5, y: 10.5)
        )
        ctx.strokePath()
        ctx.restoreGState()

        // Front card (`A`): translate(62, 56) rotate(+13°)
        ctx.saveGState()
        ctx.translateBy(x: 62, y: 56)
        ctx.rotate(by: 13.0 * .pi / 180.0)

        let frontRect = CGRect(x: -22, y: -27, width: 44, height: 54)
        let frontPath = CGPath(roundedRect: frontRect, cornerWidth: 8.0, cornerHeight: 8.0, transform: nil)

        // Subtle drop shadow behind front card
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: -1.5, height: 2.0),
            blur: 4.8,
            color: CGColor(srgbRed: 0x0F / 255.0, green: 0x26 / 255.0, blue: 0x54 / 255.0, alpha: 0.22)
        )
        ctx.addPath(frontPath)
        ctx.setFillColor(CGColor(srgbRed: 0x1B / 255.0, green: 0x62 / 255.0, blue: 0xE2 / 255.0, alpha: 1.0))
        ctx.fillPath()
        ctx.restoreGState()

        // Front card gradient fill
        ctx.saveGState()
        ctx.addPath(frontPath)
        ctx.clip()
        if let frontGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(srgbRed: 0x22 / 255.0, green: 0x6F / 255.0, blue: 0xF2 / 255.0, alpha: 1.0),
                CGColor(srgbRed: 0x14 / 255.0, green: 0x53 / 255.0, blue: 0xCE / 255.0, alpha: 1.0),
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(frontGradient, start: CGPoint(x: -22, y: -27), end: CGPoint(x: 22, y: 27), options: [])
        }
        ctx.restoreGState()

        // `A` glyph (#FFFFFF, even-odd fill)
        let glyphA = CGMutablePath()
        glyphA.move(to: CGPoint(x: -12.8, y: 14.5))
        glyphA.addLine(to: CGPoint(x: -2.4, y: -15.5))
        glyphA.addLine(to: CGPoint(x: 2.4, y: -15.5))
        glyphA.addLine(to: CGPoint(x: 12.8, y: 14.5))
        glyphA.addLine(to: CGPoint(x: 7.6, y: 14.5))
        glyphA.addLine(to: CGPoint(x: 5.1, y: 7.0))
        glyphA.addLine(to: CGPoint(x: -5.1, y: 7.0))
        glyphA.addLine(to: CGPoint(x: -7.6, y: 14.5))
        glyphA.closeSubpath()

        glyphA.move(to: CGPoint(x: -3.7, y: 2.6))
        glyphA.addLine(to: CGPoint(x: 3.7, y: 2.6))
        glyphA.addLine(to: CGPoint(x: 0.0, y: -8.6))
        glyphA.closeSubpath()

        ctx.addPath(glyphA)
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
        ctx.fillPath(using: .evenOdd)

        ctx.restoreGState()
    }

    // MARK: - 16×16 Monochrome Template Menu Bar Icon

    private static func drawMenuBarTemplateMark(in ctx: CGContext) {
        let ink = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1.0)
        let inkSoft = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.22)

        // Rear card: translate(5.8, 7.3) rotate(-12°)
        ctx.saveGState()
        ctx.translateBy(x: 5.8, y: 7.3)
        ctx.rotate(by: -12.0 * .pi / 180.0)
        let rearPath = CGPath(
            roundedRect: CGRect(x: -3.9, y: -4.8, width: 7.8, height: 9.4),
            cornerWidth: 1.6,
            cornerHeight: 1.6,
            transform: nil
        )
        ctx.addPath(rearPath)
        ctx.setFillColor(inkSoft)
        ctx.fillPath()
        ctx.addPath(rearPath)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(1.15)
        ctx.strokePath()

        // Simplified `文` strokes
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(1.05)
        ctx.setLineCap(.round)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: -3.0))
        ctx.addLine(to: CGPoint(x: 0, y: -1.8))
        ctx.move(to: CGPoint(x: -2.2, y: -1.3))
        ctx.addLine(to: CGPoint(x: 2.2, y: -1.3))
        ctx.move(to: CGPoint(x: -1.3, y: -0.9))
        ctx.addLine(to: CGPoint(x: 1.8, y: 2.4))
        ctx.move(to: CGPoint(x: 1.3, y: -0.9))
        ctx.addLine(to: CGPoint(x: -1.8, y: 2.4))
        ctx.strokePath()
        ctx.restoreGState()

        // Front card: translate(10.2, 8.9) rotate(+12°), solid 8.4×10 with even-odd negative-space `A`
        ctx.saveGState()
        ctx.translateBy(x: 10.2, y: 8.9)
        ctx.rotate(by: 12.0 * .pi / 180.0)

        let combined = CGMutablePath()
        combined.addRoundedRect(
            in: CGRect(x: -4.2, y: -5.0, width: 8.4, height: 10.0),
            cornerWidth: 1.6,
            cornerHeight: 1.6
        )
        // Outer A cutout (punched out via even-odd)
        combined.move(to: CGPoint(x: -2.4, y: 2.8))
        combined.addLine(to: CGPoint(x: -0.45, y: -2.8))
        combined.addLine(to: CGPoint(x: 0.45, y: -2.8))
        combined.addLine(to: CGPoint(x: 2.4, y: 2.8))
        combined.addLine(to: CGPoint(x: 1.35, y: 2.8))
        combined.addLine(to: CGPoint(x: 0.9, y: 1.4))
        combined.addLine(to: CGPoint(x: -0.9, y: 1.4))
        combined.addLine(to: CGPoint(x: -1.35, y: 2.8))
        combined.closeSubpath()
        // Inner counter triangle (stays filled via even-odd)
        combined.move(to: CGPoint(x: -0.65, y: 0.5))
        combined.addLine(to: CGPoint(x: 0.65, y: 0.5))
        combined.addLine(to: CGPoint(x: 0.0, y: -1.5))
        combined.closeSubpath()

        ctx.addPath(combined)
        ctx.setFillColor(ink)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }
}
