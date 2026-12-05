import AppKit
import PoptransCore
import SwiftUI

/// Borderless, non-activating floating panel that never steals focus from the active editor
/// while still supporting clicks and partial text selection inside the Translation Card.
private final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// `AnchorCalculator` already clamps the visible panel body inside the active display's
    /// `visibleFrame`; allow transparent shadow padding to extend freely without AppKit shifting the frame.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Manages the floating `NSPanel` displaying either the Trigger Badge or the Translation Card
/// in response to `PoptransCoordinator.state`.
@MainActor
final class FloatingPanelController {
    private static let badgeShadowInset: CGFloat = 24
    private static let cardShadowInset: CGFloat = 44

    private let coordinator: PoptransCoordinator
    private let panel: NonActivatingPanel
    private var visibleContentFrame: CGRect?

    init(coordinator: PoptransCoordinator) {
        self.coordinator = coordinator
        self.panel = NonActivatingPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.ignoresMouseEvents = false
    }

    func update(for state: PresentationState) {
        switch state {
        case .idle:
            hide()
        case let .badgeVisible(_, anchor):
            showBadge(anchor: anchor)
        case let .loading(_, _, anchor):
            showCard(state: state, anchor: anchor)
        case let .translated(_, anchor):
            showCard(state: state, anchor: anchor)
        case let .error(_, _, _, anchor):
            showCard(state: state, anchor: anchor)
        }
    }

    func containsScreenPoint(_ cocoaPoint: CGPoint) -> Bool {
        guard panel.isVisible, let contentFrame = visibleContentFrame else {
            return false
        }
        return contentFrame.insetBy(dx: -4, dy: -4).contains(cocoaPoint)
    }

    func hide() {
        visibleContentFrame = nil
        panel.orderOut(nil)
    }

    // MARK: - Presentation

    private func showBadge(anchor: AnchorRect) {
        let bodySize = CGSize(width: ThemeTokens.badgeDiameter, height: ThemeTokens.badgeDiameter)
        let placement = coordinator.placement(for: bodySize, anchor: anchor)

        let badgeView = TriggerBadgeView(side: placement.side) { [weak coordinator] in
            Task { @MainActor in
                await coordinator?.triggerBadgeClicked()
            }
        }
        .padding(Self.badgeShadowInset)

        let hostingView = NSHostingView(rootView: badgeView)
        let arrowProtrusion = ThemeTokens.arrowHeight - ThemeTokens.arrowOverlap
        let totalWidth = bodySize.width + Self.badgeShadowInset * 2
        let totalHeight = bodySize.height + arrowProtrusion + Self.badgeShadowInset * 2

        let windowOriginX = placement.frame.minX - Self.badgeShadowInset
        let windowOriginY: CGFloat
        switch placement.side {
        case .above:
            windowOriginY = placement.frame.minY - arrowProtrusion - Self.badgeShadowInset
        case .below:
            windowOriginY = placement.frame.minY - Self.badgeShadowInset
        }

        let windowFrame = CGRect(
            x: round(windowOriginX),
            y: round(windowOriginY),
            width: ceil(totalWidth),
            height: ceil(totalHeight)
        )

        visibleContentFrame = CGRect(
            x: placement.frame.minX,
            y: placement.side == .above ? placement.frame.minY - arrowProtrusion : placement.frame.minY,
            width: bodySize.width,
            height: bodySize.height + arrowProtrusion
        )

        panel.contentView = hostingView
        panel.setFrame(windowFrame, display: true)
        panel.orderFrontRegardless()
    }

    private func showCard(state: PresentationState, anchor: AnchorRect) {
        let arrowProtrusion = ThemeTokens.arrowHeight - ThemeTokens.arrowOverlap

        // Measure intrinsic height first with default placement
        let probeView = makeCardView(
            state: state,
            side: .above,
            arrowOffsetX: ThemeTokens.cardWidth / 2
        )
        let probeHost = NSHostingView(rootView: probeView)
        probeHost.layoutSubtreeIfNeeded()
        let measuredTotalHeight = min(
            max(probeHost.fittingSize.height, 96),
            ThemeTokens.cardMaxHeight + arrowProtrusion
        )
        let bodyHeight = max(84, measuredTotalHeight - arrowProtrusion)
        let bodySize = CGSize(width: ThemeTokens.cardWidth, height: bodyHeight)

        let placement = coordinator.placement(for: bodySize, anchor: anchor)
        let cardView = makeCardView(
            state: state,
            side: placement.side,
            arrowOffsetX: placement.arrowOffsetX
        )
        .padding(Self.cardShadowInset)

        let hostingView = NSHostingView(rootView: cardView)
        let windowOriginX = placement.frame.minX - Self.cardShadowInset
        let windowOriginY: CGFloat
        switch placement.side {
        case .above:
            windowOriginY = placement.frame.minY - arrowProtrusion - Self.cardShadowInset
        case .below:
            windowOriginY = placement.frame.minY - Self.cardShadowInset
        }

        let windowFrame = CGRect(
            x: round(windowOriginX),
            y: round(windowOriginY),
            width: ceil(bodySize.width + Self.cardShadowInset * 2),
            height: ceil(bodySize.height + arrowProtrusion + Self.cardShadowInset * 2)
        )

        visibleContentFrame = CGRect(
            x: placement.frame.minX,
            y: placement.side == .above ? placement.frame.minY - arrowProtrusion : placement.frame.minY,
            width: bodySize.width,
            height: bodySize.height + arrowProtrusion
        )

        panel.contentView = hostingView
        panel.setFrame(windowFrame, display: true)
        panel.orderFrontRegardless()
    }

    private func makeCardView(
        state: PresentationState,
        side: PlacementSide,
        arrowOffsetX: CGFloat
    ) -> TranslationCardView {
        TranslationCardView(
            state: state,
            side: side,
            arrowOffsetX: arrowOffsetX,
            onRetry: { [weak coordinator] in
                Task { @MainActor in
                    await coordinator?.retryTranslation()
                }
            },
            onCopy: { [weak coordinator] in
                _ = coordinator?.copyTranslatedText()
            }
        )
    }
}
