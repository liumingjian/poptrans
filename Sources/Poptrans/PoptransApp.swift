import AppKit
import PoptransCore

@MainActor
final class PoptransAppDelegate: NSObject, NSApplicationDelegate {
    private var environment: LiveDesktopEnvironment?
    private var coordinator: PoptransCoordinator?
    private var panelController: FloatingPanelController?
    private var eventMonitor: EventMonitor?
    private var menuBarController: MenuBarController?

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

        self.environment = env
        self.coordinator = coord
        self.panelController = panel
        self.eventMonitor = monitor
        self.menuBarController = menuBar
    }

    func applicationWillTerminate(_ notification: Notification) {
        eventMonitor?.stop()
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
