import CoreGraphics
import Foundation

/// Captures a Selection from the active desktop application.
/// - `#2` baseline: reads via macOS Accessibility (`AXSelectedText`) only without touching the pasteboard.
/// - `#3` extends `capture(event:environment:)` with mouse-up transient clipboard fallback (ADR 0001).
@MainActor
public struct SelectionCaptureService {
    public init() {}

    public func capture(
        event: SelectionEvent,
        environment: any DesktopEnvironment
    ) async -> (text: String, anchor: AnchorRect)? {
        guard let axSelection = environment.readAccessibilitySelection() else {
            return nil
        }
        let anchor = axSelection.bounds.map { AnchorRect(rect: $0) } ?? .point(event.mouseLocation)
        return (axSelection.text, anchor)
    }
}
