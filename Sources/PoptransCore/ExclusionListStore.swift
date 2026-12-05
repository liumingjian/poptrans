import Foundation
import Observation

/// Dynamic menu-bar action targeting the most recently active non-Poptrans application.
public enum ExclusionMenuAction: Sendable, Equatable {
    case unavailable
    case exclude(AppIdentity)
    case unexclude(AppIdentity)

    public var menuTitle: String {
        switch self {
        case .unavailable:
            return "屏蔽当前应用"
        case let .exclude(app):
            return "屏蔽 \"\(app.localizedName)\""
        case let .unexclude(app):
            return "取消屏蔽 \"\(app.localizedName)\""
        }
    }

    public var isEnabled: Bool {
        if case .unavailable = self { return false }
        return true
    }
}

/// Manages the application-level Exclusion List (ADR 0002), pause toggle, and last active external app.
@Observable
@MainActor
public final class ExclusionListStore {
    public static let excludedBundleIDsDefaultsKey = "poptrans.excludedBundleIDs"
    public static let excludedBundleIDsInitializedDefaultsKey = "poptrans.excludedBundleIDs.initialized"

    public static let defaultExcludedBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "com.github.wez.wezterm",
    ]

    public static let defaultTerminalDisplayNames: [String: String] = [
        "com.apple.Terminal": "Terminal",
        "com.googlecode.iterm2": "iTerm2",
        "com.mitchellh.ghostty": "Ghostty",
        "dev.warp.Warp-Stable": "Warp",
        "net.kovidgoyal.kitty": "Kitty",
        "org.alacritty": "Alacritty",
        "com.github.wez.wezterm": "WezTerm",
    ]

    public static func loadPersistedBundleIDs(from userDefaults: UserDefaults) -> Set<String>? {
        let isInitialized = userDefaults.bool(forKey: excludedBundleIDsInitializedDefaultsKey)
        if let array = userDefaults.stringArray(forKey: excludedBundleIDsDefaultsKey) {
            return Set(array)
        }
        return isInitialized ? [] : nil
    }

    public static func savePersistedBundleIDs(_ ids: Set<String>, to userDefaults: UserDefaults) {
        userDefaults.set(Array(ids).sorted(), forKey: excludedBundleIDsDefaultsKey)
        userDefaults.set(true, forKey: excludedBundleIDsInitializedDefaultsKey)
    }

    public var isPaused: Bool = false {
        didSet {
            if isPaused != oldValue {
                onChange?()
            }
        }
    }

    public private(set) var excludedBundleIDs: Set<String> = []
    public private(set) var lastExternalApp: AppIdentity?
    @ObservationIgnored
    public var onChange: (@MainActor () -> Void)?

    private var observedAppNames: [String: String] = [:]

    public init() {}

    public var sortedExcludedBundleIDs: [String] {
        excludedBundleIDs.sorted()
    }

    public func displayName(for bundleID: String) -> String? {
        observedAppNames[bundleID] ?? Self.defaultTerminalDisplayNames[bundleID]
    }

    public func load(from environment: any DesktopEnvironment) {
        if let saved = environment.loadExcludedBundleIDs() {
            excludedBundleIDs = saved
        } else {
            excludedBundleIDs = Self.defaultExcludedBundleIDs
            environment.saveExcludedBundleIDs(excludedBundleIDs)
        }
        recordActiveApp(environment.frontmostApplication(), ownBundleID: environment.ownBundleIdentifier())
        onChange?()
    }

    public func recordActiveApp(_ app: AppIdentity?, ownBundleID: String) {
        guard let app, app.bundleIdentifier != ownBundleID else { return }
        observedAppNames[app.bundleIdentifier] = app.localizedName
        if lastExternalApp != app {
            lastExternalApp = app
            onChange?()
        }
    }

    public func shouldSuppress(app: AppIdentity?, ownBundleID: String) -> Bool {
        if isPaused { return true }
        guard let bundleID = app?.bundleIdentifier else { return false }
        if bundleID == ownBundleID {
            return true
        }
        return excludedBundleIDs.contains(bundleID)
    }

    public func isStatusIconDimmed(frontmostApp: AppIdentity?, ownBundleID: String) -> Bool {
        if isPaused { return true }
        let effectiveApp: AppIdentity?
        if let frontmostApp, frontmostApp.bundleIdentifier != ownBundleID {
            effectiveApp = frontmostApp
        } else {
            effectiveApp = lastExternalApp
        }
        guard let bundleID = effectiveApp?.bundleIdentifier else { return false }
        return excludedBundleIDs.contains(bundleID)
    }

    public func menuAction() -> ExclusionMenuAction {
        guard let app = lastExternalApp else { return .unavailable }
        return isExcluded(bundleID: app.bundleIdentifier) ? .unexclude(app) : .exclude(app)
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
        onChange?()
    }

    public func removeExclusion(bundleID: String, environment: any DesktopEnvironment) {
        guard excludedBundleIDs.remove(bundleID) != nil else { return }
        environment.saveExcludedBundleIDs(excludedBundleIDs)
        onChange?()
    }
}
