import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation
import PoptransCore
import Security
import ServiceManagement

/// Production Seam 1 adapter implementing `DesktopEnvironment` against real macOS services.
@MainActor
final class LiveDesktopEnvironment: DesktopEnvironment {
    private static let keychainService = "com.liumingjian.poptrans"
    private static let keychainAccount = "google-translation-api-key"

    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    static let syntheticCopyEventMarker: Int64 = 0x504F_5054 // "POPT"

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    // MARK: - Accessibility & Selection Capture

    func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    func isInputMonitoringTrusted() -> Bool {
        CGPreflightListenEventAccess()
    }

    func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func readAccessibilitySelection() -> AccessibilitySelection? {
        guard AXIsProcessTrusted() else { return nil }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        guard focusStatus == .success, let focusedRef else { return nil }
        let focusedElement = focusedRef as! AXUIElement

        var selectedTextRef: CFTypeRef?
        let textStatus = AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextAttribute as CFString,
            &selectedTextRef
        )
        guard textStatus == .success,
              let selectedText = selectedTextRef as? String,
              !selectedText.isEmpty
        else {
            return nil
        }

        let cocoaBounds = readAccessibilitySelectionBounds(from: focusedElement)
        return AccessibilitySelection(text: selectedText, bounds: cocoaBounds)
    }

    func pasteboardChangeCount() -> Int {
        NSPasteboard.general.changeCount
    }

    func snapshotPasteboard() -> PasteboardSnapshot {
        let pasteboard = NSPasteboard.general
        guard let pbItems = pasteboard.pasteboardItems, !pbItems.isEmpty else {
            return .empty
        }
        let items: [PasteboardItemSnapshot] = pbItems.compactMap { item in
            var map: [String: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    map[type.rawValue] = data
                }
            }
            return map.isEmpty ? nil : PasteboardItemSnapshot(dataByType: map)
        }
        return PasteboardSnapshot(items: items)
    }

    func simulateCopyKeystroke() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let keyCodeC: CGKeyCode = 8 // kVK_ANSI_C
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCodeC, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCodeC, keyDown: false)
        else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.setIntegerValueField(.eventSourceUserData, value: Self.syntheticCopyEventMarker)
        keyUp.setIntegerValueField(.eventSourceUserData, value: Self.syntheticCopyEventMarker)
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    func pasteboardTypes() -> Set<String> {
        let pasteboard = NSPasteboard.general
        var types = Set<String>()
        if let topLevelTypes = pasteboard.types {
            for type in topLevelTypes {
                types.insert(type.rawValue)
            }
        }
        if let items = pasteboard.pasteboardItems {
            for item in items {
                for type in item.types {
                    types.insert(type.rawValue)
                }
            }
        }
        return types
    }

    func readPasteboardPlainText() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    func restorePasteboard(_ snapshot: PasteboardSnapshot, transientAndConcealed: Bool) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        var objects: [NSPasteboardItem] = []
        for itemSnapshot in snapshot.items {
            let item = NSPasteboardItem()
            for (rawType, data) in itemSnapshot.dataByType {
                item.setData(data, forType: NSPasteboard.PasteboardType(rawType))
            }
            if transientAndConcealed {
                item.setData(Data(), forType: Self.transientType)
                item.setData(Data(), forType: Self.concealedType)
            }
            objects.append(item)
        }

        if objects.isEmpty {
            if transientAndConcealed {
                let markerItem = NSPasteboardItem()
                markerItem.setData(Data(), forType: Self.transientType)
                markerItem.setData(Data(), forType: Self.concealedType)
                pasteboard.writeObjects([markerItem])
            }
        } else {
            pasteboard.writeObjects(objects)
        }
    }

    func writePlainTextToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: - Active App & Screens

    func frontmostApplication() -> AppIdentity? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundleID = app.bundleIdentifier
        else {
            return nil
        }
        return AppIdentity(
            bundleIdentifier: bundleID,
            localizedName: app.localizedName ?? bundleID
        )
    }

    func ownBundleIdentifier() -> String {
        Bundle.main.bundleIdentifier ?? "com.liumingjian.poptrans"
    }

    func screenVisibleFrames() -> [CGRect] {
        NSScreen.screens.map(\.visibleFrame)
    }

    // MARK: - Secrets, Preferences & Launch at Login

    func loadAPIKey() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8)
        else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return key
    }

    func saveAPIKey(_ key: String) throws {
        let data = Data(key.utf8)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus != errSecSuccess {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(addStatus))
            }
            return
        }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(updateStatus))
    }

    func deleteAPIKey() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    func loadExcludedBundleIDs() -> Set<String>? {
        ExclusionListStore.loadPersistedBundleIDs(from: userDefaults)
    }

    func saveExcludedBundleIDs(_ ids: Set<String>) {
        ExclusionListStore.savePersistedBundleIDs(ids, to: userDefaults)
    }

    func isLaunchAtLoginEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLoginEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    // MARK: - Timers & Sleep

    func doubleClickInterval() -> TimeInterval {
        NSEvent.doubleClickInterval
    }

    func scheduleTimer(after seconds: TimeInterval, action: @escaping @MainActor () -> Void) -> AnyObject {
        Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            MainActor.assumeIsolated {
                action()
            }
        }
    }

    func cancelTimer(_ token: AnyObject) {
        (token as? Timer)?.invalidate()
    }

    func sleep(milliseconds: UInt64) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    // MARK: - Coordinate Conversion (Quartz -> Cocoa)

    static func quartzPointToCocoa(_ cgPoint: CGPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: cgPoint.x, y: primaryHeight - cgPoint.y)
    }

    static func quartzRectToCocoa(_ cgRect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(
            x: cgRect.origin.x,
            y: primaryHeight - cgRect.origin.y - cgRect.height,
            width: cgRect.width,
            height: cgRect.height
        )
    }

    private func readAccessibilitySelectionBounds(from element: AXUIElement) -> CGRect? {
        var rangeRef: CFTypeRef?
        let rangeStatus = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeRef
        )
        guard rangeStatus == .success, let rangeRef else { return nil }

        var boundsRef: CFTypeRef?
        let boundsStatus = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeRef,
            &boundsRef
        )
        guard boundsStatus == .success, let boundsRef else { return nil }
        let axValue = boundsRef as! AXValue
        guard AXValueGetType(axValue) == .cgRect else { return nil }

        var quartzRect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &quartzRect),
              quartzRect.width > 0 || quartzRect.height > 0
        else {
            return nil
        }

        return Self.quartzRectToCocoa(quartzRect)
    }
}
