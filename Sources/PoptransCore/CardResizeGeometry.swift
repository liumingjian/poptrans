import CoreGraphics
import Foundation

/// Active edge or corner handle on the Translation Card border for manual resizing.
public enum CardResizeHandle: String, CaseIterable, Sendable, Equatable, Hashable {
    case top
    case bottom
    case left
    case right
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    var movesLeft: Bool {
        self == .left || self == .topLeft || self == .bottomLeft
    }

    var movesRight: Bool {
        self == .right || self == .topRight || self == .bottomRight
    }

    var movesTop: Bool {
        self == .top || self == .topLeft || self == .topRight
    }

    var movesBottom: Bool {
        self == .bottom || self == .bottomLeft || self == .bottomRight
    }
}

/// Pure geometry calculator for Translation Card manual edge/corner resizing.
public struct CardResizeGeometry: Sendable {
    public static let defaultCardWidth: CGFloat = 352
    public static let defaultCardMaxHeight: CGFloat = 360
    public static let minimumCardSize = CGSize(width: 260, height: 120)
    public static let defaultExpandedSourceMaxHeight: CGFloat = 148
    public static let expandedSourceHeightRatio: CGFloat = 0.40
    public static let outerHitMargin: CGFloat = 6
    public static let innerHitMargin: CGFloat = 4
    public static let cornerHitSpan: CGFloat = 12
    public static let hitTolerance: CGFloat = 1

    private let anchorCalculator: AnchorCalculator

    public init(anchorCalculator: AnchorCalculator = AnchorCalculator()) {
        self.anchorCalculator = anchorCalculator
    }

    public func resizedPlacement(
        from startingPlacement: AnchorPlacement,
        handle: CardResizeHandle,
        delta: CGSize,
        anchor: AnchorRect,
        screenFrames: [CGRect]
    ) -> AnchorPlacement {
        var minX = startingPlacement.frame.minX
        var maxX = startingPlacement.frame.maxX
        var minY = startingPlacement.frame.minY
        var maxY = startingPlacement.frame.maxY

        let safeBounds = anchorCalculator.activeScreen(for: anchor, in: screenFrames).map { screen -> CGRect in
            let horizontalPadding = max(
                0,
                min(AnchorCalculator.screenPadding, (screen.width - Self.minimumCardSize.width) / 2)
            )
            let verticalPadding = max(
                0,
                min(AnchorCalculator.screenPadding, (screen.height - Self.minimumCardSize.height) / 2)
            )
            return screen.insetBy(dx: horizontalPadding, dy: verticalPadding)
        }

        let minWidth = safeBounds.map { min(Self.minimumCardSize.width, $0.width) } ?? Self.minimumCardSize.width
        let minHeight = safeBounds.map { min(Self.minimumCardSize.height, $0.height) } ?? Self.minimumCardSize.height

        if handle.movesLeft {
            let rawMinX = min(minX + delta.width, maxX - minWidth)
            if let safeBounds {
                minX = max(rawMinX, safeBounds.minX)
                if maxX - minX < minWidth {
                    maxX = min(safeBounds.maxX, minX + minWidth)
                }
            } else {
                minX = rawMinX
            }
        } else if handle.movesRight {
            let rawMaxX = max(maxX + delta.width, minX + minWidth)
            if let safeBounds {
                maxX = min(rawMaxX, safeBounds.maxX)
                if maxX - minX < minWidth {
                    minX = max(safeBounds.minX, maxX - minWidth)
                }
            } else {
                maxX = rawMaxX
            }
        }

        if handle.movesBottom {
            let rawMinY = min(minY + delta.height, maxY - minHeight)
            if let safeBounds {
                minY = max(rawMinY, safeBounds.minY)
                if maxY - minY < minHeight {
                    maxY = min(safeBounds.maxY, minY + minHeight)
                }
            } else {
                minY = rawMinY
            }
        } else if handle.movesTop {
            let rawMaxY = max(maxY + delta.height, minY + minHeight)
            if let safeBounds {
                maxY = min(rawMaxY, safeBounds.maxY)
                if maxY - minY < minHeight {
                    minY = max(safeBounds.minY, maxY - minHeight)
                }
            } else {
                maxY = rawMaxY
            }
        }

        let frame = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let arrowOffsetX = anchorCalculator.clampedArrowOffsetX(for: frame, anchor: anchor)
        return AnchorPlacement(frame: frame, side: startingPlacement.side, arrowOffsetX: arrowOffsetX)
    }

    public func expandedSourceMaxHeight(forCardHeight cardHeight: CGFloat) -> CGFloat {
        max(Self.defaultExpandedSourceMaxHeight, cardHeight * Self.expandedSourceHeightRatio)
    }

    public func resizeHandle(
        at point: CGPoint,
        in cardBodyFrame: CGRect
    ) -> CardResizeHandle? {
        guard cardBodyFrame.width > 0, cardBodyFrame.height > 0 else { return nil }

        let outerRect = cardBodyFrame.insetBy(dx: -Self.outerHitMargin, dy: -Self.outerHitMargin)
        let insideOuter =
            point.x >= outerRect.minX && point.x <= outerRect.maxX &&
            point.y >= outerRect.minY && point.y <= outerRect.maxY
        guard insideOuter else { return nil }

        let innerRect = cardBodyFrame.insetBy(dx: Self.innerHitMargin, dy: Self.innerHitMargin)
        let strictlyInsideInner =
            innerRect.width > 0 && innerRect.height > 0 &&
            point.x > innerRect.minX && point.x < innerRect.maxX &&
            point.y > innerRect.minY && point.y < innerRect.maxY
        if strictlyInsideInner {
            return nil
        }

        let cornerSpanX = min(Self.cornerHitSpan, cardBodyFrame.width / 3)
        let cornerSpanY = min(Self.cornerHitSpan, cardBodyFrame.height / 3)

        let nearLeft = point.x <= cardBodyFrame.minX + cornerSpanX
        let nearRight = point.x >= cardBodyFrame.maxX - cornerSpanX
        let nearBottom = point.y <= cardBodyFrame.minY + cornerSpanY
        let nearTop = point.y >= cardBodyFrame.maxY - cornerSpanY

        switch (nearTop, nearBottom, nearLeft, nearRight) {
        case (true, false, true, false): return .topLeft
        case (true, false, false, true): return .topRight
        case (false, true, true, false): return .bottomLeft
        case (false, true, false, true): return .bottomRight
        case (true, false, false, false): return .top
        case (false, true, false, false): return .bottom
        case (false, false, true, false): return .left
        case (false, false, false, true): return .right
        default: return nil
        }
    }

    public func interactiveHitFrame(for cardBodyFrame: CGRect) -> CGRect {
        let margin = Self.outerHitMargin + Self.hitTolerance
        return cardBodyFrame.insetBy(dx: -margin, dy: -margin)
    }
}
