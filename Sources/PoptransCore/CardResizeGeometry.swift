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

    private enum AxisResizeEdge {
        case lower
        case upper
    }

    public func resizedPlacement(
        from startingPlacement: AnchorPlacement,
        handle: CardResizeHandle,
        delta: CGSize,
        anchor: AnchorRect,
        screenFrames: [CGRect]
    ) -> AnchorPlacement {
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

        let horizontalEdge: AxisResizeEdge? = handle.movesLeft ? .lower : (handle.movesRight ? .upper : nil)
        let verticalEdge: AxisResizeEdge? = handle.movesBottom ? .lower : (handle.movesTop ? .upper : nil)

        let (minX, maxX) = Self.resizeAxis(
            lower: startingPlacement.frame.minX,
            upper: startingPlacement.frame.maxX,
            edge: horizontalEdge,
            delta: delta.width,
            minSpan: minWidth,
            safeBounds: safeBounds.map { ($0.minX, $0.maxX) }
        )
        let (minY, maxY) = Self.resizeAxis(
            lower: startingPlacement.frame.minY,
            upper: startingPlacement.frame.maxY,
            edge: verticalEdge,
            delta: delta.height,
            minSpan: minHeight,
            safeBounds: safeBounds.map { ($0.minY, $0.maxY) }
        )

        let frame = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let arrowOffsetX = anchorCalculator.clampedArrowOffsetX(for: frame, anchor: anchor)
        return AnchorPlacement(frame: frame, side: startingPlacement.side, arrowOffsetX: arrowOffsetX)
    }

    private static func resizeAxis(
        lower: CGFloat,
        upper: CGFloat,
        edge: AxisResizeEdge?,
        delta: CGFloat,
        minSpan: CGFloat,
        safeBounds: (min: CGFloat, max: CGFloat)?
    ) -> (lower: CGFloat, upper: CGFloat) {
        guard let edge else { return (lower, upper) }
        var nextLower = lower
        var nextUpper = upper

        switch edge {
        case .lower:
            let rawLower = min(lower + delta, upper - minSpan)
            if let safeBounds {
                nextLower = max(rawLower, safeBounds.min)
                if nextUpper - nextLower < minSpan {
                    nextUpper = min(safeBounds.max, nextLower + minSpan)
                }
            } else {
                nextLower = rawLower
            }
        case .upper:
            let rawUpper = max(upper + delta, lower + minSpan)
            if let safeBounds {
                nextUpper = min(rawUpper, safeBounds.max)
                if nextUpper - nextLower < minSpan {
                    nextLower = max(safeBounds.min, nextUpper - minSpan)
                }
            } else {
                nextUpper = rawUpper
            }
        }

        return (nextLower, nextUpper)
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
