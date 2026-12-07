import AppKit
import PoptransCore

@MainActor
final class PoptransAppDelegate: NSObject, NSApplicationDelegate {
    private var environment: LiveDesktopEnvironment?
    private var coordinator: PoptransCoordinator?
    private var panelController: FloatingPanelController?
    private var eventMonitor: EventMonitor?
    private var menuBarController: MenuBarController?
    private var workspaceActivationObserver: NSObjectProtocol?
    private var allowanceRefreshTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = Self.makeMainMenu()

        let env = LiveDesktopEnvironment()
        let localEngine: any LocalTranslationEngine
        if #available(macOS 15, *) {
            localEngine = AppleTranslationEngine()
        } else {
            localEngine = UnavailableLocalEngine()
        }
        let coord = PoptransCoordinator(environment: env, localEngine: localEngine)
        allowanceRefreshTask = Task { @MainActor [weak coord] in
            while !Task.isCancelled {
                coord?.allowanceStore.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        let panel = FloatingPanelController(coordinator: coord, localEngine: localEngine)

        coord.onStateChange = { [weak panel] state in
            panel?.update(for: state)
        }

        let monitor = EventMonitor(
            onSelectionEvent: { [weak coord] event in
                coord?.enqueueSelectionEvent(event)
            },
            onDismissalEvent: { [weak coord] dismissal in
                coord?.handleDismissal(dismissal)
            },
            isPointInsideOwnWindows: { [weak panel] cocoaPoint in
                panel?.containsScreenPoint(cocoaPoint) ?? false
            }
        )
        monitor.start()

        let menuBar = MenuBarController(coordinator: coord) { [weak monitor] in
            monitor?.restartIfNeededForAccessibility()
        }
        panel.onOpenSettings = { [weak menuBar] in menuBar?.openSettings() }
        startObservingActiveApplication(coordinator: coord, menuBar: menuBar, eventMonitor: monitor)

        self.environment = env
        self.coordinator = coord
        self.panelController = panel
        self.eventMonitor = monitor
        self.menuBarController = menuBar

        Task { @MainActor in
            await coord.refreshLocalReadiness()
            coord.allowanceStore.refresh()
            if coord.shouldShowOnboardingOnLaunch() {
                menuBar.openSettings()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        eventMonitor?.stop()
        allowanceRefreshTask?.cancel()
        if let observer = workspaceActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceActivationObserver = nil
        }
    }

    private func startObservingActiveApplication(
        coordinator: PoptransCoordinator,
        menuBar: MenuBarController,
        eventMonitor: EventMonitor
    ) {
        workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak coordinator, weak menuBar, weak eventMonitor] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let identity = app.flatMap { runningApp -> AppIdentity? in
                guard let bundleID = runningApp.bundleIdentifier else { return nil }
                return AppIdentity(
                    bundleIdentifier: bundleID,
                    localizedName: runningApp.localizedName ?? bundleID
                )
            }
            MainActor.assumeIsolated {
                eventMonitor?.restartIfNeededForAccessibility()
                coordinator?.handleActiveApplicationChanged(identity)
                menuBar?.refreshAppearance()
            }
        }
    }

    /// Installs a minimal standard Edit main menu so `⌘C`/`⌘V`/`⌘X`/`⌘A`/`⌘Z`/`⇧⌘Z` work
    /// reliably in `LSUIElement` accessory mode (Translation Card partial copy and Settings input).
    private static func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        appMenuItem.submenu = NSMenu(title: "Poptrans")
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(
            withTitle: "Undo",
            action: Selector(("undo:")),
            keyEquivalent: "z"
        )
        let redoItem = NSMenuItem(
            title: "Redo",
            action: Selector(("redo:")),
            keyEquivalent: "z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        return mainMenu
    }
}

@main
struct PoptransAppMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = PoptransAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
