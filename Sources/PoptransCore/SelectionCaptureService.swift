import CoreGraphics
import Foundation

/// Captures a Selection from the active desktop application.
/// Prefers macOS Accessibility (`AXSelectedText`) with zero clipboard interaction, and falls back
/// to a mouse-up transient clipboard snapshot → simulated `⌘C` → changeCount verification →
/// immediate restoration tagged with `org.nspasteboard.TransientType` & `ConcealedType` (ADR 0001).
@MainActor
public struct SelectionCaptureService {
    public static let dragDistanceThreshold: CGFloat = 5.0
    public static let defaultCopyPollAttempts: Int = 8
    public static let defaultCopyPollIntervalMs: UInt64 = 15

    /// Upper bound for deferring `clickCount == 2` capture so a third click can land without
    /// synthetic `⌘C` injection or an early Trigger Badge interrupting native triple-click selection.
    public static let maxDoubleClickCoalesceDelay: TimeInterval = 0.35

    /// Computes how long to wait after a double-click mouse-up before starting Selection Capture.
    /// Honors shorter macOS double-click intervals while capping relaxed intervals (e.g. 1.4s) at 350ms.
    public static func doubleClickCoalesceDelay(systemInterval: TimeInterval) -> TimeInterval {
        guard systemInterval.isFinite, systemInterval > 0 else { return 0 }
        return min(systemInterval, maxDoubleClickCoalesceDelay)
    }

    /// Native AppKit file-manager apps whose items respond to `⌘C` by copying file references
    /// (putting the filename into plain text and flashing the Edit menu) while their real text
    /// controls (search field, Get Info, inline rename) already expose `AXSelectedText`.
    public static let clipboardFallbackExcludedBundleIDs: Set<String> = [
        "com.apple.finder",
    ]

    /// Pasteboard UTIs / legacy types representing filesystem items or file promises rather than text.
    /// macOS Finder, Open/Save sheets, and file navigators populate `public.utf8-plain-text` with the
    /// filename alongside these types, which must not be misidentified as a text Selection.
    public static let nonTextPasteboardTypes: Set<String> = [
        "public.file-url",
        "NSFilenamesPboardType",
        "com.apple.pasteboard.promised-file-url",
        "com.apple.pasteboard.promised-file-content-type",
        "com.apple.NSFilePromiseItemMetaData",
        "Apple files promise pasteboard type",
        "com.apple.finder.noderef",
        "com.apple.finder.node",
        "CorePasteboardFlavorType 0x6675726C",
    ]

    public static func isNonTextPasteboard(_ types: Set<String>) -> Bool {
        !types.isDisjoint(with: nonTextPasteboardTypes)
    }

    private let copyPollAttempts: Int
    private let copyPollIntervalMs: UInt64

    /// Classifies a left-mouse-up gesture into a `SelectionTriggerKind`.
    /// Only drag (> 5px), double-click, and triple-click qualify; single clicks and tiny drags are ignored.
    public static func classifyMouseUp(
        downLocation: CGPoint?,
        upLocation: CGPoint,
        clickCount: Int
    ) -> SelectionTriggerKind? {
        if let downLocation,
           hypot(upLocation.x - downLocation.x, upLocation.y - downLocation.y) > dragDistanceThreshold
        {
            return .drag
        }
        if clickCount >= 3 {
            return .tripleClick
        }
        if clickCount == 2 {
            return .doubleClick
        }
        return nil
    }

    public init(
        copyPollAttempts: Int = SelectionCaptureService.defaultCopyPollAttempts,
        copyPollIntervalMs: UInt64 = SelectionCaptureService.defaultCopyPollIntervalMs
    ) {
        self.copyPollAttempts = max(0, copyPollAttempts)
        self.copyPollIntervalMs = copyPollIntervalMs
    }

    public func capture(
        event: SelectionEvent,
        environment: any DesktopEnvironment
    ) async -> (text: String, anchor: AnchorRect)? {
        guard !Task.isCancelled else { return nil }

        if let axSelection = environment.readAccessibilitySelection(),
           !axSelection.text.isEmpty
        {
            let anchor = axSelection.bounds.map { AnchorRect(rect: $0) } ?? .point(event.mouseLocation)
            return (axSelection.text, anchor)
        }

        if let bundleID = environment.frontmostApplication()?.bundleIdentifier,
           Self.clipboardFallbackExcludedBundleIDs.contains(bundleID)
        {
            return nil
        }

        return await captureViaTransientClipboard(event: event, environment: environment)
    }

    private func captureViaTransientClipboard(
        event: SelectionEvent,
        environment: any DesktopEnvironment
    ) async -> (text: String, anchor: AnchorRect)? {
        let snapshot = environment.snapshotPasteboard()
        let beforeChangeCount = environment.pasteboardChangeCount()

        defer {
            if environment.pasteboardChangeCount() != beforeChangeCount {
                environment.restorePasteboard(snapshot, transientAndConcealed: true)
            }
        }

        environment.simulateCopyKeystroke()

        var didIncrement = environment.pasteboardChangeCount() > beforeChangeCount
        var attempt = 0
        while !didIncrement && attempt < copyPollAttempts {
            if Task.isCancelled {
                return nil
            }
            await environment.sleep(milliseconds: copyPollIntervalMs)
            attempt += 1
            didIncrement = environment.pasteboardChangeCount() > beforeChangeCount
        }

        guard !Task.isCancelled, didIncrement else {
            return nil
        }

        guard !Self.isNonTextPasteboard(environment.pasteboardTypes()) else {
            return nil
        }

        guard let text = environment.readPasteboardPlainText(), !text.isEmpty else {
            return nil
        }

        return (text, .point(event.mouseLocation))
    }
}
