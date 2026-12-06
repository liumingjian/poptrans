#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Renders Poptrans Logo 2 (overlapping `文` / `A` cards on a pearl-white squircle)
// using the exact 100×100 vector geometry from Sources/Poptrans/LogoArtwork.swift,
// rasterizes all macOS iconset resolutions, and compiles them into an .icns file via iconutil.
// Kept intentionally standalone because `#!/usr/bin/env swift` scripts cannot import the
// `Poptrans` executable target directly; keep vector geometry synced with LogoArtwork.swift.

private func drawLogo2(in ctx: CGContext, pixelSize: Int) {
    let size = CGFloat(pixelSize)
    let scale = size / 100.0
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Flip to SVG top-down 100×100 coordinate space matching LogoArtwork.swift
    ctx.saveGState()
    ctx.translateBy(x: 0, y: size)
    ctx.scaleBy(x: scale, y: -scale)

    // 1. Pearl-white squircle backdrop: rect(3, 3, 94, 94, rx: 22)
    let squircleRect = CGRect(x: 3, y: 3, width: 94, height: 94)
    let squirclePath = CGPath(roundedRect: squircleRect, cornerWidth: 22, cornerHeight: 22, transform: nil)

    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()
    if let bgGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            CGColor(srgbRed: 0xEE / 255.0, green: 0xF2 / 255.0, blue: 0xF7 / 255.0, alpha: 1.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawLinearGradient(bgGradient, start: CGPoint(x: 50, y: 3), end: CGPoint(x: 50, y: 97), options: [])
    }
    ctx.restoreGState()

    ctx.addPath(squirclePath)
    ctx.setStrokeColor(CGColor(srgbRed: 15 / 255.0, green: 23 / 255.0, blue: 42 / 255.0, alpha: 0.09))
    ctx.setLineWidth(1.5)
    ctx.strokePath()

    // 2. Rear card (`文`): translate(38, 45) rotate(-13°)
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

    let dot = CGMutablePath()
    dot.move(to: CGPoint(x: -2.2, y: -17.5))
    dot.addLine(to: CGPoint(x: 2.4, y: -17.5))
    dot.addLine(to: CGPoint(x: 3.8, y: -11.5))
    dot.addLine(to: CGPoint(x: -0.8, y: -11.5))
    dot.closeSubpath()
    ctx.addPath(dot)
    ctx.fillPath()

    let crossbar = CGPath(
        roundedRect: CGRect(x: -14, y: -10.5, width: 28, height: 4.4),
        cornerWidth: 0.6,
        cornerHeight: 0.6,
        transform: nil
    )
    ctx.addPath(crossbar)
    ctx.fillPath()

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

    // 3. Front card (`A`): translate(62, 56) rotate(+13°)
    ctx.saveGState()
    ctx.translateBy(x: 62, y: 56)
    ctx.rotate(by: 13.0 * .pi / 180.0)

    let frontRect = CGRect(x: -22, y: -27, width: 44, height: 54)
    let frontPath = CGPath(roundedRect: frontRect, cornerWidth: 8.0, cornerHeight: 8.0, transform: nil)

    // Subtle drop shadow in base bitmap device coordinates (+Y is up, so downward offset is negative Y)
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: -1.5 * scale, height: -2.0 * scale),
        blur: 4.8 * scale,
        color: CGColor(srgbRed: 0x0F / 255.0, green: 0x26 / 255.0, blue: 0x54 / 255.0, alpha: 0.22)
    )
    ctx.addPath(frontPath)
    ctx.setFillColor(CGColor(srgbRed: 0x1B / 255.0, green: 0x62 / 255.0, blue: 0xE2 / 255.0, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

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
    ctx.restoreGState()
}

private func renderPNG(pixelSize: Int, to url: URL) throws {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        throw NSError(domain: "PoptransIconGenerator", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Failed to create CGContext for \(pixelSize)×\(pixelSize)",
        ])
    }

    drawLogo2(in: ctx, pixelSize: pixelSize)

    guard let image = ctx.makeImage(),
          let destination = CGImageDestinationCreateWithURL(
              url as CFURL,
              UTType.png.identifier as CFString,
              1,
              nil
          )
    else {
        throw NSError(domain: "PoptransIconGenerator", code: 2, userInfo: [
            NSLocalizedDescriptionKey: "Failed to initialize PNG destination at \(url.path)",
        ])
    }

    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "PoptransIconGenerator", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "Failed to finalize PNG at \(url.path)",
        ])
    }
}

private func main() throws {
    let outputPath: String
    if CommandLine.arguments.count > 1 {
        outputPath = CommandLine.arguments[1]
    } else {
        outputPath = "Resources/AppIcon.icns"
    }

    let outputURL = URL(fileURLWithPath: outputPath).standardizedFileURL
    let fileManager = FileManager.default
    try fileManager.createDirectory(
        at: outputURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )

    let workDir = fileManager.temporaryDirectory
        .appendingPathComponent("poptrans-iconset-\(UUID().uuidString)", isDirectory: true)
    let iconsetDir = workDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
    try fileManager.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: workDir) }

    let slots: [(filename: String, pixels: Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]

    for slot in slots {
        try renderPNG(
            pixelSize: slot.pixels,
            to: iconsetDir.appendingPathComponent(slot.filename)
        )
    }

    let iconutil = Process()
    iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    iconutil.arguments = ["-c", "icns", iconsetDir.path, "-o", outputURL.path]

    let stderrPipe = Pipe()
    iconutil.standardError = stderrPipe
    try iconutil.run()
    let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
    iconutil.waitUntilExit()

    guard iconutil.terminationStatus == 0 else {
        let errText = String(data: stderrData, encoding: .utf8) ?? ""
        throw NSError(domain: "PoptransIconGenerator", code: Int(iconutil.terminationStatus), userInfo: [
            NSLocalizedDescriptionKey: "iconutil exited with \(iconutil.terminationStatus): \(errText)",
        ])
    }
}

do {
    try main()
} catch {
    fputs("error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
