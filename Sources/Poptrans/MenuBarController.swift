import AppKit
import PoptransCore
import SwiftUI

/// Menu bar status item hosting the Logo 2 `16×16` monochrome template icon and the strict 5-item menu.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let coordinator: PoptransCoordinator
    private let onAccessibilityGranted: (@MainActor () -> Void)?
    private let statusItem: NSStatusItem
    private let menu: NSMenu

    private let pauseItem: NSMenuItem
    private let excludeAppItem: NSMenuItem
    private let launchAtLoginItem: NSMenuItem
    private let settingsItem: NSMenuItem
    private let quitItem: NSMenuItem

    private var settingsWindow: NSWindow?

    init(
        coordinator: PoptransCoordinator,
        onAccessibilityGranted: (@MainActor () -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.onAccessibilityGranted = onAccessibilityGranted
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.menu = NSMenu()
        self.pauseItem = NSMenuItem(title: "暂停 Poptrans", action: nil, keyEquivalent: "")
        self.excludeAppItem = NSMenuItem(title: "屏蔽当前应用", action: nil, keyEquivalent: "")
        self.launchAtLoginItem = NSMenuItem(title: "开机自动启动", action: nil, keyEquivalent: "")
        self.settingsItem = NSMenuItem(title: "设置…", action: nil, keyEquivalent: ",")
        self.quitItem = NSMenuItem(title: "退出 Poptrans", action: nil, keyEquivalent: "q")

        super.init()

        configureMenu()
        coordinator.exclusionStore.onChange = { [weak self] in
            self?.refreshAppearance()
        }
        refreshAppearance()
    }

    func openSettings() {
        Task { @MainActor in await coordinator.refreshLocalReadiness() }
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 680),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Poptrans 设置"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(
            rootView: SettingsView(
                coordinator: coordinator,
                onAccessibilityGranted: onAccessibilityGranted
            )
        )
        self.settingsWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func refreshAppearance() {
        if let button = statusItem.button {
            let dimmed = coordinator.isStatusIconDimmed
            button.image = LogoArtwork.makeMenuBarTemplateIcon(dimmed: dimmed)
            button.setAccessibilityLabel("Poptrans")
            button.toolTip = coordinator.exclusionStore.isPaused
                ? "Poptrans（已暂停）"
                : (dimmed ? "Poptrans（当前应用已屏蔽）" : "Poptrans")
        }
        refreshMenuItems()
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshAppearance()
    }

    // MARK: - Menu Construction (Strictly 5 Actionable Items)

    private func configureMenu() {
        menu.autoenablesItems = false
        menu.delegate = self

        pauseItem.target = self
        pauseItem.action = #selector(handleTogglePause)

        excludeAppItem.target = self
        excludeAppItem.action = #selector(handleToggleExcludeActiveApp)

        launchAtLoginItem.target = self
        launchAtLoginItem.action = #selector(handleToggleLaunchAtLogin)

        settingsItem.target = self
        settingsItem.action = #selector(handleOpenSettings)

        quitItem.target = self
        quitItem.action = #selector(handleQuit)

        menu.addItem(pauseItem)
        menu.addItem(excludeAppItem)
        menu.addItem(.separator())
        menu.addItem(launchAtLoginItem)
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func refreshMenuItems() {
        // 1. Pause / Resume global selection translation
        pauseItem.title = coordinator.exclusionStore.isPaused ? "恢复 Poptrans" : "暂停 Poptrans"
        pauseItem.isEnabled = true

        // 2. Dynamic Exclude / Re-enable for the most recently active non-Poptrans app
        let exclusionAction = coordinator.exclusionMenuAction()
        excludeAppItem.title = exclusionAction.menuTitle
        excludeAppItem.isEnabled = exclusionAction.isEnabled

        // 3. Launch at Login (SMAppService.mainApp)
        launchAtLoginItem.state = coordinator.environment.isLaunchAtLoginEnabled() ? .on : .off
        launchAtLoginItem.isEnabled = true

        // 4. Settings… & 5. Quit Poptrans
        settingsItem.isEnabled = true
        quitItem.isEnabled = true
    }

    // MARK: - Actions

    @objc private func handleTogglePause() {
        coordinator.togglePause()
        refreshAppearance()
    }

    @objc private func handleToggleExcludeActiveApp() {
        coordinator.toggleExclusionForLastExternalApp()
        refreshAppearance()
    }

    @objc private func handleToggleLaunchAtLogin() {
        do {
            _ = try coordinator.toggleLaunchAtLogin()
        } catch {
            NSLog("Poptrans: failed to toggle Launch at Login: %@", error.localizedDescription)
        }
        refreshAppearance()
    }

    @objc private func handleOpenSettings() {
        openSettings()
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }
}
