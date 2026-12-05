import CoreGraphics
import Foundation

/// Computes Cocoa global screen placement and pointer offset for the Trigger Badge and Translation Card.
/// Prefers placing panels above the Selection, flips below when top clearance is insufficient,
/// clamps strictly within the active display's `visibleFrame`, and keeps the pointer arrow aligned.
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
        let idealOriginX = anchor.midX - panelSize.width / 2
        let aboveOriginY = anchor.rect.maxY + Self.anchorGap
        let belowOriginY = anchor.rect.minY - Self.anchorGap - panelSize.height

        let resolvedSide: PlacementSide
        let resolvedOriginX: CGFloat
        let resolvedOriginY: CGFloat

        if let screen = selectScreen(for: anchor, in: screenFrames) {
            let horizontalPadding = max(0, min(Self.screenPadding, (screen.width - panelSize.width) / 2))
            let minAllowedX = screen.minX + horizontalPadding
            let maxAllowedX = max(minAllowedX, screen.maxX - horizontalPadding - panelSize.width)
            resolvedOriginX = min(max(idealOriginX, minAllowedX), maxAllowedX)

            let verticalPadding = max(0, min(Self.screenPadding, (screen.height - panelSize.height) / 2))
            let minAllowedY = screen.minY + verticalPadding
            let maxAllowedY = max(minAllowedY, screen.maxY - verticalPadding - panelSize.height)

            let fitsAbove = aboveOriginY + panelSize.height <= screen.maxY - verticalPadding
            let fitsBelow = belowOriginY >= minAllowedY
            let spaceAbove = (screen.maxY - verticalPadding) - aboveOriginY
            let spaceBelow = (anchor.rect.minY - Self.anchorGap) - minAllowedY

            switch preferredSide {
            case .above:
                if fitsAbove {
                    resolvedSide = .above
                } else if fitsBelow {
                    resolvedSide = .below
                } else {
                    resolvedSide = spaceBelow > spaceAbove ? .below : .above
                }
            case .below:
                if fitsBelow {
                    resolvedSide = .below
                } else if fitsAbove {
                    resolvedSide = .above
                } else {
                    resolvedSide = spaceAbove > spaceBelow ? .above : .below
                }
            }

            let idealY = resolvedSide == .above ? aboveOriginY : belowOriginY
            resolvedOriginY = min(max(idealY, minAllowedY), maxAllowedY)
        } else {
            resolvedSide = preferredSide
            resolvedOriginX = idealOriginX
            resolvedOriginY = preferredSide == .above ? aboveOriginY : belowOriginY
        }

        let frame = CGRect(origin: CGPoint(x: resolvedOriginX, y: resolvedOriginY), size: panelSize)
        let minInset = min(Self.arrowEdgeInset, panelSize.width / 2)
        let maxOffset = max(minInset, panelSize.width - minInset)
        let rawOffset = anchor.midX - frame.minX
        let clampedOffset = min(max(rawOffset, minInset), maxOffset)
        return AnchorPlacement(frame: frame, side: resolvedSide, arrowOffsetX: clampedOffset)
    }

    private func selectScreen(for anchor: AnchorRect, in screenFrames: [CGRect]) -> CGRect? {
        guard !screenFrames.isEmpty else { return nil }
        guard screenFrames.count > 1 else { return screenFrames[0] }

        if anchor.rect.width > 0 && anchor.rect.height > 0 {
            var bestScreen: CGRect?
            var bestArea: CGFloat = 0
            for screen in screenFrames {
                let overlap = screen.intersection(anchor.rect)
                if !overlap.isNull && !overlap.isEmpty {
                    let area = overlap.width * overlap.height
                    if area > bestArea {
                        bestArea = area
                        bestScreen = screen
                    }
                }
            }
            if let bestScreen {
                return bestScreen
            }
        }

        let anchorCenter = CGPoint(x: anchor.rect.midX, y: anchor.rect.midY)
        return screenFrames.min { lhs, rhs in
            squaredDistance(from: anchorCenter, to: lhs) < squaredDistance(from: anchorCenter, to: rhs)
        }
    }

    private func squaredDistance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let clampedX = min(max(point.x, rect.minX), rect.maxX)
        let clampedY = min(max(point.y, rect.minY), rect.maxY)
        let dx = point.x - clampedX
        let dy = point.y - clampedY
        return dx * dx + dy * dy
    }
}
