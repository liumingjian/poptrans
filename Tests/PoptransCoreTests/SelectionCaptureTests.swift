import CoreGraphics
import Foundation
import PoptransCore
import Testing

@Suite("Hybrid Selection Capture & Noise Filtering", .serialized)
struct SelectionCaptureTests {
    // MARK: - Slice 1: AX-First & Transient Clipboard Fallback

    @MainActor
    @Test("AX selection shows Trigger Badge without touching clipboard")
    func axSelectionSkipsClipboardCompletely() async {
        let env = FakeDesktopEnvironment()
        let axBounds = CGRect(x: 180, y: 420, width: 120, height: 20)
        env.accessibilitySelection = AccessibilitySelection(
            text: "Structured concurrency",
            bounds: axBounds
        )
        env.currentPasteboardPlainText = "previous clipboard content"
        env.currentPasteboardSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: [
                "public.utf8-plain-text": Data("previous clipboard content".utf8),
            ]),
        ])

        let coordinator = PoptransCoordinator(environment: env)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 300, y: 430))
        )

        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Structured concurrency", sourceApp: env.frontmostApp),
            AnchorRect(rect: axBounds)
        ))
        #expect(env.readAccessibilitySelectionCallCount == 1)
        #expect(env.snapshotPasteboardCallCount == 0)
        #expect(env.simulateCopyCallCount == 0)
        #expect(env.readPasteboardPlainTextCallCount == 0)
        #expect(env.restoredPasteboards.isEmpty)
    }

    @MainActor
    @Test("Clipboard fallback captures selection when AX is empty and restores multi-type pasteboard with transient/concealed markers")
    func clipboardFallbackCapturesAndRestoresMultiTypePasteboard() async {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = nil

        let originalSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: [
                "public.utf8-plain-text": Data("existing user text".utf8),
                "public.rtf": Data("{\\rtf1 existing rich text}".utf8),
                "public.png": Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]),
            ]),
        ])
        env.currentPasteboardSnapshot = originalSnapshot
        env.currentPasteboardPlainText = "existing user text"
        env.currentPasteboardChangeCount = 10

        env.onSimulateCopy = { fake in
            fake.currentPasteboardChangeCount += 1
            fake.currentPasteboardPlainText = "Fallback from VS Code"
            fake.currentPasteboardSnapshot = PasteboardSnapshot(items: [
                PasteboardItemSnapshot(dataByType: [
                    "public.utf8-plain-text": Data("Fallback from VS Code".utf8),
                ]),
            ])
        }

        let coordinator = PoptransCoordinator(environment: env)
        let mousePoint = CGPoint(x: 520, y: 380)

        for trigger in [SelectionTriggerKind.drag, .doubleClick, .tripleClick] {
            coordinator.dismiss()
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: trigger, mouseLocation: mousePoint)
            )

            #expect(coordinator.state == .badgeVisible(
                SelectionSnapshot(text: "Fallback from VS Code", sourceApp: env.frontmostApp),
                .point(mousePoint)
            ))
        }

        #expect(env.snapshotPasteboardCallCount == 3)
        #expect(env.simulateCopyCallCount == 3)
        #expect(env.readPasteboardPlainTextCallCount == 3)
        #expect(env.restoredPasteboards.count == 3)
        for restoration in env.restoredPasteboards {
            #expect(restoration.snapshot == originalSnapshot)
            #expect(restoration.transientAndConcealed == true)
        }
        #expect(env.currentPasteboardSnapshot == originalSnapshot)
    }

    @MainActor
    @Test("Empty AX string falls back to clipboard capture")
    func emptyAXStringFallsBackToClipboard() async throws {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(text: "", bounds: nil)
        env.currentPasteboardChangeCount = 5
        let originalSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: [
                "public.utf8-plain-text": Data("keep me".utf8),
            ]),
        ])
        env.currentPasteboardSnapshot = originalSnapshot

        env.onSimulateCopy = { fake in
            fake.currentPasteboardChangeCount += 1
            fake.currentPasteboardPlainText = "Electron editor selection"
        }

        let coordinator = PoptransCoordinator(environment: env)
        let mousePoint = CGPoint(x: 240, y: 610)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: mousePoint)
        )

        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Electron editor selection", sourceApp: env.frontmostApp),
            .point(mousePoint)
        ))
        let restoration = try #require(env.restoredPasteboards.first)
        #expect(env.restoredPasteboards.count == 1)
        #expect(restoration.snapshot == originalSnapshot)
        #expect(restoration.transientAndConcealed == true)
    }

    // MARK: - Slice 2: Unchanged Pasteboard, Delayed Poll, Abnormal Restoration & End-to-End Translation

    @MainActor
    @Test("Simulated Cmd+C with unchanged pasteboard count stays idle and never misuses prior clipboard text")
    func unchangedPasteboardCountStaysIdleWithoutReadingOldClipboard() async {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = nil
        let originalSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: [
                "public.utf8-plain-text": Data("stale clipboard text that must not translate".utf8),
            ]),
        ])
        env.currentPasteboardSnapshot = originalSnapshot
        env.currentPasteboardPlainText = "stale clipboard text that must not translate"
        env.currentPasteboardChangeCount = 42
        // onSimulateCopy does NOT increment changeCount (e.g., dragging empty canvas or scrollbar)
        env.onSimulateCopy = { _ in }

        let coordinator = PoptransCoordinator(environment: env)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 310, y: 290))
        )

        #expect(coordinator.state == .idle)
        #expect(env.snapshotPasteboardCallCount == 1)
        #expect(env.simulateCopyCallCount == 1)
        #expect(env.readPasteboardPlainTextCallCount == 0)
        #expect(env.restoredPasteboards.isEmpty)
        #expect(env.currentPasteboardSnapshot == originalSnapshot)
        #expect(env.sleepDurationsMs.count == SelectionCaptureService.defaultCopyPollAttempts)
    }

    @MainActor
    @Test("Non-text clipboard copy still restores prior pasteboard with transient/concealed markers and stays idle")
    func nonTextCopyStillRestoresPriorPasteboard() async throws {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = nil
        let originalSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: [
                "public.rtf": Data("{\\rtf1 original}".utf8),
                "public.png": Data([0x89, 0x50, 0x4E, 0x47]),
            ]),
        ])
        env.currentPasteboardSnapshot = originalSnapshot
        env.currentPasteboardChangeCount = 7

        env.onSimulateCopy = { fake in
            fake.currentPasteboardChangeCount += 1
            fake.currentPasteboardPlainText = nil
            fake.currentPasteboardSnapshot = PasteboardSnapshot(items: [
                PasteboardItemSnapshot(dataByType: ["public.png": Data([0x01, 0x02])]),
            ])
        }

        let coordinator = PoptransCoordinator(environment: env)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 100, y: 200))
        )

        #expect(coordinator.state == .idle)
        let restoration = try #require(env.restoredPasteboards.first)
        #expect(env.restoredPasteboards.count == 1)
        #expect(restoration.snapshot == originalSnapshot)
        #expect(restoration.transientAndConcealed == true)
        #expect(env.currentPasteboardSnapshot == originalSnapshot)
    }

    @MainActor
    @Test("Delayed Electron copy succeeds after polling and restores pasteboard")
    func delayedClipboardCopySucceedsAfterPolling() async throws {
        let base = FakeDesktopEnvironment()
        base.accessibilitySelection = nil
        let originalSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: ["public.utf8-plain-text": Data("before".utf8)]),
        ])
        base.currentPasteboardSnapshot = originalSnapshot
        base.currentPasteboardChangeCount = 100

        let env = SleepHookDesktopEnvironment(wrapping: base)
        var sleepCount = 0
        env.onSleep = { _ in
            sleepCount += 1
            if sleepCount == 3 {
                base.currentPasteboardChangeCount += 1
                base.currentPasteboardPlainText = "Delayed VS Code copy"
            }
        }

        let coordinator = PoptransCoordinator(environment: env)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 410, y: 520))
        )

        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Delayed VS Code copy", sourceApp: base.frontmostApp),
            .point(CGPoint(x: 410, y: 520))
        ))
        #expect(base.sleepDurationsMs.count == 3)
        let restoration = try #require(base.restoredPasteboards.first)
        #expect(restoration.snapshot == originalSnapshot)
        #expect(restoration.transientAndConcealed == true)
    }

    @MainActor
    @Test("Cancelled capture after pasteboard mutation stays idle and still restores original pasteboard")
    func cancelledCaptureStillRestoresMutatedPasteboard() async throws {
        let base = FakeDesktopEnvironment()
        base.accessibilitySelection = nil
        let originalSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: ["public.rtf": Data("{\\rtf1 safe}".utf8)]),
        ])
        base.currentPasteboardSnapshot = originalSnapshot
        base.currentPasteboardChangeCount = 20

        let env = SleepHookDesktopEnvironment(wrapping: base)
        var runningTask: Task<Void, Never>?
        env.onSleep = { _ in
            // Simulate app finishing Cmd+C right as capture task gets cancelled
            base.currentPasteboardChangeCount += 1
            base.currentPasteboardPlainText = "Should not show badge"
            runningTask?.cancel()
        }

        let coordinator = PoptransCoordinator(environment: env)
        let task = Task { @MainActor in
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 200, y: 300))
            )
        }
        runningTask = task
        await task.value

        #expect(coordinator.state == .idle)
        let restoration = try #require(base.restoredPasteboards.first)
        #expect(restoration.snapshot == originalSnapshot)
        #expect(restoration.transientAndConcealed == true)
    }

    @MainActor
    @Test("Clipboard fallback selection translates end-to-end via URLProtocol while preserving prior pasteboard")
    func clipboardFallbackTranslatesEndToEnd() async throws {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = nil
        let originalSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: ["public.utf8-plain-text": Data("user clipboard".utf8)]),
        ])
        env.currentPasteboardSnapshot = originalSnapshot
        env.currentPasteboardChangeCount = 3
        env.onSimulateCopy = { fake in
            fake.currentPasteboardChangeCount += 1
            fake.currentPasteboardPlainText = "Circuit breaker"
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SelectionCaptureStubURLProtocol.self]
        let session = URLSession(configuration: config)

        let coordinator = PoptransCoordinator(
            environment: env,
            translationClient: GoogleTranslationClient(session: session)
        )
        let anchorPoint = CGPoint(x: 330, y: 440)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: anchorPoint)
        )
        await coordinator.triggerBadgeClicked()

        #expect(coordinator.state == .translated(
            TranslationResult(
                sourceText: "Circuit breaker",
                translatedText: "断路器",
                direction: .zhCN
            ),
            .point(anchorPoint)
        ))
        let restoration = try #require(env.restoredPasteboards.first)
        #expect(restoration.snapshot == originalSnapshot)
        #expect(restoration.transientAndConcealed == true)
    }

    // MARK: - Slice 3: Gesture & Keyboard Selection Filtering

    @MainActor
    @Test("Mouse gesture classifier accepts drag > 5px, double-click, and triple-click while rejecting single clicks and <= 5px drags")
    func mouseGestureClassifierRules() {
        let origin = CGPoint(x: 100, y: 200)

        // Single click without movement -> ignored
        #expect(SelectionCaptureService.classifyMouseUp(
            downLocation: origin,
            upLocation: origin,
            clickCount: 1
        ) == nil)

        // Tiny drag at exact 5.0px boundary (3-4-5 triangle) -> ignored
        #expect(SelectionCaptureService.classifyMouseUp(
            downLocation: origin,
            upLocation: CGPoint(x: 103, y: 204),
            clickCount: 1
        ) == nil)

        // Horizontal 5.0px drag -> ignored
        #expect(SelectionCaptureService.classifyMouseUp(
            downLocation: origin,
            upLocation: CGPoint(x: 105, y: 200),
            clickCount: 1
        ) == nil)

        // Drag strictly greater than 5.0px -> .drag
        #expect(SelectionCaptureService.classifyMouseUp(
            downLocation: origin,
            upLocation: CGPoint(x: 105.1, y: 200),
            clickCount: 1
        ) == .drag)

        // Double-click with minor jitter (<= 5px) -> .doubleClick
        #expect(SelectionCaptureService.classifyMouseUp(
            downLocation: origin,
            upLocation: CGPoint(x: 102, y: 201),
            clickCount: 2
        ) == .doubleClick)

        // Triple-click -> .tripleClick
        #expect(SelectionCaptureService.classifyMouseUp(
            downLocation: origin,
            upLocation: origin,
            clickCount: 3
        ) == .tripleClick)

        // Missing mouse-down location on single click -> ignored
        #expect(SelectionCaptureService.classifyMouseUp(
            downLocation: nil,
            upLocation: origin,
            clickCount: 1
        ) == nil)
    }

    @MainActor
    @Test("Keyboard-only selections (Shift+Arrow, Cmd+A) never trigger Selection Capture or show Trigger Badge")
    func keyboardOnlySelectionsNeverTriggerCapture() async {
        let env = FakeDesktopEnvironment()
        // Even if the user has selected text via Shift+Arrow or Cmd+A in the active app,
        // keyboard events only arrive as DismissalEvent.keyPress, never as SelectionEvent.
        env.accessibilitySelection = AccessibilitySelection(
            text: "Selected via Shift+Arrow or Cmd+A",
            bounds: CGRect(x: 100, y: 300, width: 200, height: 20)
        )

        let coordinator = PoptransCoordinator(environment: env)
        coordinator.handleDismissal(.keyPress)
        coordinator.handleDismissal(.keyPress)

        #expect(coordinator.state == .idle)
        #expect(env.readAccessibilitySelectionCallCount == 0)
        #expect(env.snapshotPasteboardCallCount == 0)
        #expect(env.simulateCopyCallCount == 0)
    }

    // MARK: - Slice 4: Noise Filtering (< 2 Meaningful Chars & > 5,000 Chars)

    @MainActor
    @Test("Selections with fewer than 2 meaningful characters are silently ignored on both AX and clipboard paths")
    func tooShortOrPunctuationOnlySelectionsAreIgnored() async throws {
        let noisyInputs = [
            " ",
            "\n\t  \r\n",
            "a",
            "Z",
            "你",
            "  a  ",
            " a.",
            "(你)",
            "你！",
            "...",
            "---",
            "()[]{}",
            "!@#$%^&*",
            "👍🔥",
        ]

        // AX path: stays idle, never touches clipboard
        for raw in noisyInputs {
            let env = FakeDesktopEnvironment()
            env.accessibilitySelection = AccessibilitySelection(text: raw)
            let coordinator = PoptransCoordinator(environment: env)

            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 120, y: 220))
            )

            #expect(coordinator.state == .idle, "Expected AX input \(raw.debugDescription) to be ignored")
            #expect(env.simulateCopyCallCount == 0)
        }

        // Clipboard fallback path: stays idle AND still restores prior pasteboard
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = nil
        let originalSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: ["public.utf8-plain-text": Data("keep".utf8)]),
        ])
        env.currentPasteboardSnapshot = originalSnapshot
        env.currentPasteboardChangeCount = 1
        env.onSimulateCopy = { fake in
            fake.currentPasteboardChangeCount += 1
            fake.currentPasteboardPlainText = " a "
        }

        let coordinator = PoptransCoordinator(environment: env)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 120, y: 220))
        )

        #expect(coordinator.state == .idle)
        let restoration = try #require(env.restoredPasteboards.first)
        #expect(restoration.snapshot == originalSnapshot)
        #expect(restoration.transientAndConcealed == true)
    }

    @MainActor
    @Test("Selections exceeding 5,000 characters are ignored while boundary 5,000-char and valid short words pass")
    func lengthUpperBoundAndValidShortWords() async {
        // 5,001 chars -> rejected
        let tooLong = String(repeating: "a", count: 5_001)
        let envTooLong = FakeDesktopEnvironment()
        envTooLong.accessibilitySelection = AccessibilitySelection(text: tooLong)
        let coordTooLong = PoptransCoordinator(environment: envTooLong)
        await coordTooLong.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 100, y: 100))
        )
        #expect(coordTooLong.state == .idle)

        // Exactly 5,000 chars with surrounding whitespace -> accepted & trimmed
        let exactLimit = String(repeating: "a", count: 5_000)
        let envLimit = FakeDesktopEnvironment()
        envLimit.accessibilitySelection = AccessibilitySelection(text: "  \(exactLimit)\n")
        let coordLimit = PoptransCoordinator(environment: envLimit)
        await coordLimit.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 100, y: 100))
        )
        #expect(coordLimit.state == .badgeVisible(
            SelectionSnapshot(text: exactLimit, sourceApp: envLimit.frontmostApp),
            .point(CGPoint(x: 100, y: 100))
        ))

        // Valid short Chinese/English words & identifiers
        for valid in ["Go", "AI", "你好", "中文", "v2", "  OK  "] {
            let env = FakeDesktopEnvironment()
            env.accessibilitySelection = AccessibilitySelection(text: valid)
            let coordinator = PoptransCoordinator(environment: env)
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 50, y: 50))
            )
            let expected = valid.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(
                coordinator.state == .badgeVisible(
                    SelectionSnapshot(text: expected, sourceApp: env.frontmostApp),
                    .point(CGPoint(x: 50, y: 50))
                ),
                "Expected valid short selection \(valid.debugDescription) to show Trigger Badge"
            )
        }
    }

    // MARK: - Slice 5: Noise Filtering (Pure Numeric Literals & Pure HTTP/HTTPS URLs)

    @MainActor
    @Test("Pure numeric literals are silently ignored while code identifiers and sentences containing numbers pass")
    func pureNumbersAreIgnoredWhileMixedTextPasses() async throws {
        let pureNumbers = [
            "42",
            "00",
            "1234567890",
            "+42",
            "-42",
            "−42",
            "3.14159",
            "-0.5",
            ".75",
            "1,000",
            "1,234,567.89",
            "-1,234,567.89",
            "1_000_000",
            "99.5%",
            "-3.2%",
            "$100",
            "$1,299.99",
            "-$50.00",
            "¥88.5",
            "€42.50",
            "1e5",
            "1.5e-3",
            "2.5E+10",
            "0xDEADBEEF",
            "0b1010_1100",
            "0o755",
            "  3,456.78 \n",
        ]

        for raw in pureNumbers {
            let env = FakeDesktopEnvironment()
            env.accessibilitySelection = AccessibilitySelection(text: raw)
            let coordinator = PoptransCoordinator(environment: env)
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 200, y: 200))
            )
            #expect(coordinator.state == .idle, "Expected pure number \(raw.debugDescription) to be ignored")
        }

        // Clipboard fallback also filters pure numbers and still restores original pasteboard
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = nil
        let originalSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: ["public.utf8-plain-text": Data("keep clipboard".utf8)]),
        ])
        env.currentPasteboardSnapshot = originalSnapshot
        env.currentPasteboardChangeCount = 2
        env.onSimulateCopy = { fake in
            fake.currentPasteboardChangeCount += 1
            fake.currentPasteboardPlainText = "1,234.56"
        }
        let fallbackCoord = PoptransCoordinator(environment: env)
        await fallbackCoord.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 200, y: 200))
        )
        #expect(fallbackCoord.state == .idle)
        let restoration = try #require(env.restoredPasteboards.first)
        #expect(restoration.snapshot == originalSnapshot)
        #expect(restoration.transientAndConcealed == true)

        // Valid code identifiers and sentences with digits MUST pass
        let validSelections = [
            "user_123",
            "v2",
            "e2e",
            "http2",
            "URLSession.shared",
            "camelCase2026",
            "3D rendering",
            "HTTP 404 Not Found",
            "Release 2.0 is ready",
            "共有 1,234 条记录",
        ]

        for valid in validSelections {
            let envValid = FakeDesktopEnvironment()
            envValid.accessibilitySelection = AccessibilitySelection(text: valid)
            let coordinator = PoptransCoordinator(environment: envValid)
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 150, y: 150))
            )
            #expect(
                coordinator.state == .badgeVisible(
                    SelectionSnapshot(text: valid, sourceApp: envValid.frontmostApp),
                    .point(CGPoint(x: 150, y: 150))
                ),
                "Expected valid text \(valid.debugDescription) to show Trigger Badge"
            )
        }
    }

    @MainActor
    @Test("Pure HTTP/HTTPS URLs are silently ignored while paragraphs containing URLs pass")
    func pureHTTPURLsAreIgnoredWhileParagraphsWithURLsPass() async {
        let pureURLs = [
            "https://example.com",
            "http://example.com",
            "https://example.com/path/to/page?foo=bar&baz=1#section",
            "HTTPS://EXAMPLE.COM/Docs",
            "http://localhost:8080/api/v1/translate",
            "https://127.0.0.1:3000/health",
            "https://en.wikipedia.org/wiki/Swift_(programming_language)",
            "https://example.com/文档/测试?q=中文",
            "  https://github.com/liumingjian/poptrans/issues/3 \n",
        ]

        for raw in pureURLs {
            let env = FakeDesktopEnvironment()
            env.accessibilitySelection = AccessibilitySelection(text: raw)
            let coordinator = PoptransCoordinator(environment: env)
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .tripleClick, mouseLocation: CGPoint(x: 260, y: 310))
            )
            #expect(coordinator.state == .idle, "Expected pure URL \(raw.debugDescription) to be ignored")
        }

        let validSelectionsWithURLs = [
            "Check https://example.com for details",
            "https://example.com is the project homepage",
            "参考链接：https://example.com/docs 了解更多",
            "https://example.com\nSee the documentation above for migration steps.",
        ]

        for valid in validSelectionsWithURLs {
            let env = FakeDesktopEnvironment()
            env.accessibilitySelection = AccessibilitySelection(text: valid)
            let coordinator = PoptransCoordinator(environment: env)
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 260, y: 310))
            )
            #expect(
                coordinator.state == .badgeVisible(
                    SelectionSnapshot(text: valid, sourceApp: env.frontmostApp),
                    .point(CGPoint(x: 260, y: 310))
                ),
                "Expected paragraph containing URL \(valid.debugDescription) to show Trigger Badge"
            )
        }
    }
}

/// Forwarding test double for observing/injecting deterministic side effects during `sleep(milliseconds:)`.
@MainActor
private final class SleepHookDesktopEnvironment: DesktopEnvironment {
    private let base: FakeDesktopEnvironment
    var onSleep: (@MainActor (UInt64) -> Void)?

    init(wrapping base: FakeDesktopEnvironment) {
        self.base = base
    }

    func isAccessibilityTrusted() -> Bool { base.isAccessibilityTrusted() }
    func openAccessibilitySettings() { base.openAccessibilitySettings() }
    func readAccessibilitySelection() -> AccessibilitySelection? { base.readAccessibilitySelection() }
    func pasteboardChangeCount() -> Int { base.pasteboardChangeCount() }
    func snapshotPasteboard() -> PasteboardSnapshot { base.snapshotPasteboard() }
    func simulateCopyKeystroke() { base.simulateCopyKeystroke() }
    func readPasteboardPlainText() -> String? { base.readPasteboardPlainText() }
    func restorePasteboard(_ snapshot: PasteboardSnapshot, transientAndConcealed: Bool) {
        base.restorePasteboard(snapshot, transientAndConcealed: transientAndConcealed)
    }
    func writePlainTextToPasteboard(_ text: String) { base.writePlainTextToPasteboard(text) }
    func frontmostApplication() -> AppIdentity? { base.frontmostApplication() }
    func ownBundleIdentifier() -> String { base.ownBundleIdentifier() }
    func screenVisibleFrames() -> [CGRect] { base.screenVisibleFrames() }
    func loadAPIKey() throws -> String? { try base.loadAPIKey() }
    func saveAPIKey(_ key: String) throws { try base.saveAPIKey(key) }
    func deleteAPIKey() throws { try base.deleteAPIKey() }
    func loadExcludedBundleIDs() -> Set<String>? { base.loadExcludedBundleIDs() }
    func saveExcludedBundleIDs(_ ids: Set<String>) { base.saveExcludedBundleIDs(ids) }
    func isLaunchAtLoginEnabled() -> Bool { base.isLaunchAtLoginEnabled() }
    func setLaunchAtLoginEnabled(_ enabled: Bool) throws { try base.setLaunchAtLoginEnabled(enabled) }
    func scheduleTimer(after seconds: TimeInterval, action: @escaping @MainActor () -> Void) -> AnyObject {
        base.scheduleTimer(after: seconds, action: action)
    }
    func cancelTimer(_ token: AnyObject) { base.cancelTimer(token) }
    func sleep(milliseconds: UInt64) async {
        await base.sleep(milliseconds: milliseconds)
        onSleep?(milliseconds)
    }
}

/// Isolated URLProtocol stub for SelectionCaptureTests so parallel Swift Testing suites never contend on shared handler state.
private final class SelectionCaptureStubURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url ?? URL(string: "https://translation.googleapis.com/language/translate/v2")!
        let (response, data) = StubURLProtocol.makeJSONResponse(
            url: url,
            statusCode: 200,
            body: #"{"data":{"translations":[{"translatedText":"断路器"}]}}"#
        )
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
