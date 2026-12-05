import CoreGraphics
import Foundation

/// Computes Cocoa global screen placement and pointer offset for the Trigger Badge and Translation Card.
/// - `#2` baseline: places panel centered above the anchor with `13pt` clearance and clamped pointer offset.
/// - `#4` extends `placement(...)` with top-edge flip below and multi-monitor `visibleFrame` clamping.
public struct AnchorCalculator: Sendable {
    public static let arrowWidth: CGFloat = 12
    public static let arrowHeight: CGFloat = 7
    public static let anchorGap: CGFloat = 13
    public static let screenPadding: CGFloat = 14
    public static let arrowEdgeInset: CGFloat = 12

    public init() {}

    public func placement(
        for panelSize: CGSize,
        anchor: AnchorRect,
        screenFrames: [CGRect],
        preferredSide: PlacementSide = .above
    ) -> AnchorPlacement {
        let originX = anchor.midX - panelSize.width / 2
        let originY: CGFloat
        switch preferredSide {
        case .above:
            originY = anchor.rect.maxY + Self.anchorGap
        case .below:
            originY = anchor.rect.minY - Self.anchorGap - panelSize.height
        }
        let frame = CGRect(origin: CGPoint(x: originX, y: originY), size: panelSize)
        let maxOffset = max(Self.arrowEdgeInset, panelSize.width - Self.arrowEdgeInset)
        let rawOffset = anchor.midX - frame.minX
        let clampedOffset = min(max(rawOffset, Self.arrowEdgeInset), maxOffset)
        return AnchorPlacement(frame: frame, side: preferredSide, arrowOffsetX: clampedOffset)
    }
}
