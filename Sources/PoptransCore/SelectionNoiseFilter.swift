import Foundation

/// Normalizes and filters Selection noise before showing a Trigger Badge.
/// - `#2` baseline: trims surrounding whitespace/newlines and rejects empty strings.
/// - `#3` extends `normalizeAndValidate(_:)` with `< 2` meaningful chars, `> 5,000` chars, pure numbers, and pure HTTP(S) URLs.
public struct SelectionNoiseFilter: Sendable {
    public init() {}

    public func normalizeAndValidate(_ rawText: String) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
