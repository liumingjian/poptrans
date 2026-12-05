import AppKit
import PoptransCore
import SwiftUI

/// Menu bar status item hosting the Logo 2 `16×16` template mark.
/// - `#2` baseline: minimal runnable controls (`设置…`, `退出 Poptrans`).
/// - `#6` expands this to the full strict 5-item menu bar and auto-onboarding flow.
@MainActor
final class MenuBarController: NSObject {
    private let coordinator: PoptransCoordinator
    private let statusItem: NSStatusItem
    private var settingsWindow: NSWindow?

    init(coordinator: PoptransCoordinator) {
        self.coordinator = coordinator
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureStatusItem()
    }

    func openSettings() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Poptrans 设置"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: SettingsView(environment: coordinator.environment))
        self.settingsWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func configureStatusItem() {
        if let button = statusItem.button {
            button.image = LogoArtwork.makeMenuBarTemplateIcon(dimmed: coordinator.exclusionStore.isPaused)
            button.toolTip = "Poptrans"
        }

        let menu = NSMenu()

        let settingsItem = NSMenuItem(
            title: "设置…",
            action: #selector(handleOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 Poptrans",
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func handleOpenSettings() {
        openSettings()
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }
}
