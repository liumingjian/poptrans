import CoreGraphics
import Foundation

/// Seam 1: Abstraction over macOS desktop services (Accessibility, Pasteboard, Active App, Screens,
/// Keychain/Preferences, Launch at Login, and deterministic timers).
/// Frozen in #2 so #3–#6 can build against a stable OS boundary without touching this file.
@MainActor
public protocol DesktopEnvironment: AnyObject {
    // Accessibility & Selection Capture (#2, #3)
    func isAccessibilityTrusted() -> Bool
    func isInputMonitoringTrusted() -> Bool
    func openInputMonitoringSettings()
    func openAccessibilitySettings()
    func readAccessibilitySelection() -> AccessibilitySelection?
    func pasteboardChangeCount() -> Int
    func snapshotPasteboard() -> PasteboardSnapshot
    func simulateCopyKeystroke()
    func pasteboardTypes() -> Set<String>
    func readPasteboardPlainText() -> String?
    func restorePasteboard(_ snapshot: PasteboardSnapshot, transientAndConcealed: Bool)
    func writePlainTextToPasteboard(_ text: String)

    // Active App & Screens (#2, #4, #6)
    func frontmostApplication() -> AppIdentity?
    func ownBundleIdentifier() -> String
    func screenVisibleFrames() -> [CGRect]

    // Secrets, Preferences & Launch at Login (#2, #6)
    func loadAPIKey() throws -> String?
    func saveAPIKey(_ key: String) throws
    func deleteAPIKey() throws
    func loadExcludedBundleIDs() -> Set<String>?
    func saveExcludedBundleIDs(_ ids: Set<String>)
    func isLaunchAtLoginEnabled() -> Bool
    func setLaunchAtLoginEnabled(_ enabled: Bool) throws

    // Deterministic Timers (#3 copy poll, #4 3.5s dismissal)
    func doubleClickInterval() -> TimeInterval
    func scheduleTimer(after seconds: TimeInterval, action: @escaping @MainActor () -> Void) -> AnyObject
    func cancelTimer(_ token: AnyObject)
    func sleep(milliseconds: UInt64) async
}

public extension DesktopEnvironment {
    func pasteboardTypes() -> Set<String> { [] }
    func doubleClickInterval() -> TimeInterval { 0.5 }
}
