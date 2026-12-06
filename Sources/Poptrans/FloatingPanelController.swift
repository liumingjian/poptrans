import AppKit
import PoptransCore
import SwiftUI

/// Borderless, non-activating floating panel that never steals activation from the foreground app
/// while still becoming key on click so partial text selection + `⌘C` inside the Translation Card
/// routes through the responder chain and Edit menu cleanly.
private final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// `AnchorCalculator` already clamps the visible panel body inside the active display's
    /// `visibleFrame`; allow transparent shadow padding to extend freely without AppKit shifting the frame.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !becomesKeyOnlyIfNeeded, !isKeyWindow {
            makeKey()
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) {
            return true
        }
        if NSApp.mainMenu?.performKeyEquivalent(with: event) == true {
            return true
        }
        return false
    }
}

private struct PaddedCardPanelView: View {
    let cardView: TranslationCardView
    let shadowInset: CGFloat
    let localEngine: any LocalTranslationEngine

    var body: some View {
        cardView.padding(shadowInset)
            .background {
                if #available(macOS 15, *), let engine = localEngine as? AppleTranslationEngine {
                    AppleTranslationTaskHost(engine: engine)
                }
            }
    }
}

/// Manages the floating `NSPanel` displaying either the Trigger Badge or the Translation Card
/// in response to `PoptransCoordinator.state`.
@MainActor
final class FloatingPanelController {
    private static let badgeShadowInset: CGFloat = 24
    private static let cardShadowInset: CGFloat = 44

    private let coordinator: PoptransCoordinator
    private let localEngine: any LocalTranslationEngine
    var onOpenSettings: (() -> Void)?
    private let panel: NonActivatingPanel
    private var visibleContentFrame: CGRect?

    private var cardHostingView: NSHostingView<PaddedCardPanelView>?
    private var currentCardState: PresentationState?
    private var currentCardAnchor: AnchorRect?
    private var activeCardSourceText: String?
    private var isCardSourceExpanded = false

    init(coordinator: PoptransCoordinator, localEngine: any LocalTranslationEngine) {
        self.coordinator = coordinator
        self.localEngine = localEngine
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
        resetCardPresentationState()
        panel.orderOut(nil)
    }

    // MARK: - Presentation

    private func showBadge(anchor: AnchorRect) {
        resetCardPresentationState()

        let bodySize = CGSize(width: ThemeTokens.badgeDiameter, height: ThemeTokens.badgeDiameter)
        let placement = coordinator.placement(for: bodySize, anchor: anchor)

        let badgeView = TriggerBadgeView(side: placement.side) { [weak coordinator] in
            Task { @MainActor in
                await coordinator?.triggerBadgeClicked()
            }
        }
        .padding(Self.badgeShadowInset)

        _ = present(
            content: badgeView,
            bodySize: bodySize,
            placement: placement,
            shadowInset: Self.badgeShadowInset,
            becomesKeyOnlyIfNeeded: true
        )
    }

    private func showCard(state: PresentationState, anchor: AnchorRect) {
        let nextSourceText = Self.sourceText(for: state)
        if nextSourceText != activeCardSourceText {
            activeCardSourceText = nextSourceText
            isCardSourceExpanded = false
        }
        currentCardState = state
        currentCardAnchor = anchor

        let arrowProtrusion = ThemeTokens.arrowHeight - ThemeTokens.arrowOverlap

        // Measure intrinsic height using the current expansion state
        let probeView = makeCardView(
            state: state,
            side: .above,
            arrowOffsetX: ThemeTokens.cardWidth / 2,
            isSourceExpanded: isCardSourceExpanded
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
        let cardContent = PaddedCardPanelView(
            cardView: makeCardView(
                state: state,
                side: placement.side,
                arrowOffsetX: placement.arrowOffsetX,
                isSourceExpanded: isCardSourceExpanded
            ),
            shadowInset: Self.cardShadowInset,
            localEngine: localEngine
        )

        cardHostingView = present(
            content: cardContent,
            bodySize: bodySize,
            placement: placement,
            shadowInset: Self.cardShadowInset,
            becomesKeyOnlyIfNeeded: false,
            reuseHostingView: cardHostingView
        )
    }

    private func toggleCardSourceExpansion() {
        guard let state = currentCardState, let anchor = currentCardAnchor else { return }
        isCardSourceExpanded.toggle()
        showCard(state: state, anchor: anchor)
    }

    @discardableResult
    private func present<Content: View>(
        content: Content,
        bodySize: CGSize,
        placement: AnchorPlacement,
        shadowInset: CGFloat,
        becomesKeyOnlyIfNeeded: Bool,
        reuseHostingView: NSHostingView<Content>? = nil
    ) -> NSHostingView<Content> {
        let arrowProtrusion = ThemeTokens.arrowHeight - ThemeTokens.arrowOverlap
        let windowOriginX = placement.frame.minX - shadowInset
        let windowOriginY: CGFloat
        switch placement.side {
        case .above:
            windowOriginY = placement.frame.minY - arrowProtrusion - shadowInset
        case .below:
            windowOriginY = placement.frame.minY - shadowInset
        }

        let windowFrame = CGRect(
            x: round(windowOriginX),
            y: round(windowOriginY),
            width: ceil(bodySize.width + shadowInset * 2),
            height: ceil(bodySize.height + arrowProtrusion + shadowInset * 2)
        )

        visibleContentFrame = CGRect(
            x: placement.frame.minX,
            y: placement.side == .above ? placement.frame.minY - arrowProtrusion : placement.frame.minY,
            width: bodySize.width,
            height: bodySize.height + arrowProtrusion
        )

        let hostingView: NSHostingView<Content>
        if let existing = reuseHostingView, panel.contentView === existing {
            existing.rootView = content
            hostingView = existing
        } else {
            let created = NSHostingView(rootView: content)
            panel.contentView = created
            hostingView = created
        }

        panel.becomesKeyOnlyIfNeeded = becomesKeyOnlyIfNeeded
        panel.setFrame(windowFrame, display: true)
        panel.orderFrontRegardless()
        return hostingView
    }

    private func resetCardPresentationState() {
        cardHostingView = nil
        currentCardState = nil
        currentCardAnchor = nil
        activeCardSourceText = nil
        isCardSourceExpanded = false
    }

    private func makeCardView(
        state: PresentationState,
        side: PlacementSide,
        arrowOffsetX: CGFloat,
        isSourceExpanded: Bool
    ) -> TranslationCardView {
        TranslationCardView(
            state: state,
            side: side,
            arrowOffsetX: arrowOffsetX,
            isSourceExpanded: isSourceExpanded,
            onToggleSourceExpanded: { [weak self] in
                self?.toggleCardSourceExpansion()
            },
            onRetry: { [weak coordinator] in
                Task { @MainActor in
                    await coordinator?.retryTranslation()
                }
            },
            onOpenSettings: { [weak self] in
                self?.onOpenSettings?()
            },
            onCopy: { [weak coordinator] in
                _ = coordinator?.copyTranslatedText()
            }
        )
    }

    private static func sourceText(for state: PresentationState) -> String? {
        switch state {
        case let .loading(snapshot, _, _): snapshot.text
        case let .translated(result, _): result.sourceText
        case let .error(snapshot, _, _, _): snapshot.text
        case .badgeVisible, .idle: nil
        }
    }
}
