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

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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
            environment: env, allowanceStore: .testConfirmed(),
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

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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
            let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())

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

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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
        let coordTooLong = PoptransCoordinator(environment: envTooLong, allowanceStore: .testConfirmed())
        await coordTooLong.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 100, y: 100))
        )
        #expect(coordTooLong.state == .idle)

        // Exactly 5,000 chars with surrounding whitespace -> accepted & trimmed
        let exactLimit = String(repeating: "a", count: 5_000)
        let envLimit = FakeDesktopEnvironment()
        envLimit.accessibilitySelection = AccessibilitySelection(text: "  \(exactLimit)\n")
        let coordLimit = PoptransCoordinator(environment: envLimit, allowanceStore: .testConfirmed())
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
            let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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
            let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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
        let fallbackCoord = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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
            let coordinator = PoptransCoordinator(environment: envValid, allowanceStore: .testConfirmed())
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
            let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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
            let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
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

    // MARK: - Slice 6: Concurrent Triple-Click Serialization & In-Flight Dismissal Cancellation

    @MainActor
    @Test("Triple-click arriving during in-flight double-click waits for clean clipboard restore and shows only triple-click selection")
    func tripleClickDuringInFlightDoubleClickPreservesOriginalPasteboard() async throws {
        let base = FakeDesktopEnvironment()
        base.accessibilitySelection = nil

        let originalSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: [
                "public.utf8-plain-text": Data("user original clipboard".utf8),
                "public.rtf": Data("{\\rtf1 user original rich}".utf8),
            ]),
        ])
        base.currentPasteboardSnapshot = originalSnapshot
        base.currentPasteboardPlainText = "user original clipboard"
        base.currentPasteboardChangeCount = 10

        var snapshotsTaken: [PasteboardSnapshot] = []
        let env = ControllableSleepDesktopEnvironment(wrapping: base)
        env.onSnapshotPasteboard = { snapshot in
            snapshotsTaken.append(snapshot)
        }

        // First Cmd+C (double-click) has NOT incremented changeCount yet synchronously, so capture
        // enters the poll loop and suspends in `sleep`. During `sleep`, the target app finishes
        // writing the double-click word to the clipboard right as triple-click arrives.
        var copyCount = 0
        base.onSimulateCopy = { fake in
            copyCount += 1
            if copyCount == 2 {
                // Second Cmd+C (triple-click) writes full paragraph immediately
                fake.currentPasteboardChangeCount += 1
                fake.currentPasteboardPlainText = "Full paragraph selected by triple-click"
                fake.currentPasteboardSnapshot = PasteboardSnapshot(items: [
                    PasteboardItemSnapshot(dataByType: [
                        "public.utf8-plain-text": Data("Full paragraph selected by triple-click".utf8),
                    ]),
                ])
            }
        }

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
        let doubleClickPoint = CGPoint(x: 300, y: 400)
        let tripleClickPoint = CGPoint(x: 302, y: 400)

        let doubleClickTask = Task { @MainActor in
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .doubleClick, mouseLocation: doubleClickPoint)
            )
        }

        // Wait until double-click capture is suspended inside its first poll sleep
        await env.waitForNextSleep()

        // Simulate target app writing double-click selection into pasteboard while capture #1 is polling
        base.currentPasteboardChangeCount += 1
        base.currentPasteboardPlainText = "double"
        base.currentPasteboardSnapshot = PasteboardSnapshot(items: [
            PasteboardItemSnapshot(dataByType: [
                "public.utf8-plain-text": Data("double".utf8),
            ]),
        ])

        // Triple-click arrives BEFORE double-click finishes restoring the clipboard
        let tripleClickTask = Task { @MainActor in
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .tripleClick, mouseLocation: tripleClickPoint)
            )
        }

        // Give tripleClickTask a chance to start; it must NOT snapshot the dirty clipboard yet
        await Task.yield()
        await Task.yield()
        #expect(snapshotsTaken.count == 1)

        // Resume double-click's sleep so it observes cancellation and restores originalSnapshot
        env.resumeAllPendingSleeps()

        await doubleClickTask.value
        await tripleClickTask.value

        // Both captures snapshotted the true original user clipboard, never the intermediate "double" text
        #expect(snapshotsTaken == [originalSnapshot, originalSnapshot])
        #expect(base.currentPasteboardSnapshot == originalSnapshot)
        #expect(base.restoredPasteboards.count == 2)
        for restoration in base.restoredPasteboards {
            #expect(restoration.snapshot == originalSnapshot)
            #expect(restoration.transientAndConcealed == true)
        }
        // Only the latest triple-click selection is displayed
        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Full paragraph selected by triple-click", sourceApp: base.frontmostApp),
            .point(tripleClickPoint)
        ))
    }

    @MainActor
    @Test("Dismissal, outsideClick, keyPress, pause, or exclusion during in-flight capture prevents ghost badge and restores clipboard")
    func dismissalDuringInFlightCapturePreventsGhostBadgeAndRestoresClipboard() async throws {
        enum Interruption: CustomStringConvertible {
            case directDismiss
            case outsideClick
            case keyPress
            case pause
            case excludeFrontmostApp

            var description: String {
                switch self {
                case .directDismiss: "dismiss()"
                case .outsideClick: ".outsideClick"
                case .keyPress: ".keyPress"
                case .pause: "togglePause()"
                case .excludeFrontmostApp: "toggleExclusionForLastExternalApp()"
                }
            }
        }

        for interruption in [
            Interruption.directDismiss,
            .outsideClick,
            .keyPress,
            .pause,
            .excludeFrontmostApp,
        ] {
            let base = FakeDesktopEnvironment()
            base.accessibilitySelection = nil
            let originalSnapshot = PasteboardSnapshot(items: [
                PasteboardItemSnapshot(dataByType: [
                    "public.utf8-plain-text": Data("keep user clipboard".utf8),
                ]),
            ])
            base.currentPasteboardSnapshot = originalSnapshot
            base.currentPasteboardPlainText = "keep user clipboard"
            base.currentPasteboardChangeCount = 20

            let env = ControllableSleepDesktopEnvironment(wrapping: base)
            let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())

            let captureTask = Task { @MainActor in
                await coordinator.handleSelectionEvent(
                    SelectionEvent(trigger: .drag, mouseLocation: CGPoint(x: 220, y: 340))
                )
            }

            // Wait until capture is suspended inside poll sleep while coordinator.state is still .idle
            await env.waitForNextSleep()
            #expect(coordinator.state == .idle)

            // Target app finishes Cmd+C while capture is sleeping
            base.currentPasteboardChangeCount += 1
            base.currentPasteboardPlainText = "Stale ghost selection"
            base.currentPasteboardSnapshot = PasteboardSnapshot(items: [
                PasteboardItemSnapshot(dataByType: [
                    "public.utf8-plain-text": Data("Stale ghost selection".utf8),
                ]),
            ])

            // Trigger dismissal / suppression BEFORE sleep completes
            switch interruption {
            case .directDismiss:
                coordinator.dismiss()
            case .outsideClick:
                coordinator.handleDismissal(.outsideClick)
            case .keyPress:
                coordinator.handleDismissal(.keyPress)
            case .pause:
                coordinator.togglePause()
            case .excludeFrontmostApp:
                _ = coordinator.toggleExclusionForLastExternalApp()
            }

            env.resumeAllPendingSleeps()
            await captureTask.value

            #expect(
                coordinator.state == .idle,
                "Expected no ghost badge after \(interruption), got \(coordinator.state)"
            )
            let restoration = try #require(
                base.restoredPasteboards.first,
                "Expected original pasteboard restoration after \(interruption)"
            )
            #expect(restoration.snapshot == originalSnapshot)
            #expect(restoration.transientAndConcealed == true)
            #expect(base.currentPasteboardSnapshot == originalSnapshot)
        }
    }

    @MainActor
    @Test("Synchronously dismissing immediately after enqueueSelectionEvent prevents any capture or ghost badge")
    func synchronousDismissAfterEnqueuePreventsCapture() async {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(text: "Must never appear")
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())

        coordinator.enqueueSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 150, y: 250))
        )
        coordinator.dismiss()

        await Task.yield()
        await Task.yield()

        #expect(coordinator.state == .idle)
        #expect(env.readAccessibilitySelectionCallCount == 0)
        #expect(env.snapshotPasteboardCallCount == 0)
        #expect(env.simulateCopyCallCount == 0)
    }

    // MARK: - Slice 7: Non-Text File & Finder False-Positive Guards

    @MainActor
    @Test("Finder double-click or drag without AX text selection skips clipboard fallback completely while real AX text still captures")
    func finderDoubleClickSkipsClipboardFallbackWhileAXTextStillWorks() async {
        let env = FakeDesktopEnvironment()
        let finder = AppIdentity(bundleIdentifier: "com.apple.finder", localizedName: "Finder")
        env.frontmostApp = finder
        env.accessibilitySelection = nil
        env.currentPasteboardChangeCount = 10
        env.onSimulateCopy = { fake in
            fake.currentPasteboardChangeCount += 1
            fake.currentPasteboardPlainText = "Quarterly Report.pdf"
            fake.currentPasteboardSnapshot = PasteboardSnapshot(items: [
                PasteboardItemSnapshot(dataByType: [
                    "public.file-url": Data("file:///Users/test/Quarterly%20Report.pdf".utf8),
                    "NSFilenamesPboardType": Data("plist".utf8),
                    "public.utf8-plain-text": Data("Quarterly Report.pdf".utf8),
                ]),
            ])
        }

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())

        for trigger in [SelectionTriggerKind.doubleClick, .drag, .tripleClick] {
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: trigger, mouseLocation: CGPoint(x: 320, y: 440))
            )
            #expect(coordinator.state == .idle, "Expected Finder \(trigger) without AX text to stay idle")
        }

        // Must never inject Cmd+C or touch pasteboard when Finder has no AX text selection
        #expect(env.simulateCopyCallCount == 0)
        #expect(env.snapshotPasteboardCallCount == 0)

        // Genuine text selection in Finder (e.g., Search field or Get Info comments via AX) still works
        let axBounds = CGRect(x: 200, y: 600, width: 110, height: 18)
        env.accessibilitySelection = AccessibilitySelection(text: "Release Notes", bounds: axBounds)
        await coordinator.handleSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 250, y: 609))
        )
        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Release Notes", sourceApp: finder),
            AnchorRect(rect: axBounds)
        ))
        #expect(env.simulateCopyCallCount == 0)
    }

    @MainActor
    @Test("Clipboard fallback rejects file-reference pasteboards from any app, restores original pasteboard, and still accepts rich web text")
    func fileReferencePasteboardIsRejectedAndRestoredWhileRichWebTextPasses() async throws {
        let fileTypes = [
            "public.file-url",
            "NSFilenamesPboardType",
            "com.apple.pasteboard.promised-file-url",
            "com.apple.NSFilePromiseItemMetaData",
            "Apple files promise pasteboard type",
            "com.apple.finder.noderef",
            "com.apple.finder.node",
            "CorePasteboardFlavorType 0x6675726C",
        ]

        for fileType in fileTypes {
            let env = FakeDesktopEnvironment()
            env.frontmostApp = AppIdentity(bundleIdentifier: "com.apple.dt.Xcode", localizedName: "Xcode")
            env.accessibilitySelection = nil
            let originalSnapshot = PasteboardSnapshot(items: [
                PasteboardItemSnapshot(dataByType: [
                    "public.utf8-plain-text": Data("existing user clipboard".utf8),
                ]),
            ])
            env.currentPasteboardSnapshot = originalSnapshot
            env.currentPasteboardPlainText = "existing user clipboard"
            env.currentPasteboardChangeCount = 20

            env.onSimulateCopy = { fake in
                fake.currentPasteboardChangeCount += 1
                fake.currentPasteboardPlainText = "PoptransApp.swift"
                fake.currentPasteboardSnapshot = PasteboardSnapshot(items: [
                    PasteboardItemSnapshot(dataByType: [
                        fileType: Data("file:///tmp/PoptransApp.swift".utf8),
                        "public.utf8-plain-text": Data("PoptransApp.swift".utf8),
                    ]),
                ])
            }

            let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
            await coordinator.handleSelectionEvent(
                SelectionEvent(trigger: .doubleClick, mouseLocation: CGPoint(x: 180, y: 420))
            )

            #expect(coordinator.state == .idle, "Expected pasteboard carrying \(fileType) to be ignored")
            #expect(env.readPasteboardPlainTextCallCount == 0)
            let restoration = try #require(
                env.restoredPasteboards.first,
                "Expected original pasteboard restoration after rejecting \(fileType)"
            )
            #expect(restoration.snapshot == originalSnapshot)
            #expect(restoration.transientAndConcealed == true)
            #expect(env.currentPasteboardSnapshot == originalSnapshot)
        }

        // Rich web text with public.url + public.html + public.utf8-plain-text must still be accepted
        let webEnv = FakeDesktopEnvironment()
        webEnv.frontmostApp = AppIdentity(bundleIdentifier: "com.google.Chrome", localizedName: "Google Chrome")
        webEnv.accessibilitySelection = nil
        webEnv.currentPasteboardChangeCount = 5
        webEnv.onSimulateCopy = { fake in
            fake.currentPasteboardChangeCount += 1
            fake.currentPasteboardPlainText = "Documentation link text"
            fake.currentPasteboardSnapshot = PasteboardSnapshot(items: [
                PasteboardItemSnapshot(dataByType: [
                    "public.utf8-plain-text": Data("Documentation link text".utf8),
                    "public.html": Data("<a href=\"https://example.com\">Documentation link text</a>".utf8),
                    "public.url": Data("https://example.com".utf8),
                ]),
            ])
        }

        let webCoordinator = PoptransCoordinator(environment: webEnv, allowanceStore: .testConfirmed())
        let clickPoint = CGPoint(x: 400, y: 500)
        await webCoordinator.handleSelectionEvent(
            SelectionEvent(trigger: .drag, mouseLocation: clickPoint)
        )
        #expect(webCoordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Documentation link text", sourceApp: webEnv.frontmostApp),
            .point(clickPoint)
        ))
    }

    // MARK: - Slice 8: Double-Click Coalescing to Preserve Native Triple-Click Selection

    @MainActor
    @Test("Triple-click cancels deferred double-click before Cmd+C or AX runs, then captures the full line immediately")
    func tripleClickCancelsPendingDoubleClickWithoutInjectingCopy() async {
        let env = FakeDesktopEnvironment()
        env.frontmostApp = AppIdentity(bundleIdentifier: "com.google.Chrome", localizedName: "Google Chrome")
        env.accessibilitySelection = nil
        env.currentPasteboardChangeCount = 1
        env.onSimulateCopy = { fake in
            fake.currentPasteboardChangeCount += 1
            fake.currentPasteboardPlainText = "Entire selected line from triple click"
            fake.currentPasteboardSnapshot = PasteboardSnapshot(items: [
                PasteboardItemSnapshot(dataByType: [
                    "public.utf8-plain-text": Data("Entire selected line from triple click".utf8),
                ]),
            ])
        }

        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
        let clickPoint = CGPoint(x: 360, y: 480)

        // Click 2 up arrives -> must defer capture so Click 3 is never disrupted by synthetic Cmd+C
        coordinator.enqueueSelectionEvent(
            SelectionEvent(trigger: .doubleClick, mouseLocation: clickPoint)
        )
        await Task.yield()
        await Task.yield()

        #expect(coordinator.state == .idle)
        #expect(env.readAccessibilitySelectionCallCount == 0)
        #expect(env.simulateCopyCallCount == 0)
        #expect(env.activeTimers.count == 1)

        // Click 3 down arrives as outsideClick -> cancels the pending double-click timer
        coordinator.handleDismissal(.outsideClick)
        #expect(env.activeTimers.isEmpty)
        #expect(env.simulateCopyCallCount == 0)

        // Click 3 up arrives as tripleClick -> captures immediately with zero coalesce timer
        coordinator.enqueueSelectionEvent(
            SelectionEvent(trigger: .tripleClick, mouseLocation: clickPoint)
        )
        await Task.yield()
        await Task.yield()

        #expect(env.simulateCopyCallCount == 1)
        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Entire selected line from triple click", sourceApp: env.frontmostApp),
            .point(clickPoint)
        ))
    }

    @MainActor
    @Test("Standalone double-click captures once coalesce timer fires; interruptions cancel it; drag stays immediate")
    func standaloneDoubleClickCapturesAfterCoalesceAndInterruptionsCancelIt() async {
        let env = FakeDesktopEnvironment()
        env.accessibilitySelection = AccessibilitySelection(text: "Word")
        let coordinator = PoptransCoordinator(environment: env, allowanceStore: .testConfirmed())
        let point = CGPoint(x: 240, y: 360)

        // Standalone double-click waits for coalesce timer, then captures
        coordinator.enqueueSelectionEvent(SelectionEvent(trigger: .doubleClick, mouseLocation: point))
        await Task.yield()
        #expect(coordinator.state == .idle)
        #expect(env.readAccessibilitySelectionCallCount == 0)
        #expect(env.activeTimers.count == 1)
        #expect(env.activeTimers[0].delay == SelectionCaptureService.maxDoubleClickCoalesceDelay)

        env.fireAllActiveTimers()
        await Task.yield()
        await Task.yield()

        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Word", sourceApp: env.frontmostApp),
            .point(point)
        ))

        // Interruptions before coalesce timer fires cancel double-click capture completely
        let interruptions: [DismissalEvent] = [.outsideClick, .keyPress, .escapeKey, .scroll, .appSwitch]
        for event in interruptions {
            coordinator.dismiss()
            let beforeReads = env.readAccessibilitySelectionCallCount
            coordinator.enqueueSelectionEvent(SelectionEvent(trigger: .doubleClick, mouseLocation: point))
            #expect(env.activeTimers.count == 1)

            coordinator.handleDismissal(event)
            #expect(env.activeTimers.isEmpty, "Expected \(event) to cancel pending double-click timer")

            env.fireAllActiveTimers()
            await Task.yield()
            await Task.yield()
            #expect(coordinator.state == .idle)
            #expect(env.readAccessibilitySelectionCallCount == beforeReads)
        }

        // Drag selection bypasses double-click coalesce delay and captures immediately
        coordinator.dismiss()
        let beforeDragReads = env.readAccessibilitySelectionCallCount
        coordinator.enqueueSelectionEvent(SelectionEvent(trigger: .drag, mouseLocation: point))
        await Task.yield()
        await Task.yield()

        #expect(env.readAccessibilitySelectionCallCount == beforeDragReads + 1)
        #expect(coordinator.state == .badgeVisible(
            SelectionSnapshot(text: "Word", sourceApp: env.frontmostApp),
            .point(point)
        ))
    }

    @MainActor
    @Test("Double-click coalesce delay honors shorter macOS intervals, caps relaxed intervals at 350ms, and fires immediately when zero")
    func doubleClickCoalesceDelayRespectsAndCapsSystemInterval() async {
        let point = CGPoint(x: 200, y: 300)

        // Shorter system interval (0.20s) -> uses exact 0.20s
        let fastEnv = FakeDesktopEnvironment()
        fastEnv.currentDoubleClickInterval = 0.20
        fastEnv.accessibilitySelection = AccessibilitySelection(text: "Fast")
        let fastCoord = PoptransCoordinator(environment: fastEnv, allowanceStore: .testConfirmed())
        fastCoord.enqueueSelectionEvent(SelectionEvent(trigger: .doubleClick, mouseLocation: point))
        #expect(fastEnv.activeTimers.count == 1)
        #expect(fastEnv.activeTimers[0].delay == 0.20)

        // Relaxed system interval (1.40s) -> capped at maxDoubleClickCoalesceDelay (0.35s)
        let relaxedEnv = FakeDesktopEnvironment()
        relaxedEnv.currentDoubleClickInterval = 1.40
        relaxedEnv.accessibilitySelection = AccessibilitySelection(text: "Relaxed")
        let relaxedCoord = PoptransCoordinator(environment: relaxedEnv, allowanceStore: .testConfirmed())
        relaxedCoord.enqueueSelectionEvent(SelectionEvent(trigger: .doubleClick, mouseLocation: point))
        #expect(relaxedEnv.activeTimers.count == 1)
        #expect(relaxedEnv.activeTimers[0].delay == SelectionCaptureService.maxDoubleClickCoalesceDelay)

        // Zero / non-positive interval -> captures immediately with no coalesce timer
        let zeroEnv = FakeDesktopEnvironment()
        zeroEnv.currentDoubleClickInterval = 0
        zeroEnv.accessibilitySelection = AccessibilitySelection(text: "Immediate")
        let zeroCoord = PoptransCoordinator(environment: zeroEnv, allowanceStore: .testConfirmed())
        zeroCoord.enqueueSelectionEvent(SelectionEvent(trigger: .doubleClick, mouseLocation: point))
        await Task.yield()
        await Task.yield()
        #expect(zeroCoord.state == .badgeVisible(
            SelectionSnapshot(text: "Immediate", sourceApp: zeroEnv.frontmostApp),
            .point(point)
        ))
    }
}

/// Deterministic `DesktopEnvironment` wrapper that pauses `sleep(milliseconds:)` on a continuation
/// so tests can interleave concurrent selection events or dismissals mid-capture with zero timing flakiness.
@MainActor
private final class ControllableSleepDesktopEnvironment: DesktopEnvironment {
    private let base: FakeDesktopEnvironment
    private var sleepContinuations: [CheckedContinuation<Void, Never>] = []
    private var sleepArrivalWaiter: CheckedContinuation<Void, Never>?
    private var sleepArrivedBeforeWait = false

    var onSnapshotPasteboard: (@MainActor (PasteboardSnapshot) -> Void)?

    init(wrapping base: FakeDesktopEnvironment) {
        self.base = base
    }

    func waitForNextSleep() async {
        if sleepArrivedBeforeWait {
            sleepArrivedBeforeWait = false
            return
        }
        await withCheckedContinuation { continuation in
            sleepArrivalWaiter = continuation
        }
    }

    func resumeAllPendingSleeps() {
        let pending = sleepContinuations
        sleepContinuations.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }

    func isAccessibilityTrusted() -> Bool { base.isAccessibilityTrusted() }
    func isInputMonitoringTrusted() -> Bool { base.isInputMonitoringTrusted() }
    func openInputMonitoringSettings() { base.openInputMonitoringSettings() }
    func openAccessibilitySettings() { base.openAccessibilitySettings() }
    func readAccessibilitySelection() -> AccessibilitySelection? { base.readAccessibilitySelection() }
    func pasteboardChangeCount() -> Int { base.pasteboardChangeCount() }
    func snapshotPasteboard() -> PasteboardSnapshot {
        let snapshot = base.snapshotPasteboard()
        onSnapshotPasteboard?(snapshot)
        return snapshot
    }
    func simulateCopyKeystroke() { base.simulateCopyKeystroke() }
    func pasteboardTypes() -> Set<String> { base.pasteboardTypes() }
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
    func doubleClickInterval() -> TimeInterval { base.doubleClickInterval() }
    func scheduleTimer(after seconds: TimeInterval, action: @escaping @MainActor () -> Void) -> AnyObject {
        base.scheduleTimer(after: seconds, action: action)
    }
    func cancelTimer(_ token: AnyObject) { base.cancelTimer(token) }
    func sleep(milliseconds: UInt64) async {
        await base.sleep(milliseconds: milliseconds)
        await withCheckedContinuation { continuation in
            sleepContinuations.append(continuation)
            if let waiter = sleepArrivalWaiter {
                sleepArrivalWaiter = nil
                waiter.resume()
            } else {
                sleepArrivedBeforeWait = true
            }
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
    func isInputMonitoringTrusted() -> Bool { base.isInputMonitoringTrusted() }
    func openInputMonitoringSettings() { base.openInputMonitoringSettings() }
    func openAccessibilitySettings() { base.openAccessibilitySettings() }
    func readAccessibilitySelection() -> AccessibilitySelection? { base.readAccessibilitySelection() }
    func pasteboardChangeCount() -> Int { base.pasteboardChangeCount() }
    func snapshotPasteboard() -> PasteboardSnapshot { base.snapshotPasteboard() }
    func simulateCopyKeystroke() { base.simulateCopyKeystroke() }
    func pasteboardTypes() -> Set<String> { base.pasteboardTypes() }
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
    func doubleClickInterval() -> TimeInterval { base.doubleClickInterval() }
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
