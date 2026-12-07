import CoreGraphics
import Foundation
import PoptransCore

/// Deterministic Seam 1 test double for `DesktopEnvironment`.
/// Shared across `#2`–`#6` test suites.
@MainActor
public final class FakeDesktopEnvironment: DesktopEnvironment {
    public final class TimerRecord {
        public let delay: TimeInterval
        public let action: @MainActor () -> Void
        public var isCancelled = false

        init(delay: TimeInterval, action: @escaping @MainActor () -> Void) {
            self.delay = delay
            self.action = action
        }
    }

    // MARK: - Configurable State

    public var accessibilityTrusted: Bool = true
    public var inputMonitoringTrusted: Bool = true
    public var accessibilitySelection: AccessibilitySelection?
    public var frontmostApp: AppIdentity? = AppIdentity(
        bundleIdentifier: "com.apple.Notes",
        localizedName: "Notes"
    )
    public var ownBundleID: String = "com.liumingjian.poptrans"
    public var visibleFrames: [CGRect] = [CGRect(x: 0, y: 0, width: 1440, height: 900)]

    public var currentPasteboardChangeCount: Int = 1
    public var currentPasteboardSnapshot: PasteboardSnapshot = .empty
    public var currentPasteboardPlainText: String?
    public var onSimulateCopy: (@MainActor (FakeDesktopEnvironment) -> Void)?

    public var storedAPIKey: String? = "test-api-key"
    public var apiKeyLoadError: Error?
    public var apiKeySaveError: Error?
    public var storedExcludedBundleIDs: Set<String>?
    public var launchAtLoginEnabled: Bool = false
    public var launchAtLoginSetError: Error?
    public var currentDoubleClickInterval: TimeInterval = 0.5

    // MARK: - Observable Boundary Effects

    public private(set) var openedAccessibilitySettingsCount = 0
    public private(set) var readAccessibilitySelectionCallCount = 0
    public private(set) var snapshotPasteboardCallCount = 0
    public private(set) var simulateCopyCallCount = 0
    public private(set) var readPasteboardPlainTextCallCount = 0
    public private(set) var restoredPasteboards: [(snapshot: PasteboardSnapshot, transientAndConcealed: Bool)] = []
    public private(set) var writtenPlainTexts: [String] = []
    public private(set) var sleepDurationsMs: [UInt64] = []
    public private(set) var scheduledTimers: [TimerRecord] = []

    public init() {}

    public var activeTimers: [TimerRecord] {
        scheduledTimers.filter { !$0.isCancelled }
    }

    public func fireAllActiveTimers() {
        let pending = activeTimers
        for timer in pending where !timer.isCancelled {
            timer.isCancelled = true
            timer.action()
        }
    }

    // MARK: - DesktopEnvironment

    public func isAccessibilityTrusted() -> Bool {
        accessibilityTrusted
    }

    public func isInputMonitoringTrusted() -> Bool {
        inputMonitoringTrusted
    }

    public func openInputMonitoringSettings() {}

    public func openAccessibilitySettings() {
        openedAccessibilitySettingsCount += 1
    }

    public func readAccessibilitySelection() -> AccessibilitySelection? {
        readAccessibilitySelectionCallCount += 1
        return accessibilitySelection
    }

    public func pasteboardChangeCount() -> Int {
        currentPasteboardChangeCount
    }

    public func snapshotPasteboard() -> PasteboardSnapshot {
        snapshotPasteboardCallCount += 1
        return currentPasteboardSnapshot
    }

    public func simulateCopyKeystroke() {
        simulateCopyCallCount += 1
        onSimulateCopy?(self)
    }

    public func pasteboardTypes() -> Set<String> {
        var types = Set<String>()
        for item in currentPasteboardSnapshot.items {
            types.formUnion(item.dataByType.keys)
        }
        return types
    }

    public func readPasteboardPlainText() -> String? {
        readPasteboardPlainTextCallCount += 1
        return currentPasteboardPlainText
    }

    public func restorePasteboard(_ snapshot: PasteboardSnapshot, transientAndConcealed: Bool) {
        restoredPasteboards.append((snapshot, transientAndConcealed))
        currentPasteboardSnapshot = snapshot
    }

    public func writePlainTextToPasteboard(_ text: String) {
        writtenPlainTexts.append(text)
        currentPasteboardPlainText = text
        currentPasteboardChangeCount += 1
    }

    public func frontmostApplication() -> AppIdentity? {
        frontmostApp
    }

    public func ownBundleIdentifier() -> String {
        ownBundleID
    }

    public func screenVisibleFrames() -> [CGRect] {
        visibleFrames
    }

    public func loadAPIKey() throws -> String? {
        if let apiKeyLoadError { throw apiKeyLoadError }
        return storedAPIKey
    }

    public func saveAPIKey(_ key: String) throws {
        if let apiKeySaveError { throw apiKeySaveError }
        storedAPIKey = key
    }

    public func deleteAPIKey() throws {
        storedAPIKey = nil
    }

    public func loadExcludedBundleIDs() -> Set<String>? {
        storedExcludedBundleIDs
    }

    public func saveExcludedBundleIDs(_ ids: Set<String>) {
        storedExcludedBundleIDs = ids
    }

    public func isLaunchAtLoginEnabled() -> Bool {
        launchAtLoginEnabled
    }

    public func setLaunchAtLoginEnabled(_ enabled: Bool) throws {
        if let launchAtLoginSetError { throw launchAtLoginSetError }
        launchAtLoginEnabled = enabled
    }

    public func doubleClickInterval() -> TimeInterval {
        currentDoubleClickInterval
    }

    public func scheduleTimer(after seconds: TimeInterval, action: @escaping @MainActor () -> Void) -> AnyObject {
        let record = TimerRecord(delay: seconds, action: action)
        scheduledTimers.append(record)
        return record
    }

    public func cancelTimer(_ token: AnyObject) {
        if let record = token as? TimerRecord {
            record.isCancelled = true
        }
    }

    public func sleep(milliseconds: UInt64) async {
        sleepDurationsMs.append(milliseconds)
    }
}
