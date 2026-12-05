import Foundation

/// Governs Dismissal Events and idle timers for Trigger Badge and Translation Card.
/// - `#2` baseline: dismisses any active state on `.outsideClick` or `.escapeKey`.
/// - `#4` extends `handleStateChange` / `shouldDismiss` with the 3.5s idle timer and keypress/scroll/app-switch dismissal for `.badgeVisible`.
@MainActor
public final class DismissalPolicy {
    public static let badgeIdleTimeout: TimeInterval = 3.5

    private var activeTimerToken: AnyObject?

    public init() {}

    public func handleStateChange(
        to state: PresentationState,
        environment: any DesktopEnvironment,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        cancelPendingTimer(environment: environment)
        _ = state
        _ = onDismiss
    }

    public func shouldDismiss(state: PresentationState, on event: DismissalEvent) -> Bool {
        guard state != .idle else { return false }
        switch event {
        case .outsideClick, .escapeKey:
            return true
        case .keyPress, .scroll, .appSwitch, .idleTimeout:
            return false
        }
    }

    public func cancelPendingTimer(environment: any DesktopEnvironment) {
        if let token = activeTimerToken {
            environment.cancelTimer(token)
            activeTimerToken = nil
        }
    }
}
