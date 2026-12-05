import Foundation

/// Manages the application-level Exclusion List (ADR 0002), pause toggle, and last active external app.
/// - `#2` baseline: suppresses capture when paused or when Poptrans itself is frontmost.
/// - `#6` wires default terminal seeding, `UserDefaults` persistence via `DesktopEnvironment`, and menu-bar toggling.
@MainActor
public final class ExclusionListStore {
    public static let defaultExcludedBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "com.github.wez.wezterm",
    ]

    public var isPaused: Bool = false
    public private(set) var excludedBundleIDs: Set<String> = []
    public private(set) var lastExternalApp: AppIdentity?

    public init() {}

    public func load(from environment: any DesktopEnvironment) {
        if let saved = environment.loadExcludedBundleIDs() {
            excludedBundleIDs = saved
        }
    }

    public func recordActiveApp(_ app: AppIdentity?, ownBundleID: String) {
        guard let app, app.bundleIdentifier != ownBundleID else { return }
        lastExternalApp = app
    }

    public func shouldSuppress(app: AppIdentity?, ownBundleID: String) -> Bool {
        if isPaused { return true }
        if let bundleID = app?.bundleIdentifier, bundleID == ownBundleID {
            return true
        }
        return false
    }

    public func isExcluded(bundleID: String) -> Bool {
        excludedBundleIDs.contains(bundleID)
    }

    public func togglePause() {
        isPaused.toggle()
    }

    public func toggleExclusion(for bundleID: String, environment: any DesktopEnvironment) {
        if excludedBundleIDs.contains(bundleID) {
            excludedBundleIDs.remove(bundleID)
        } else {
            excludedBundleIDs.insert(bundleID)
        }
        environment.saveExcludedBundleIDs(excludedBundleIDs)
    }
}
