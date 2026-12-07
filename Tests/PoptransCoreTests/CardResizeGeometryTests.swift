import CoreGraphics
import Foundation
import PoptransCore
import Testing

@Suite("Translation Card Resize & Expanded Source Geometry")
struct CardResizeGeometryTests {
    @MainActor
    private func makeCoordinator(visibleFrames: [CGRect]) -> PoptransCoordinator {
        let env = FakeDesktopEnvironment()
        env.visibleFrames = visibleFrames
        return PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
    }

    // MARK: - Slice 1: All 4 Edges, Opposite-Edge Pinning & Lifting 360pt Height Cap

    @MainActor
    @Test("Dragging each of the 4 edges pins the opposite edge, ignores perpendicular drag, lifts the 360pt height cap, and keeps pointer aligned")
    func draggingFourEdgesPinsOppositeEdgeAndLiftsHeightCap() {
        let screen = CGRect(x: 0, y: 45, width: 1440, height: 830)
        let coordinator = makeCoordinator(visibleFrames: [screen])
        let anchor = AnchorRect(x: 500, y: 400, width: 120, height: 22) // midX = 560
        let initial = coordinator.placement(for: CGSize(width: 352, height: 180), anchor: anchor)
        #expect(initial.side == .above)
        #expect(initial.frame == CGRect(x: 384, y: 435, width: 352, height: 180))

        // Right edge: pins minX (384), ignores height delta
        let right = coordinator.resizedCardPlacement(
            from: initial,
            handle: .right,
            delta: CGSize(width: 120, height: 90),
            anchor: anchor
        )
        #expect(right.side == .above)
        #expect(right.frame == CGRect(x: 384, y: 435, width: 472, height: 180))
        #expect(right.arrowOffsetX == 176)
        #expect(right.frame.minX + right.arrowOffsetX == anchor.midX)

        // Left edge: pins maxX (736), shifts minX left and keeps pointer glued to anchor.midX
        let left = coordinator.resizedCardPlacement(
            from: initial,
            handle: .left,
            delta: CGSize(width: -100, height: -40),
            anchor: anchor
        )
        #expect(left.side == .above)
        #expect(left.frame == CGRect(x: 284, y: 435, width: 452, height: 180))
        #expect(left.frame.maxX == 736)
        #expect(left.arrowOffsetX == 276)
        #expect(left.frame.minX + left.arrowOffsetX == anchor.midX)

        // Top edge: pins minY (435), expands past default 360pt height cap to 400pt
        let top = coordinator.resizedCardPlacement(
            from: initial,
            handle: .top,
            delta: CGSize(width: 60, height: 220),
            anchor: anchor
        )
        #expect(top.side == .above)
        #expect(top.frame == CGRect(x: 384, y: 435, width: 352, height: 400))
        #expect(top.frame.height > 360)
        #expect(top.arrowOffsetX == 176)

        // Bottom edge: pins maxY (615), expands downward past 360pt height cap to 420pt
        let bottom = coordinator.resizedCardPlacement(
            from: initial,
            handle: .bottom,
            delta: CGSize(width: -50, height: -240),
            anchor: anchor
        )
        #expect(bottom.side == .above)
        #expect(bottom.frame == CGRect(x: 384, y: 195, width: 352, height: 420))
        #expect(bottom.frame.maxY == 615)
        #expect(bottom.frame.height > 360)
        #expect(bottom.arrowOffsetX == 176)
    }

    // MARK: - Slice 2: All 4 Corners & Opposite-Corner Pinning

    @MainActor
    @Test("Dragging each of the 4 corners pins the opposite corner, preserves placement side, and aligns pointer")
    func draggingFourCornersPinsOppositeCorner() {
        let screen = CGRect(x: 0, y: 45, width: 1440, height: 830)
        let coordinator = makeCoordinator(visibleFrames: [screen])
        let anchor = AnchorRect(x: 600, y: 800, width: 100, height: 20) // midX = 650
        let initial = coordinator.placement(for: CGSize(width: 352, height: 200), anchor: anchor)
        #expect(initial.side == .below)
        #expect(initial.frame == CGRect(x: 474, y: 587, width: 352, height: 200))

        // Top-left corner: pins bottom-right (826, 587)
        let topLeft = coordinator.resizedCardPlacement(
            from: initial,
            handle: .topLeft,
            delta: CGSize(width: -80, height: 40),
            anchor: anchor
        )
        #expect(topLeft.side == .below)
        #expect(topLeft.frame == CGRect(x: 394, y: 587, width: 432, height: 240))
        #expect(topLeft.frame.maxX == 826)
        #expect(topLeft.frame.minY == 587)
        #expect(topLeft.arrowOffsetX == 256)

        // Top-right corner: pins bottom-left (474, 587)
        let topRight = coordinator.resizedCardPlacement(
            from: initial,
            handle: .topRight,
            delta: CGSize(width: 110, height: 50),
            anchor: anchor
        )
        #expect(topRight.side == .below)
        #expect(topRight.frame == CGRect(x: 474, y: 587, width: 462, height: 250))
        #expect(topRight.arrowOffsetX == 176)

        // Bottom-left corner: pins top-right (826, 787) and exceeds 360pt height
        let bottomLeft = coordinator.resizedCardPlacement(
            from: initial,
            handle: .bottomLeft,
            delta: CGSize(width: -90, height: -250),
            anchor: anchor
        )
        #expect(bottomLeft.side == .below)
        #expect(bottomLeft.frame == CGRect(x: 384, y: 337, width: 442, height: 450))
        #expect(bottomLeft.frame.maxX == 826)
        #expect(bottomLeft.frame.maxY == 787)
        #expect(bottomLeft.arrowOffsetX == 266)

        // Bottom-right corner: pins top-left (474, 787) and exceeds 360pt height
        let bottomRight = coordinator.resizedCardPlacement(
            from: initial,
            handle: .bottomRight,
            delta: CGSize(width: 150, height: -300),
            anchor: anchor
        )
        #expect(bottomRight.side == .below)
        #expect(bottomRight.frame == CGRect(x: 474, y: 287, width: 502, height: 500))
        #expect(bottomRight.frame.minX == 474)
        #expect(bottomRight.frame.maxY == 787)
        #expect(bottomRight.arrowOffsetX == 176)
    }

    // MARK: - Slice 3: Minimum 260x120 Bounds & Pointer Clamping

    @MainActor
    @Test("Shrinking past 260x120 stops at minimum dimensions without shifting the pinned opposite edge or corner, and clamps arrowOffsetX within 12pt edge insets")
    func shrinkingStopsAtMinimumSizeAndClampsPointer() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let coordinator = makeCoordinator(visibleFrames: [screen])
        let anchor = AnchorRect(x: 500, y: 400, width: 120, height: 20) // midX = 560
        let initial = coordinator.placement(for: CGSize(width: 352, height: 220), anchor: anchor)
        #expect(initial.frame == CGRect(x: 384, y: 433, width: 352, height: 220))

        // Right edge over-shrinks leftward: minX stays 384, width stops at 260
        let minRight = coordinator.resizedCardPlacement(
            from: initial,
            handle: .right,
            delta: CGSize(width: -400, height: 0),
            anchor: anchor
        )
        #expect(minRight.frame == CGRect(x: 384, y: 433, width: 260, height: 220))

        // Left edge over-shrinks rightward: maxX stays 736, minX stops at 476
        let minLeft = coordinator.resizedCardPlacement(
            from: initial,
            handle: .left,
            delta: CGSize(width: 400, height: 0),
            anchor: anchor
        )
        #expect(minLeft.frame == CGRect(x: 476, y: 433, width: 260, height: 220))
        #expect(minLeft.frame.maxX == 736)

        // Top edge over-shrinks downward: minY stays 433, height stops at 120
        let minTop = coordinator.resizedCardPlacement(
            from: initial,
            handle: .top,
            delta: CGSize(width: 0, height: -300),
            anchor: anchor
        )
        #expect(minTop.frame == CGRect(x: 384, y: 433, width: 352, height: 120))

        // Bottom edge over-shrinks upward: maxY stays 653, minY stops at 533
        let minBottom = coordinator.resizedCardPlacement(
            from: initial,
            handle: .bottom,
            delta: CGSize(width: 0, height: 300),
            anchor: anchor
        )
        #expect(minBottom.frame == CGRect(x: 384, y: 533, width: 352, height: 120))
        #expect(minBottom.frame.maxY == 653)

        // Corner over-shrinks both axes: bottom-right (736, 433) stays pinned at 260x120
        let minTopLeft = coordinator.resizedCardPlacement(
            from: initial,
            handle: .topLeft,
            delta: CGSize(width: 300, height: -300),
            anchor: anchor
        )
        #expect(minTopLeft.frame == CGRect(x: 476, y: 433, width: 260, height: 120))

        // Pointer clamping at leading edge inset (12pt) when left edge moves past anchor.midX (80)
        let leftAnchor = AnchorRect(x: 60, y: 400, width: 40, height: 20)
        let leftInitial = coordinator.placement(for: CGSize(width: 352, height: 180), anchor: leftAnchor)
        let shrunkPastLeftAnchor = coordinator.resizedCardPlacement(
            from: leftInitial,
            handle: .left,
            delta: CGSize(width: 200, height: 0),
            anchor: leftAnchor
        )
        #expect(shrunkPastLeftAnchor.frame == CGRect(x: 106, y: 433, width: 260, height: 180))
        #expect(shrunkPastLeftAnchor.arrowOffsetX == 12)

        // Pointer clamping at trailing edge inset (width - 12 = 248pt) when right edge moves past anchor.midX (1380)
        let rightAnchor = AnchorRect(x: 1360, y: 400, width: 40, height: 20)
        let rightInitial = coordinator.placement(for: CGSize(width: 352, height: 180), anchor: rightAnchor)
        let shrunkPastRightAnchor = coordinator.resizedCardPlacement(
            from: rightInitial,
            handle: .right,
            delta: CGSize(width: -200, height: 0),
            anchor: rightAnchor
        )
        #expect(shrunkPastRightAnchor.frame == CGRect(x: 1074, y: 433, width: 260, height: 180))
        #expect(shrunkPastRightAnchor.arrowOffsetX == 248)
    }

    // MARK: - Slice 4: Active Display visibleFrame Clamping (Single & Multi-Monitor)

    @MainActor
    @Test("Expanding past single or multi-monitor visibleFrame edges clamps strictly inside the active display with screen padding while lifting the 360pt cap")
    func expandingClampsWithinActiveDisplayVisibleFrameAcrossMonitors() {
        let singleScreen = CGRect(x: 0, y: 45, width: 1440, height: 830) // safe X: 14...1426, Y: 59...861
        let singleCoordinator = makeCoordinator(visibleFrames: [singleScreen])
        let anchor = AnchorRect(x: 500, y: 400, width: 120, height: 22) // midX = 560
        let initial = singleCoordinator.placement(for: CGSize(width: 352, height: 180), anchor: anchor)

        let clampedTopLeft = singleCoordinator.resizedCardPlacement(
            from: initial,
            handle: .topLeft,
            delta: CGSize(width: -600, height: 600),
            anchor: anchor
        )
        #expect(clampedTopLeft.frame == CGRect(x: 14, y: 435, width: 722, height: 426))
        #expect(clampedTopLeft.arrowOffsetX == 546)

        let clampedBottomRight = singleCoordinator.resizedCardPlacement(
            from: initial,
            handle: .bottomRight,
            delta: CGSize(width: 1000, height: -800),
            anchor: anchor
        )
        #expect(clampedBottomRight.frame == CGRect(x: 384, y: 59, width: 1042, height: 556))
        #expect(clampedBottomRight.arrowOffsetX == 176)

        // Multi-monitor layout: primary + negative-X left secondary + offset right secondary
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let leftSecondary = CGRect(x: -1920, y: 0, width: 1920, height: 1055) // safe X: -1906...-14, Y: 14...1041
        let rightSecondary = CGRect(x: 1440, y: 70, width: 2560, height: 1345) // safe X: 1454...3986, Y: 84...1401
        let multiCoordinator = makeCoordinator(visibleFrames: [primary, leftSecondary, rightSecondary])

        // 1. Negative-X left secondary display: must not bleed onto primary (x >= 0) or above menu bar
        let leftAnchor = AnchorRect(x: -500, y: 500, width: 100, height: 20) // midX = -450
        let leftInitial = multiCoordinator.placement(for: CGSize(width: 352, height: 180), anchor: leftAnchor)
        #expect(leftInitial.frame == CGRect(x: -626, y: 533, width: 352, height: 180))

        let leftClampedTopRight = multiCoordinator.resizedCardPlacement(
            from: leftInitial,
            handle: .topRight,
            delta: CGSize(width: 1000, height: 600),
            anchor: leftAnchor
        )
        #expect(leftClampedTopRight.frame == CGRect(x: -626, y: 533, width: 612, height: 508))
        #expect(leftClampedTopRight.frame.maxX == -14)
        #expect(leftClampedTopRight.frame.maxY == 1041)
        #expect(leftClampedTopRight.arrowOffsetX == 176)

        let leftClampedBottomLeft = multiCoordinator.resizedCardPlacement(
            from: leftInitial,
            handle: .bottomLeft,
            delta: CGSize(width: -2000, height: -1000),
            anchor: leftAnchor
        )
        #expect(leftClampedBottomLeft.frame == CGRect(x: -1906, y: 14, width: 1632, height: 699))
        #expect(leftClampedBottomLeft.arrowOffsetX == 1456)

        // 2. Offset right secondary display: must not bleed back onto primary or across Dock (minY = 70)
        let rightAnchor = AnchorRect(x: 1600, y: 1300, width: 100, height: 20) // midX = 1650
        let rightInitial = multiCoordinator.placement(for: CGSize(width: 352, height: 200), anchor: rightAnchor)
        #expect(rightInitial.side == .below)
        #expect(rightInitial.frame == CGRect(x: 1474, y: 1087, width: 352, height: 200))

        let rightClampedBottomLeft = multiCoordinator.resizedCardPlacement(
            from: rightInitial,
            handle: .bottomLeft,
            delta: CGSize(width: -500, height: -1500),
            anchor: rightAnchor
        )
        #expect(rightClampedBottomLeft.side == .below)
        #expect(rightClampedBottomLeft.frame == CGRect(x: 1454, y: 84, width: 372, height: 1203))
        #expect(rightClampedBottomLeft.arrowOffsetX == 196)
    }

    // MARK: - Slice 5: Expanded Source Band Vertical Budget

    @MainActor
    @Test("Expanded source height budget stays at 148pt up to 370pt cards and scales to 40% of taller card heights")
    func expandedSourceMaxHeightScalesProportionallyAboveDefaultFloor() {
        let coordinator = makeCoordinator(visibleFrames: [CGRect(x: 0, y: 0, width: 1440, height: 900)])

        #expect(coordinator.expandedSourceMaxHeight(forCardHeight: 120) == 148)
        #expect(coordinator.expandedSourceMaxHeight(forCardHeight: 360) == 148)
        #expect(coordinator.expandedSourceMaxHeight(forCardHeight: 370) == 148)
        #expect(coordinator.expandedSourceMaxHeight(forCardHeight: 500) == 200)
        #expect(coordinator.expandedSourceMaxHeight(forCardHeight: 720) == 288)
    }

    // MARK: - Slice 6: Border-Straddling Resize Hit Zones & Unobstructed Interior

    @MainActor
    @Test("Border-straddling hit zones classify all 4 edges and 4 corners across inner/outer strips, keep interior controls unobstructed, and stay inside own-window hit bounds")
    func borderStraddlingHitZonesClassifyHandlesAndKeepInteriorUnobstructed() {
        let coordinator = makeCoordinator(visibleFrames: [CGRect(x: 0, y: 0, width: 1440, height: 900)])
        let body = CGRect(x: 100, y: 200, width: 352, height: 200) // X: 100...452, Y: 200...400
        let hitBounds = coordinator.cardInteractiveHitFrame(for: body)

        // All 4 edges (both outer strip outside border and narrow inner strip inside border)
        let edgeSamples: [(CGPoint, CardResizeHandle)] = [
            (CGPoint(x: 276, y: 405), .top),       // 5pt outside top
            (CGPoint(x: 276, y: 397), .top),       // 3pt inside top
            (CGPoint(x: 276, y: 195), .bottom),    // 5pt outside bottom
            (CGPoint(x: 276, y: 203), .bottom),    // 3pt inside bottom
            (CGPoint(x: 95, y: 300), .left),       // 5pt outside left
            (CGPoint(x: 103, y: 300), .left),      // 3pt inside left
            (CGPoint(x: 457, y: 300), .right),     // 5pt outside right
            (CGPoint(x: 449, y: 300), .right),     // 3pt inside right
        ]
        for (point, expectedHandle) in edgeSamples {
            #expect(coordinator.cardResizeHandle(at: point, in: body) == expectedHandle)
            #expect(hitBounds.contains(point))
        }

        // All 4 corners (outer corner, exact corner, and along corner span)
        let cornerSamples: [(CGPoint, CardResizeHandle)] = [
            (CGPoint(x: 96, y: 404), .topLeft),
            (CGPoint(x: 108, y: 402), .topLeft),
            (CGPoint(x: 456, y: 404), .topRight),
            (CGPoint(x: 444, y: 402), .topRight),
            (CGPoint(x: 96, y: 196), .bottomLeft),
            (CGPoint(x: 108, y: 198), .bottomLeft),
            (CGPoint(x: 456, y: 196), .bottomRight),
            (CGPoint(x: 444, y: 198), .bottomRight),
        ]
        for (point, expectedHandle) in cornerSamples {
            #expect(coordinator.cardResizeHandle(at: point, in: body) == expectedHandle)
            #expect(hitBounds.contains(point))
        }

        // Interior controls & text padding (14pt horizontal, 10pt top, 12pt bottom) must never hit a resize handle
        let interiorPoints: [CGPoint] = [
            CGPoint(x: 114, y: 390), // top-left source tag area
            CGPoint(x: 438, y: 212), // bottom-right Copy chip area
            CGPoint(x: 276, y: 300), // center translated text
            CGPoint(x: 105, y: 300), // just past 4pt inner strip
            CGPoint(x: 447, y: 300), // just past 4pt inner strip on right
        ]
        for point in interiorPoints {
            #expect(coordinator.cardResizeHandle(at: point, in: body) == nil)
            #expect(hitBounds.contains(point))
        }

        // Points well outside the card (beyond outer hit strip) return nil and fall outside own-window hit bounds
        let outsidePoints: [CGPoint] = [
            CGPoint(x: 80, y: 300),
            CGPoint(x: 472, y: 300),
            CGPoint(x: 276, y: 420),
            CGPoint(x: 276, y: 180),
        ]
        for point in outsidePoints {
            #expect(coordinator.cardResizeHandle(at: point, in: body) == nil)
            #expect(!hitBounds.contains(point))
        }
    }

    // MARK: - Slice 7: Edge Cases (Empty Screens, Compact Screen & Chained Resizes)

    @MainActor
    @Test("Resize geometry handles empty visibleFrames, compact displays, and chained multi-handle drags cleanly")
    func handlesEmptyScreensCompactDisplaysAndChainedResizes() {
        // Empty visibleFrames: enforces 260x120 minimum without screen clamping
        let headlessCoordinator = makeCoordinator(visibleFrames: [])
        let anchor = AnchorRect(x: 400, y: 300, width: 80, height: 20)
        let headlessInitial = headlessCoordinator.placement(for: CGSize(width: 352, height: 180), anchor: anchor)
        let headlessShrunk = headlessCoordinator.resizedCardPlacement(
            from: headlessInitial,
            handle: .bottomRight,
            delta: CGSize(width: -500, height: 500),
            anchor: anchor
        )
        #expect(headlessShrunk.frame.size == CGSize(width: 260, height: 120))
        #expect(headlessShrunk.frame.minX == headlessInitial.frame.minX)
        #expect(headlessShrunk.frame.maxY == headlessInitial.frame.maxY)

        // Compact display smaller than minSize + 2*padding: stays strictly inside display bounds
        let compactScreen = CGRect(x: 0, y: 0, width: 270, height: 130)
        let compactCoordinator = makeCoordinator(visibleFrames: [compactScreen])
        let compactAnchor = AnchorRect(x: 115, y: 60, width: 40, height: 10)
        let compactInitial = AnchorPlacement(
            frame: CGRect(x: 5, y: 5, width: 260, height: 120),
            side: .above,
            arrowOffsetX: 130
        )
        let compactExpanded = compactCoordinator.resizedCardPlacement(
            from: compactInitial,
            handle: .topRight,
            delta: CGSize(width: 300, height: 300),
            anchor: compactAnchor
        )
        #expect(compactExpanded.frame.minX >= compactScreen.minX)
        #expect(compactExpanded.frame.maxX <= compactScreen.maxX)
        #expect(compactExpanded.frame.minY >= compactScreen.minY)
        #expect(compactExpanded.frame.maxY <= compactScreen.maxY)
        #expect(compactExpanded.frame.width >= 260)
        #expect(compactExpanded.frame.height >= 120)

        // Chained resizes: widen right, then pull bottom down past 360pt, then narrow left
        let desktop = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let desktopCoordinator = makeCoordinator(visibleFrames: [desktop])
        let desktopAnchor = AnchorRect(x: 600, y: 400, width: 100, height: 20) // midX = 650
        let step0 = desktopCoordinator.placement(for: CGSize(width: 352, height: 200), anchor: desktopAnchor)
        let step1 = desktopCoordinator.resizedCardPlacement(
            from: step0,
            handle: .right,
            delta: CGSize(width: 148, height: 0),
            anchor: desktopAnchor
        )
        #expect(step1.frame == CGRect(x: 474, y: 433, width: 500, height: 200))

        let step2 = desktopCoordinator.resizedCardPlacement(
            from: step1,
            handle: .bottom,
            delta: CGSize(width: 0, height: -260),
            anchor: desktopAnchor
        )
        #expect(step2.frame == CGRect(x: 474, y: 173, width: 500, height: 460))

        let step3 = desktopCoordinator.resizedCardPlacement(
            from: step2,
            handle: .left,
            delta: CGSize(width: 100, height: 0),
            anchor: desktopAnchor
        )
        #expect(step3.frame == CGRect(x: 574, y: 173, width: 400, height: 460))
        #expect(step3.arrowOffsetX == 76) // 650 - 574
    }
}
