import Foundation

/// Session-only in-memory Translation Cache (`GLOSSARY.md`: Translation Cache).
/// - `#2` baseline: no-op cache (always misses so requests flow to Google Cloud Translation v2).
/// - `#5` implements 100-entry LRU cache keyed by `(normalizedSourceText, TranslationDirection)` with zero disk I/O.
@MainActor
public final class TranslationCache {
    public let capacity: Int

    public init(capacity: Int = 100) {
        self.capacity = capacity
    }

    public var count: Int { 0 }

    public func get(sourceText: String, direction: TranslationDirection) -> TranslationResult? {
        nil
    }

    public func set(_ result: TranslationResult) {}

    public func removeAll() {}
}
