import CoreGraphics
import Foundation
import os
import PoptransCore
import Testing

/// Suite-isolated Seam 2 `URLProtocol` so `AnchorAndDismissalTests` never races
/// with `TracerBulletTests` when Swift Testing runs suites concurrently.
private final class AnchorSuiteURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    private static let handlerLock = OSAllocatedUnfairLock<Handler?>(initialState: nil)

    static func setHandler(_ handler: @escaping Handler) {
        handlerLock.withLock { $0 = handler }
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AnchorSuiteURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let handler = Self.handlerLock.withLock { $0 }
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite("Smart Anchoring, Multi-Monitor Flipping & Auto-Dismissal", .serialized)
struct AnchorAndDismissalTests {
    // MARK: - Slice 1: Above-First Placement & Top-Edge Flipping

    @MainActor
    @Test("AX selection bounds anchor Trigger Badge and Translation Card centered above when top clearance is sufficient")
    func axSelectionAnchorsCenteredAboveWithSufficientClearance() async {
        let env = FakeDesktopEnvironment()
        // 1440x900 display with 25pt menu bar at top and 45pt Dock at bottom
        env.visibleFrames = [CGRect(x: 0, y: 45, width: 1440, height: 830)]
        let selectionBounds = CGRect(x: 500, y: 400, width: 120, height: 22)
        env.accessibilitySelection = AccessibilitySelection(
            text: "Smart anchoring",
            bounds: selectionBounds
        )

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 620, y: 410))
        )

        guard case let .badgeVisible(_, anchor) = coordinator.state else {
            Issue.record("Expected .badgeVisible, got \(coordinator.state)")
            return
        }
        #expect(anchor == AnchorRect(rect: selectionBounds))

        let badgePlacement = coordinator.placement(for: CGSize(width: 32, height: 32), anchor: anchor)
        #expect(badgePlacement.side == .above)
        #expect(badgePlacement.frame == CGRect(x: 544, y: 435, width: 32, height: 32))
        #expect(badgePlacement.arrowOffsetX == 16)

        let cardPlacement = coordinator.placement(for: CGSize(width: 352, height: 180), anchor: anchor)
        #expect(cardPlacement.side == .above)
        #expect(cardPlacement.frame == CGRect(x: 384, y: 435, width: 352, height: 180))
        #expect(cardPlacement.arrowOffsetX == 176)
        // Both badge and card aim at the exact same global horizontal center of the Selection
        #expect(badgePlacement.frame.minX + badgePlacement.arrowOffsetX == selectionBounds.midX)
        #expect(cardPlacement.frame.minX + cardPlacement.arrowOffsetX == selectionBounds.midX)
    }

    @MainActor
    @Test("Near the top edge of a display (respecting menu bar visibleFrame), placement flips below the selection")
    func nearTopEdgeFlipsBelowSelection() async {
        let env = FakeDesktopEnvironment()
        // Menu bar occupies y: 875..900 -> visibleFrame maxY is 875, safe top is 861 (875 - 14)
        let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 875)
        env.visibleFrames = [visibleFrame]
        let topSelection = CGRect(x: 600, y: 825, width: 100, height: 20)
        env.accessibilitySelection = AccessibilitySelection(
            text: "Top line text",
            bounds: topSelection
        )

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 650, y: 835))
        )

        guard case let .badgeVisible(_, anchor) = coordinator.state else {
            Issue.record("Expected .badgeVisible, got \(coordinator.state)")
            return
        }

        // Above would put badge maxY at 845 + 13 + 32 = 890 > 861 -> must flip below
        let badgePlacement = coordinator.placement(for: CGSize(width: 32, height: 32), anchor: anchor)
        #expect(badgePlacement.side == .below)
        // Below: minY = 825 - 13 - 32 = 780
        #expect(badgePlacement.frame == CGRect(x: 634, y: 780, width: 32, height: 32))
        #expect(badgePlacement.frame.maxY <= visibleFrame.maxY - AnchorCalculator.screenPadding)

        // Card also flips below from the exact same anchor
        let cardPlacement = coordinator.placement(for: CGSize(width: 352, height: 200), anchor: anchor)
        #expect(cardPlacement.side == .below)
        // Below: minY = 825 - 13 - 200 = 612
        #expect(cardPlacement.frame == CGRect(x: 474, y: 612, width: 352, height: 200))
        #expect(cardPlacement.arrowOffsetX == 176)
        #expect(cardPlacement.frame.minY >= visibleFrame.minY + AnchorCalculator.screenPadding)
    }

    @MainActor
    @Test("When neither above nor below fits completely on a short screen, placement chooses the larger side and clamps vertically inside visibleFrame")
    func shortScreenChoosesLargerSideAndClampsVertically() {
        let env = FakeDesktopEnvironment()
        let shortScreen = CGRect(x: 0, y: 40, width: 1280, height: 320)
        env.visibleFrames = [shortScreen]

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )
        // Anchor near upper third: more space below (260 - 13 - 54 = 193) than above (346 - (280 + 13) = 53)
        let anchor = AnchorRect(x: 500, y: 260, width: 100, height: 20)
        let placement = coordinator.placement(for: CGSize(width: 352, height: 260), anchor: anchor)

        #expect(placement.side == .below)
        #expect(placement.frame.minY >= shortScreen.minY + AnchorCalculator.screenPadding)
        #expect(placement.frame.maxY <= shortScreen.maxY - AnchorCalculator.screenPadding)
    }

    // MARK: - Slice 2: Horizontal Clamping, Arrow Alignment & Multi-Monitor Layouts

    @MainActor
    @Test("Left and right screen edges clamp panel horizontally while keeping arrow aimed at anchor and safely inset at corners")
    func horizontalClampingAndArrowAlignment() {
        let env = FakeDesktopEnvironment()
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 875)
        env.visibleFrames = [primary]

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )

        // Near left edge: anchor midX = 80; un-clamped card left would be 80 - 176 = -96
        // Must clamp card minX to 14, and shift arrowOffsetX to 80 - 14 = 66
        let leftAnchor = AnchorRect(x: 60, y: 400, width: 40, height: 20)
        let leftCard = coordinator.placement(for: CGSize(width: 352, height: 180), anchor: leftAnchor)
        #expect(leftCard.side == .above)
        #expect(leftCard.frame.minX == 14)
        #expect(leftCard.frame.maxX == 366)
        #expect(leftCard.arrowOffsetX == 66)
        #expect(leftCard.frame.minX + leftCard.arrowOffsetX == 80)

        // Extreme left corner: anchor midX = 18; raw offset = 4 -> safely inset to 12
        let extremeLeft = AnchorRect.point(CGPoint(x: 18, y: 400))
        let extremeLeftCard = coordinator.placement(for: CGSize(width: 352, height: 180), anchor: extremeLeft)
        #expect(extremeLeftCard.frame.minX == 14)
        #expect(extremeLeftCard.arrowOffsetX == 12)

        // Near right edge: anchor midX = 1380; un-clamped card maxX would be 1380 + 176 = 1556 > 1426
        // Must clamp card maxX to 1426 (minX = 1074), arrowOffsetX = 1380 - 1074 = 306
        let rightAnchor = AnchorRect(x: 1360, y: 400, width: 40, height: 20)
        let rightCard = coordinator.placement(for: CGSize(width: 352, height: 180), anchor: rightAnchor)
        #expect(rightCard.frame.maxX == 1426)
        #expect(rightCard.frame.minX == 1074)
        #expect(rightCard.arrowOffsetX == 306)
        #expect(rightCard.frame.minX + rightCard.arrowOffsetX == 1380)

        // Extreme right corner: anchor midX = 1438; raw offset = 364 -> safely inset to 352 - 12 = 340
        let extremeRight = AnchorRect.point(CGPoint(x: 1438, y: 400))
        let extremeRightCard = coordinator.placement(for: CGSize(width: 352, height: 180), anchor: extremeRight)
        #expect(extremeRightCard.frame.maxX == 1426)
        #expect(extremeRightCard.arrowOffsetX == 340)
    }

    @MainActor
    @Test("Multi-monitor layout with negative-X left display and offset right display clamps and flips within the active monitor")
    func multiMonitorNegativeAndOffsetSecondaryDisplays() async {
        let env = FakeDesktopEnvironment()
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let leftSecondary = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        let rightSecondary = CGRect(x: 1440, y: 70, width: 2560, height: 1345)
        env.visibleFrames = [primary, leftSecondary, rightSecondary]

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )

        // 1. Mouse-release fallback (AX bounds nil) near top-right edge of negative-X left secondary monitor
        env.accessibilitySelection = AccessibilitySelection(text: "Secondary monitor", bounds: nil)
        let leftTopRightPoint = CGPoint(x: -40, y: 1030)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: leftTopRightPoint)
        )
        guard case let .badgeVisible(_, fallbackAnchor) = coordinator.state else {
            Issue.record("Expected .badgeVisible, got \(coordinator.state)")
            return
        }
        #expect(fallbackAnchor == .point(leftTopRightPoint))

        let leftSecondaryCard = coordinator.placement(for: CGSize(width: 352, height: 180), anchor: fallbackAnchor)
        // Must stay on leftSecondary (-1920..0), NOT bleed onto primary (0..1440), and flip below top edge (1055 - 14 = 1041)
        #expect(leftSecondaryCard.side == .below)
        #expect(leftSecondaryCard.frame.maxX == -14)
        #expect(leftSecondaryCard.frame.minX == -366)
        #expect(leftSecondaryCard.frame.maxY <= leftSecondary.maxY - 14)
        #expect(leftSecondaryCard.frame.minY == 837)
        // Arrow still points to anchor x = -40: -40 - (-366) = 326
        #expect(leftSecondaryCard.arrowOffsetX == 326)

        // 2. Near left edge of negative-X left secondary monitor
        let farLeftAnchor = AnchorRect(x: -1905, y: 500, width: 30, height: 20)
        let farLeftCard = coordinator.placement(for: CGSize(width: 352, height: 160), anchor: farLeftAnchor)
        #expect(farLeftCard.side == .above)
        #expect(farLeftCard.frame.minX == -1906)
        #expect(farLeftCard.frame.maxX == -1554)
        #expect(farLeftCard.arrowOffsetX == 16)

        // 3. On offset right secondary monitor (Dock at y: 0..70, visibleFrame minY = 70, maxY = 1415)
        let rightNearTop = AnchorRect(x: 1460, y: 1380, width: 60, height: 20)
        let rightCard = coordinator.placement(for: CGSize(width: 352, height: 200), anchor: rightNearTop)
        #expect(rightCard.side == .below)
        #expect(rightCard.frame.minX == 1454) // 1440 + 14, never bleeds back onto primary
        #expect(rightCard.frame.maxX == 1806)
        #expect(rightCard.frame.minY == 1167)
        // anchor midX = 1490 -> arrowOffsetX = 1490 - 1454 = 36
        #expect(rightCard.arrowOffsetX == 36)

        // 4. Anchor slightly inside menu-bar strip above leftSecondary (y = 1070 > 1055) resolves to nearest screen (leftSecondary)
        let menuBarStripAnchor = AnchorRect.point(CGPoint(x: -960, y: 1070))
        let nearestPlacement = coordinator.placement(for: CGSize(width: 352, height: 160), anchor: menuBarStripAnchor)
        #expect(nearestPlacement.side == .below)
        #expect(nearestPlacement.frame.minX >= leftSecondary.minX + 14)
        #expect(nearestPlacement.frame.maxX <= leftSecondary.maxX - 14)
        #expect(nearestPlacement.frame.maxY <= leftSecondary.maxY - 14)
    }

    @MainActor
    @Test("Clicking Trigger Badge expands Translation Card from the exact same anchor and global arrow X")
    func clickingBadgeExpandsCardFromSameAnchorAndArrowPosition() async throws {
        let env = FakeDesktopEnvironment()
        env.visibleFrames = [CGRect(x: 0, y: 0, width: 1440, height: 875)]
        let selectionBounds = CGRect(x: 70, y: 500, width: 80, height: 20) // midX = 110
        env.accessibilitySelection = AccessibilitySelection(text: "Anchor stability", bounds: selectionBounds)

        AnchorSuiteURLProtocol.setHandler { request in
            let url = try #require(request.url)
            return StubURLProtocol.makeJSONResponse(
                url: url,
                statusCode: 200,
                body: #"{"data":{"translations":[{"translatedText":"锚点稳定"}]}}"#
            )
        }

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 150, y: 510))
        )

        guard case let .badgeVisible(_, badgeAnchor) = coordinator.state else {
            Issue.record("Expected .badgeVisible, got \(coordinator.state)")
            return
        }
        let badgePlacement = coordinator.placement(for: CGSize(width: 32, height: 32), anchor: badgeAnchor)

        await coordinator.triggerBadgeClicked()

        guard case let .translated(_, cardAnchor) = coordinator.state else {
            Issue.record("Expected .translated, got \(coordinator.state)")
            return
        }
        #expect(cardAnchor == badgeAnchor)

        let cardPlacement = coordinator.placement(for: CGSize(width: 352, height: 180), anchor: cardAnchor)
        #expect(cardPlacement.side == badgePlacement.side)
        #expect(cardPlacement.frame.minY == badgePlacement.frame.minY)
        // Card clamps to left edge (minX = 14) while arrow stays aligned with badge's global arrow X (110)
        #expect(cardPlacement.frame.minX == 14)
        #expect(cardPlacement.frame.minX + cardPlacement.arrowOffsetX == badgePlacement.frame.minX + badgePlacement.arrowOffsetX)
        #expect(cardPlacement.frame.minX + cardPlacement.arrowOffsetX == 110)
    }

    // MARK: - Slice 3: Input-Driven Dismissal Events (Badge vs Translation Card)

    @MainActor
    @Test("Unclicked Trigger Badge hides immediately on keypress, scroll, outside click, Escape, and app switch")
    func unclickedTriggerBadgeDismissesOnEveryInputEvent() async {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(
            text: "Dismiss quickly",
            bounds: CGRect(x: 200, y: 400, width: 100, height: 20)
        )
        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )

        let events: [DismissalEvent] = [.keyPress, .scroll, .outsideClick, .escapeKey, .appSwitch]
        for event in events {
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 250, y: 410))
            )
            guard case .badgeVisible = coordinator.state else {
                Issue.record("Expected .badgeVisible before \(event), got \(coordinator.state)")
                return
            }

            coordinator.handleDismissal(event)
            #expect(coordinator.state == .idle, "Expected .badgeVisible to dismiss on \(event)")
        }
    }

    @MainActor
    @Test("Open Translation Card ignores keypress, scroll, app switch, and idle timeout, dismissing only on outside click or Escape")
    func translationCardDismissesOnlyOnOutsideClickOrEscape() async throws {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(
            text: "Keep reading",
            bounds: CGRect(x: 300, y: 400, width: 100, height: 20)
        )
        AnchorSuiteURLProtocol.setHandler { request in
            let url = try #require(request.url)
            return StubURLProtocol.makeJSONResponse(
                url: url,
                statusCode: 200,
                body: #"{"data":{"translations":[{"translatedText":"继续阅读"}]}}"#
            )
        }

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 350, y: 410))
        )
        await coordinator.triggerBadgeClicked()

        let translatedState = coordinator.state
        guard case .translated = translatedState else {
            Issue.record("Expected .translated, got \(translatedState)")
            return
        }

        // Scroll, keypress (e.g. Cmd+C partial copy), app switch, and stale idle timeout must NOT hide the card
        for ignoredEvent in [DismissalEvent.keyPress, .scroll, .appSwitch, .idleTimeout] {
            coordinator.handleDismissal(ignoredEvent)
            #expect(coordinator.state == translatedState, "Card should stay open on \(ignoredEvent)")
        }

        // Outside click dismisses translated card
        coordinator.handleDismissal(.outsideClick)
        #expect(coordinator.state == .idle)

        // Error card (distinct text so Translation Cache does not short-circuit) also ignores
        // keypress/scroll/appSwitch/idleTimeout and dismisses on Escape
        env.accessibilitySelection = AccessibilitySelection(
            text: "Trigger timeout error",
            bounds: CGRect(x: 300, y: 400, width: 100, height: 20)
        )
        AnchorSuiteURLProtocol.setHandler { _ in
            throw URLError(.timedOut)
        }
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 350, y: 410))
        )
        await coordinator.triggerBadgeClicked()
        let errorState = coordinator.state
        guard case .error = errorState else {
            Issue.record("Expected .error, got \(errorState)")
            return
        }
        for ignoredEvent in [DismissalEvent.keyPress, .scroll, .appSwitch, .idleTimeout] {
            coordinator.handleDismissal(ignoredEvent)
            #expect(coordinator.state == errorState, "Error card should stay open on \(ignoredEvent)")
        }
        coordinator.handleDismissal(.escapeKey)
        #expect(coordinator.state == .idle)
    }

    // MARK: - Slice 4: Deterministic 3.5-Second Idle Timer & Stale-Callback Immunity

    @MainActor
    @Test("Unclicked Trigger Badge schedules a 3.5-second idle timer and auto-dismisses when it fires")
    func badgeSchedulesThreePointFiveSecondTimerAndAutoDismisses() async throws {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(
            text: "Idle badge",
            bounds: CGRect(x: 400, y: 400, width: 90, height: 20)
        )
        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )

        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 445, y: 410))
        )
        #expect(env.activeTimers.count == 1)
        let timer = try #require(env.activeTimers.first)
        #expect(timer.delay == 3.5)

        env.fireAllActiveTimers()

        #expect(coordinator.state == .idle)
        #expect(env.activeTimers.isEmpty)
    }

    @MainActor
    @Test("Clicking Trigger Badge cancels the 3.5-second timer so the Translation Card never auto-dismisses")
    func clickingBadgeCancelsIdleTimerAndKeepsCardOpen() async throws {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(
            text: "Open card",
            bounds: CGRect(x: 400, y: 400, width: 90, height: 20)
        )
        AnchorSuiteURLProtocol.setHandler { request in
            let url = try #require(request.url)
            return StubURLProtocol.makeJSONResponse(
                url: url,
                statusCode: 200,
                body: #"{"data":{"translations":[{"translatedText":"打开卡片"}]}}"#
            )
        }

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )

        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 445, y: 410))
        )
        let firstTimer = try #require(env.activeTimers.first)
        #expect(firstTimer.isCancelled == false)

        await coordinator.triggerBadgeClicked()

        #expect(firstTimer.isCancelled == true)
        #expect(env.activeTimers.isEmpty)

        // Even if the cancelled timer's callback were somehow delivered late, card stays translated
        let openState = coordinator.state
        guard case .translated = openState else {
            Issue.record("Expected .translated, got \(openState)")
            return
        }
        firstTimer.action()
        #expect(coordinator.state == openState)
    }

    @MainActor
    @Test("Re-selecting text cancels the prior timer, starts a fresh 3.5-second timer, and ignores stale callbacks")
    func reSelectionResetsTimerWithoutStaleDismissal() async throws {
        let env = FakeDesktopEnvironment()
        let firstBounds = CGRect(x: 200, y: 400, width: 80, height: 20)
        env.accessibilitySelection = AccessibilitySelection(text: "First selection", bounds: firstBounds)

        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )

        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 240, y: 410))
        )
        #expect(env.scheduledTimers.count == 1)
        let firstTimer = try #require(env.scheduledTimers.first)
        #expect(firstTimer.delay == 3.5)
        #expect(firstTimer.isCancelled == false)

        // User makes a second selection before 3.5s elapses
        let secondBounds = CGRect(x: 500, y: 500, width: 90, height: 20)
        env.accessibilitySelection = AccessibilitySelection(text: "Second selection", bounds: secondBounds)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 545, y: 510))
        )

        #expect(firstTimer.isCancelled == true)
        #expect(env.activeTimers.count == 1)
        let secondTimer = try #require(env.activeTimers.first)
        #expect(secondTimer !== firstTimer)
        #expect(secondTimer.delay == 3.5)

        let expectedSecondState = PresentationState.badgeVisible(
            SelectionSnapshot(text: "Second selection", sourceApp: env.frontmostApp),
            AnchorRect(rect: secondBounds)
        )
        #expect(coordinator.state == expectedSecondState)

        // Stale invocation of first timer's action must NOT dismiss the second badge
        firstTimer.action()
        #expect(coordinator.state == expectedSecondState)
        #expect(secondTimer.isCancelled == false)

        // Firing the current (second) timer dismisses the second badge cleanly
        env.fireAllActiveTimers()
        #expect(coordinator.state == .idle)
        #expect(env.activeTimers.isEmpty)
    }

    @MainActor
    @Test("Input dismissal of an unclicked Trigger Badge cancels its pending 3.5-second timer")
    func inputDismissalCancelsPendingIdleTimer() async throws {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(
            text: "Scrolled away",
            bounds: CGRect(x: 300, y: 300, width: 80, height: 20)
        )
        let coordinator = PoptransCoordinator(
            environment: env, allowanceStore: .testConfirmed(),
            translationClient: GoogleTranslationClient(session: AnchorSuiteURLProtocol.makeSession())
        )

        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 340, y: 310))
        )
        let timer = try #require(env.activeTimers.first)

        coordinator.handleDismissal(.scroll)
        #expect(coordinator.state == .idle)
        #expect(timer.isCancelled == true)
        #expect(env.activeTimers.isEmpty)
    }
}
