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

/// Resolves native macOS resize cursors for all 4 edges and 4 corners, with clean vector
/// diagonal fallbacks for macOS 14 where `NSCursor.frameResize` is unavailable.
@MainActor
private enum CardResizeCursor {
    private static let nwseFallback: NSCursor = makeDiagonalCursor(topLeftToBottomRight: true)
    private static let neswFallback: NSCursor = makeDiagonalCursor(topLeftToBottomRight: false)

    static func cursor(for handle: CardResizeHandle) -> NSCursor {
        if #available(macOS 15, *) {
            let position: NSCursor.FrameResizePosition = switch handle {
            case .top: .top
            case .bottom: .bottom
            case .left: .left
            case .right: .right
            case .topLeft: .topLeft
            case .topRight: .topRight
            case .bottomLeft: .bottomLeft
            case .bottomRight: .bottomRight
            }
            return .frameResize(position: position, directions: .all)
        }

        switch handle {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft, .bottomRight:
            return nwseFallback
        case .topRight, .bottomLeft:
            return neswFallback
        }
    }

    private static func makeDiagonalCursor(topLeftToBottomRight: Bool) -> NSCursor {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let context = NSGraphicsContext.current?.cgContext
            context?.saveGState()
            context?.translateBy(x: rect.midX, y: rect.midY)
            context?.rotate(by: topLeftToBottomRight ? -.pi / 4 : .pi / 4)

            let arrowPath = NSBezierPath()
            arrowPath.move(to: NSPoint(x: -7, y: 0))
            arrowPath.line(to: NSPoint(x: -3, y: 3.5))
            arrowPath.line(to: NSPoint(x: -3, y: 1.25))
            arrowPath.line(to: NSPoint(x: 3, y: 1.25))
            arrowPath.line(to: NSPoint(x: 3, y: 3.5))
            arrowPath.line(to: NSPoint(x: 7, y: 0))
            arrowPath.line(to: NSPoint(x: 3, y: -3.5))
            arrowPath.line(to: NSPoint(x: 3, y: -1.25))
            arrowPath.line(to: NSPoint(x: -3, y: -1.25))
            arrowPath.line(to: NSPoint(x: -3, y: -3.5))
            arrowPath.close()

            NSColor.white.setStroke()
            arrowPath.lineWidth = 2.2
            arrowPath.lineJoinStyle = .round
            arrowPath.stroke()

            NSColor.black.setFill()
            arrowPath.fill()

            context?.restoreGState()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 9))
    }
}

/// AppKit container view wrapping the SwiftUI Translation Card inside the shadow-padded borderless panel.
/// Intercepts hover cursors and drag-resizing exclusively along the border-straddling resize ring while
/// passing all interior pointer events unobstructed to SwiftUI text selection, scrolling, and buttons.
@MainActor
private final class CardPanelContainerView: NSView {
    let hostingView: NSHostingView<PaddedCardPanelView>
    private let hitBackingView: NSView
    private var trackingArea: NSTrackingArea?

    private(set) var cardBodyRect: CGRect = .zero
    private var hoveredHandle: CardResizeHandle?
    private var activeHandle: CardResizeHandle?

    var resolveHandle: ((CGPoint) -> CardResizeHandle?)?
    var onResizeBegan: ((CardResizeHandle, CGPoint) -> Void)?
    var onResizeChanged: ((CardResizeHandle, CGPoint) -> Void)?
    var onResizeEnded: (() -> Void)?

    init(hostingView: NSHostingView<PaddedCardPanelView>) {
        self.hostingView = hostingView
        self.hitBackingView = NSView(frame: .zero)
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // Minimal non-zero alpha strictly over the outer resize ring ensures macOS WindowServer
        // delivers hover/click events along every edge (including the top edge in Light Mode)
        // while keeping the surrounding shadow margin click-through and visually invisible.
        hitBackingView.wantsLayer = true
        hitBackingView.layer?.backgroundColor = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 0.01).cgColor
        hitBackingView.layer?.cornerRadius = 10
        hitBackingView.layer?.cornerCurve = .continuous
        addSubview(hitBackingView)

        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func updateCardBodyRect(_ rect: CGRect) {
        cardBodyRect = rect
        hitBackingView.frame = rect.insetBy(
            dx: -CardResizeGeometry.outerHitMargin,
            dy: -CardResizeGeometry.outerHitMargin
        )
    }

    func cancelInteraction() {
        let shouldResetCursor = activeHandle != nil || hoveredHandle != nil
        activeHandle = nil
        hoveredHandle = nil
        if shouldResetCursor {
            NSCursor.arrow.set()
        }
    }

    override func layout() {
        super.layout()
        hostingView.frame = bounds
        hitBackingView.frame = cardBodyRect.insetBy(
            dx: -CardResizeGeometry.outerHitMargin,
            dy: -CardResizeGeometry.outerHitMargin
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        guard bounds.contains(localPoint) else { return nil }
        if activeHandle != nil || resolveHandle?(localPoint) != nil {
            return self
        }
        return hostingView.hitTest(localPoint)
    }

    override func mouseEntered(with event: NSEvent) {
        updateHoverCursor(forWindowPoint: event.locationInWindow)
    }

    override func mouseMoved(with event: NSEvent) {
        updateHoverCursor(forWindowPoint: event.locationInWindow)
    }

    override func cursorUpdate(with event: NSEvent) {
        if let active = activeHandle {
            CardResizeCursor.cursor(for: active).set()
            return
        }
        if let handle = handle(forWindowPoint: event.locationInWindow) {
            hoveredHandle = handle
            CardResizeCursor.cursor(for: handle).set()
        } else {
            hoveredHandle = nil
            super.cursorUpdate(with: event)
        }
    }

    override func mouseExited(with event: NSEvent) {
        guard activeHandle == nil else { return }
        if hoveredHandle != nil {
            hoveredHandle = nil
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let handle = handle(forWindowPoint: event.locationInWindow) else {
            super.mouseDown(with: event)
            return
        }
        activeHandle = handle
        hoveredHandle = handle
        CardResizeCursor.cursor(for: handle).set()
        onResizeBegan?(handle, NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let handle = activeHandle else {
            super.mouseDragged(with: event)
            return
        }
        CardResizeCursor.cursor(for: handle).set()
        onResizeChanged?(handle, NSEvent.mouseLocation)
    }

    override func mouseUp(with event: NSEvent) {
        guard activeHandle != nil else {
            super.mouseUp(with: event)
            return
        }
        activeHandle = nil
        onResizeEnded?()
        updateHoverCursor(forWindowPoint: event.locationInWindow)
    }

    private func handle(forWindowPoint windowPoint: NSPoint) -> CardResizeHandle? {
        let localPoint = convert(windowPoint, from: nil)
        return resolveHandle?(localPoint)
    }

    private func updateHoverCursor(forWindowPoint windowPoint: NSPoint) {
        if let active = activeHandle {
            CardResizeCursor.cursor(for: active).set()
            return
        }
        if let handle = handle(forWindowPoint: windowPoint) {
            hoveredHandle = handle
            CardResizeCursor.cursor(for: handle).set()
        } else if hoveredHandle != nil {
            hoveredHandle = nil
            NSCursor.arrow.set()
        }
    }
}

/// Manages the floating `NSPanel` displaying either the Trigger Badge or the Translation Card
/// in response to `PoptransCoordinator.state`.
@MainActor
final class FloatingPanelController {
    private static let badgeShadowInset: CGFloat = 24
    private static let cardShadowInset: CGFloat = 44

    private struct ActiveResizeSession {
        let handle: CardResizeHandle
        let startMouseScreen: CGPoint
        let startPlacement: AnchorPlacement
        let anchor: AnchorRect
    }

    private let coordinator: PoptransCoordinator
    private let localEngine: any LocalTranslationEngine
    var onOpenSettings: (() -> Void)?
    private let panel: NonActivatingPanel
    private var visibleContentFrame: CGRect?

    private var cardContainerView: CardPanelContainerView?
    private var cardHostingView: NSHostingView<PaddedCardPanelView>?
    private var currentCardState: PresentationState?
    private var currentCardAnchor: AnchorRect?
    private var currentCardPlacement: AnchorPlacement?
    private var manualCardPlacement: AnchorPlacement?
    private var activeResizeSession: ActiveResizeSession?
    private var activeCardSourceText: String?
    private var activeCardAnchor: AnchorRect?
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
        guard panel.isVisible else {
            return false
        }
        if activeResizeSession != nil {
            return true
        }
        if let cardFrame = currentCardPlacement?.frame,
           coordinator.cardInteractiveHitFrame(for: cardFrame).contains(cocoaPoint)
        {
            return true
        }
        guard let contentFrame = visibleContentFrame else {
            return false
        }
        return contentFrame.insetBy(dx: -4, dy: -4).contains(cocoaPoint)
    }

    func hide() {
        visibleContentFrame = nil
        resetCardPresentationState()
        panel.acceptsMouseMovedEvents = false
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

        let arrowProtrusion = ThemeTokens.arrowHeight - ThemeTokens.arrowOverlap
        let windowFrame = Self.windowFrame(
            for: placement,
            shadowInset: Self.badgeShadowInset,
            arrowProtrusion: arrowProtrusion
        )

        visibleContentFrame = CGRect(
            x: placement.frame.minX,
            y: placement.side == .above ? placement.frame.minY - arrowProtrusion : placement.frame.minY,
            width: bodySize.width,
            height: bodySize.height + arrowProtrusion
        )

        panel.contentView = NSHostingView(rootView: badgeView)
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = false
        panel.setFrame(windowFrame, display: true)
        panel.orderFrontRegardless()
    }

    private func showCard(state: PresentationState, anchor: AnchorRect) {
        let nextSourceText = Self.sourceText(for: state)
        if nextSourceText != activeCardSourceText || anchor != activeCardAnchor {
            cardContainerView?.cancelInteraction()
            activeResizeSession = nil
            activeCardSourceText = nextSourceText
            activeCardAnchor = anchor
            isCardSourceExpanded = false
            manualCardPlacement = nil
        }
        currentCardState = state
        currentCardAnchor = anchor

        if let manualPlacement = manualCardPlacement {
            presentCard(state: state, placement: manualPlacement, manualHeight: manualPlacement.frame.height)
            return
        }

        let arrowProtrusion = ThemeTokens.arrowHeight - ThemeTokens.arrowOverlap
        let defaultWidth = CardResizeGeometry.defaultCardWidth
        let defaultMaxHeight = CardResizeGeometry.defaultCardMaxHeight
        let defaultExpandedSourceMaxHeight = coordinator.expandedSourceMaxHeight(forCardHeight: defaultMaxHeight)

        // Measure intrinsic height using the current expansion state
        let probeView = makeCardView(
            state: state,
            side: .above,
            arrowOffsetX: defaultWidth / 2,
            cardWidth: defaultWidth,
            manualHeight: nil,
            expandedSourceMaxHeight: defaultExpandedSourceMaxHeight,
            isSourceExpanded: isCardSourceExpanded
        )
        let probeHost = NSHostingView(rootView: probeView)
        probeHost.layoutSubtreeIfNeeded()
        let measuredTotalHeight = min(
            max(probeHost.fittingSize.height, 96),
            defaultMaxHeight + arrowProtrusion
        )
        let bodyHeight = ceil(max(84, measuredTotalHeight - arrowProtrusion))
        let bodySize = CGSize(width: defaultWidth, height: bodyHeight)

        let placement = coordinator.placement(for: bodySize, anchor: anchor)
        presentCard(state: state, placement: placement, manualHeight: nil)
    }

    private func presentCard(
        state: PresentationState,
        placement: AnchorPlacement,
        manualHeight: CGFloat?
    ) {
        let bodySize = placement.frame.size
        let effectiveHeight = manualHeight ?? CardResizeGeometry.defaultCardMaxHeight
        let expandedSourceMaxHeight = coordinator.expandedSourceMaxHeight(forCardHeight: effectiveHeight)
        let cardContent = PaddedCardPanelView(
            cardView: makeCardView(
                state: state,
                side: placement.side,
                arrowOffsetX: placement.arrowOffsetX,
                cardWidth: bodySize.width,
                manualHeight: manualHeight,
                expandedSourceMaxHeight: expandedSourceMaxHeight,
                isSourceExpanded: isCardSourceExpanded
            ),
            shadowInset: Self.cardShadowInset,
            localEngine: localEngine
        )

        let arrowProtrusion = ThemeTokens.arrowHeight - ThemeTokens.arrowOverlap
        let windowFrame = Self.windowFrame(
            for: placement,
            shadowInset: Self.cardShadowInset,
            arrowProtrusion: arrowProtrusion
        )
        let cardBodyRectInView = CGRect(
            x: placement.frame.minX - windowFrame.minX,
            y: placement.frame.minY - windowFrame.minY,
            width: bodySize.width,
            height: bodySize.height
        )

        currentCardPlacement = placement
        visibleContentFrame = CGRect(
            x: placement.frame.minX,
            y: placement.side == .above ? placement.frame.minY - arrowProtrusion : placement.frame.minY,
            width: bodySize.width,
            height: bodySize.height + arrowProtrusion
        )

        if let existingContainer = cardContainerView,
           let existingHost = cardHostingView,
           panel.contentView === existingContainer
        {
            existingHost.rootView = cardContent
            existingContainer.updateCardBodyRect(cardBodyRectInView)
        } else {
            let hostingView = NSHostingView(rootView: cardContent)
            let container = CardPanelContainerView(hostingView: hostingView)
            container.resolveHandle = { [weak self, weak container] localPoint in
                guard let self, let container else { return nil }
                return self.coordinator.cardResizeHandle(at: localPoint, in: container.cardBodyRect)
            }
            container.onResizeBegan = { [weak self] handle, screenPoint in
                self?.beginResize(handle: handle, startMouseScreen: screenPoint)
            }
            container.onResizeChanged = { [weak self] handle, screenPoint in
                self?.updateResize(handle: handle, currentMouseScreen: screenPoint)
            }
            container.onResizeEnded = { [weak self] in
                self?.endResize()
            }
            container.updateCardBodyRect(cardBodyRectInView)
            panel.contentView = container
            cardContainerView = container
            cardHostingView = hostingView
        }

        panel.becomesKeyOnlyIfNeeded = false
        panel.acceptsMouseMovedEvents = true
        panel.setFrame(windowFrame, display: true)
        panel.orderFrontRegardless()
    }

    private func toggleCardSourceExpansion() {
        guard let state = currentCardState, let anchor = currentCardAnchor else { return }
        isCardSourceExpanded.toggle()
        showCard(state: state, anchor: anchor)
    }

    // MARK: - Manual Resize Lifecycle

    private func beginResize(handle: CardResizeHandle, startMouseScreen: CGPoint) {
        guard let startPlacement = currentCardPlacement, let anchor = currentCardAnchor else { return }
        activeResizeSession = ActiveResizeSession(
            handle: handle,
            startMouseScreen: startMouseScreen,
            startPlacement: startPlacement,
            anchor: anchor
        )
    }

    private func updateResize(handle: CardResizeHandle, currentMouseScreen: CGPoint) {
        guard let session = activeResizeSession,
              session.handle == handle,
              let state = currentCardState
        else {
            return
        }
        let delta = CGSize(
            width: round(currentMouseScreen.x - session.startMouseScreen.x),
            height: round(currentMouseScreen.y - session.startMouseScreen.y)
        )
        let nextPlacement = coordinator.resizedCardPlacement(
            from: session.startPlacement,
            handle: handle,
            delta: delta,
            anchor: session.anchor
        )
        guard nextPlacement != currentCardPlacement else { return }
        manualCardPlacement = nextPlacement
        presentCard(state: state, placement: nextPlacement, manualHeight: nextPlacement.frame.height)
    }

    private func endResize() {
        activeResizeSession = nil
    }

    private func resetCardPresentationState() {
        cardContainerView?.cancelInteraction()
        cardContainerView = nil
        cardHostingView = nil
        currentCardState = nil
        currentCardAnchor = nil
        currentCardPlacement = nil
        manualCardPlacement = nil
        activeResizeSession = nil
        activeCardSourceText = nil
        activeCardAnchor = nil
        isCardSourceExpanded = false
    }

    private func makeCardView(
        state: PresentationState,
        side: PlacementSide,
        arrowOffsetX: CGFloat,
        cardWidth: CGFloat,
        manualHeight: CGFloat?,
        expandedSourceMaxHeight: CGFloat,
        isSourceExpanded: Bool
    ) -> TranslationCardView {
        TranslationCardView(
            state: state,
            side: side,
            arrowOffsetX: arrowOffsetX,
            cardWidth: cardWidth,
            manualHeight: manualHeight,
            expandedSourceMaxHeight: expandedSourceMaxHeight,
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

    private static func windowFrame(
        for placement: AnchorPlacement,
        shadowInset: CGFloat,
        arrowProtrusion: CGFloat
    ) -> CGRect {
        let bodySize = placement.frame.size
        let windowOriginX = placement.frame.minX - shadowInset
        let windowOriginY: CGFloat
        switch placement.side {
        case .above:
            windowOriginY = placement.frame.minY - arrowProtrusion - shadowInset
        case .below:
            windowOriginY = placement.frame.minY - shadowInset
        }

        return CGRect(
            x: round(windowOriginX),
            y: round(windowOriginY),
            width: ceil(bodySize.width + shadowInset * 2),
            height: ceil(bodySize.height + arrowProtrusion + shadowInset * 2)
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
