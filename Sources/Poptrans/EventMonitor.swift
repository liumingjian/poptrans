import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation
import PoptransCore

/// Monitors global mouse gestures (drag > 5px, double-click, triple-click) and dismissal inputs
/// (outside clicks and `Esc`), converting Quartz coordinates to Cocoa global coordinates at the boundary.
@MainActor
final class EventMonitor {
    private static let escapeKeyCode: UInt16 = 53

    private let onSelectionEvent: @MainActor (SelectionEvent) -> Void
    private let onDismissalEvent: @MainActor (DismissalEvent) -> Void
    private let isPointInsideOwnWindows: @MainActor (CGPoint) -> Bool

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var globalMonitorTokens: [Any] = []
    private var localMonitorToken: Any?
    private var workspaceObservers: [NSObjectProtocol] = []

    private var isRunning = false
    private var mouseDownLocation: CGPoint?
    private var mouseDownInsideOwnWindow = false

    init(
        onSelectionEvent: @escaping @MainActor (SelectionEvent) -> Void,
        onDismissalEvent: @escaping @MainActor (DismissalEvent) -> Void,
        isPointInsideOwnWindows: @escaping @MainActor (CGPoint) -> Bool
    ) {
        self.onSelectionEvent = onSelectionEvent
        self.onDismissalEvent = onDismissalEvent
        self.isPointInsideOwnWindows = isPointInsideOwnWindows
    }

    func start() {
        stop()
        isRunning = true

        if !installCGEventTap() {
            installNSEventGlobalFallback()
        }

        localMonitorToken = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == Self.escapeKeyCode {
                MainActor.assumeIsolated {
                    self?.onDismissalEvent(.escapeKey)
                }
            }
            return event
        }

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let appActivateObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedBundleID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .bundleIdentifier
            MainActor.assumeIsolated {
                guard activatedBundleID != Bundle.main.bundleIdentifier else { return }
                self?.onDismissalEvent(.appSwitch)
            }
        }
        let spaceChangeObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onDismissalEvent(.appSwitch)
            }
        }
        workspaceObservers = [appActivateObserver, spaceChangeObserver]
    }

    func stop() {
        isRunning = false
        mouseDownLocation = nil
        mouseDownInsideOwnWindow = false
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            eventTap = nil
        }
        for token in globalMonitorTokens {
            NSEvent.removeMonitor(token)
        }
        globalMonitorTokens.removeAll()
        if let local = localMonitorToken {
            NSEvent.removeMonitor(local)
            localMonitorToken = nil
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspaceCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
    }

    /// Upgrades from the `NSEvent` global monitor fallback to a full `CGEventTap` once
    /// macOS Accessibility permission is granted. Idempotent when already using `CGEventTap`.
    @discardableResult
    func restartIfNeededForAccessibility() -> Bool {
        guard isRunning, eventTap == nil, AXIsProcessTrusted() else {
            return false
        }
        start()
        return eventTap != nil
    }

    // MARK: - CGEventTap

    private func installCGEventTap() -> Bool {
        let mask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.scrollWheel.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, cgEvent, userInfo in
                guard let userInfo else {
                    return Unmanaged.passUnretained(cgEvent)
                }
                let monitor = Unmanaged<EventMonitor>.fromOpaque(userInfo).takeUnretainedValue()

                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    DispatchQueue.main.async {
                        if let activeTap = monitor.eventTap {
                            CGEvent.tapEnable(tap: activeTap, enable: true)
                        }
                    }
                    return Unmanaged.passUnretained(cgEvent)
                }

                if type == .keyDown,
                   cgEvent.getIntegerValueField(.eventSourceUserData) == LiveDesktopEnvironment.syntheticCopyEventMarker
                {
                    return Unmanaged.passUnretained(cgEvent)
                }

                let location = cgEvent.location
                let clickState = Int(cgEvent.getIntegerValueField(.mouseEventClickState))
                let keyCode = UInt16(cgEvent.getIntegerValueField(.keyboardEventKeycode))

                DispatchQueue.main.async {
                    monitor.handleQuartzEvent(
                        type: type,
                        quartzLocation: location,
                        clickState: clickState,
                        keyCode: keyCode
                    )
                }
                return Unmanaged.passUnretained(cgEvent)
            },
            userInfo: userInfo
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    private func installNSEventGlobalFallback() {
        let mouseToken = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown]
        ) { [weak self] event in
            let cocoaLocation = NSEvent.mouseLocation
            let clickCount = event.clickCount
            let eventType = event.type
            MainActor.assumeIsolated {
                self?.handleCocoaMouseEvent(type: eventType, cocoaLocation: cocoaLocation, clickCount: clickCount)
            }
        }
        if let mouseToken {
            globalMonitorTokens.append(mouseToken)
        }

        let keyToken = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == LiveDesktopEnvironment.syntheticCopyEventMarker {
                return
            }
            let keyCode = event.keyCode
            MainActor.assumeIsolated {
                self?.handleKeyDown(keyCode: keyCode)
            }
        }
        if let keyToken {
            globalMonitorTokens.append(keyToken)
        }

        let scrollToken = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onDismissalEvent(.scroll)
            }
        }
        if let scrollToken {
            globalMonitorTokens.append(scrollToken)
        }
    }

    // MARK: - Event Processing

    private func handleQuartzEvent(
        type: CGEventType,
        quartzLocation: CGPoint,
        clickState: Int,
        keyCode: UInt16
    ) {
        switch type {
        case .leftMouseDown:
            let cocoaPoint = LiveDesktopEnvironment.quartzPointToCocoa(quartzLocation)
            handleLeftMouseDown(at: cocoaPoint)
        case .leftMouseUp:
            let cocoaPoint = LiveDesktopEnvironment.quartzPointToCocoa(quartzLocation)
            handleLeftMouseUp(at: cocoaPoint, clickCount: clickState)
        case .rightMouseDown:
            let cocoaPoint = LiveDesktopEnvironment.quartzPointToCocoa(quartzLocation)
            if !isPointInsideOwnWindows(cocoaPoint) {
                onDismissalEvent(.outsideClick)
            }
        case .keyDown:
            handleKeyDown(keyCode: keyCode)
        case .scrollWheel:
            onDismissalEvent(.scroll)
        default:
            break
        }
    }

    private func handleCocoaMouseEvent(type: NSEvent.EventType, cocoaLocation: CGPoint, clickCount: Int) {
        switch type {
        case .leftMouseDown:
            handleLeftMouseDown(at: cocoaLocation)
        case .leftMouseUp:
            handleLeftMouseUp(at: cocoaLocation, clickCount: clickCount)
        case .rightMouseDown:
            if !isPointInsideOwnWindows(cocoaLocation) {
                onDismissalEvent(.outsideClick)
            }
        default:
            break
        }
    }

    private func handleLeftMouseDown(at cocoaPoint: CGPoint) {
        let insideOwn = isPointInsideOwnWindows(cocoaPoint)
        mouseDownLocation = cocoaPoint
        mouseDownInsideOwnWindow = insideOwn
        if !insideOwn {
            onDismissalEvent(.outsideClick)
        }
    }

    private func handleLeftMouseUp(at cocoaPoint: CGPoint, clickCount: Int) {
        let downPoint = mouseDownLocation
        let startedInsideOwn = mouseDownInsideOwnWindow
        mouseDownLocation = nil
        mouseDownInsideOwnWindow = false

        let isFromOwn = startedInsideOwn || isPointInsideOwnWindows(cocoaPoint)

        let trigger = SelectionCaptureService.classifyMouseUp(
            downLocation: downPoint,
            upLocation: cocoaPoint,
            clickCount: clickCount
        )

        guard let trigger else { return }
        onSelectionEvent(
            SelectionEvent(
                trigger: trigger,
                mouseLocation: cocoaPoint,
                isFromOwnWindow: isFromOwn
            )
        )
    }

    private func handleKeyDown(keyCode: UInt16) {
        if keyCode == Self.escapeKeyCode {
            onDismissalEvent(.escapeKey)
        } else {
            onDismissalEvent(.keyPress)
        }
    }
}
