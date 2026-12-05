import Foundation

/// Governs Dismissal Events and idle timers for Trigger Badge and Translation Card.
/// - `.badgeVisible` dismisses immediately on any Dismissal Event and auto-dismisses after `3.5s` of inactivity.
/// - `.loading`, `.translated`, and `.error` cancel the idle timer and dismiss only on `.outsideClick` or `.escapeKey`.
@MainActor
public final class DismissalPolicy {
    public static let badgeIdleTimeout: TimeInterval = 3.5

    private var activeTimerToken: AnyObject?
    private var timerGeneration: UInt64 = 0

    public init() {}

    public func handleStateChange(
        to state: PresentationState,
        environment: any DesktopEnvironment,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        cancelPendingTimer(environment: environment)

        guard case .badgeVisible = state else { return }
        let generation = timerGeneration
        activeTimerToken = environment.scheduleTimer(after: Self.badgeIdleTimeout) { [weak self] in
            guard let self, self.timerGeneration == generation else { return }
            self.activeTimerToken = nil
            onDismiss()
        }
    }

    public func shouldDismiss(state: PresentationState, on event: DismissalEvent) -> Bool {
        switch state {
        case .idle:
            return false
        case .badgeVisible:
            return true
        case .loading, .translated, .error:
            switch event {
            case .outsideClick, .escapeKey:
                return true
            case .keyPress, .scroll, .appSwitch, .idleTimeout:
                return false
            }
        }
    }

    public func cancelPendingTimer(environment: any DesktopEnvironment) {
        timerGeneration &+= 1
        if let token = activeTimerToken {
            environment.cancelTimer(token)
            activeTimerToken = nil
        }
    }
}
