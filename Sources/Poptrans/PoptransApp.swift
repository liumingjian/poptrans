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

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let env = LiveDesktopEnvironment()
        let coord = PoptransCoordinator(environment: env)
        let panel = FloatingPanelController(coordinator: coord)

        coord.onStateChange = { [weak panel] state in
            panel?.update(for: state)
        }

        let monitor = EventMonitor(
            onSelectionEvent: { [weak coord] event in
                Task { @MainActor in
                    await coord?.handleSelectionEvent(event)
                }
            },
            onDismissalEvent: { [weak coord] dismissal in
                coord?.handleDismissal(dismissal)
            },
            isPointInsideOwnWindows: { [weak panel] cocoaPoint in
                panel?.containsScreenPoint(cocoaPoint) ?? false
            }
        )
        monitor.start()

        let menuBar = MenuBarController(coordinator: coord)
        startObservingActiveApplication(coordinator: coord, menuBar: menuBar)

        self.environment = env
        self.coordinator = coord
        self.panelController = panel
        self.eventMonitor = monitor
        self.menuBarController = menuBar

        if coord.shouldShowOnboardingOnLaunch() {
            menuBar.openSettings()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        eventMonitor?.stop()
        if let observer = workspaceActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceActivationObserver = nil
        }
    }

    private func startObservingActiveApplication(
        coordinator: PoptransCoordinator,
        menuBar: MenuBarController
    ) {
        workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak coordinator, weak menuBar] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let identity = app.flatMap { runningApp -> AppIdentity? in
                guard let bundleID = runningApp.bundleIdentifier else { return nil }
                return AppIdentity(
                    bundleIdentifier: bundleID,
                    localizedName: runningApp.localizedName ?? bundleID
                )
            }
            MainActor.assumeIsolated {
                coordinator?.handleActiveApplicationChanged(identity)
                menuBar?.refreshAppearance()
            }
        }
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
