import Foundation

/// Session-only, strictly in-memory LRU Translation Cache (`GLOSSARY.md`: Translation Cache).
/// Keyed by `(normalizedSourceText, TranslationDirection)`, capped at `capacity` (default 100),
/// and never writes anything to disk.
@MainActor
public final class TranslationCache {
    private struct Key: Hashable {
        let sourceText: String
        let direction: TranslationDirection
    }

    private final class Node {
        let key: Key
        var value: TranslationResult
        weak var prev: Node?
        var next: Node?

        init(key: Key, value: TranslationResult) {
            self.key = key
            self.value = value
        }
    }

    public let capacity: Int

    private var nodes: [Key: Node] = [:]
    private var head: Node? // Most recently used
    private var tail: Node? // Least recently used

    public init(capacity: Int = 100) {
        self.capacity = max(0, capacity)
    }

    public var count: Int { nodes.count }

    public func get(sourceText: String, direction: TranslationDirection) -> TranslationResult? {
        guard let key = makeKey(sourceText: sourceText, direction: direction),
              let node = nodes[key]
        else {
            return nil
        }
        moveToHead(node)
        return node.value
    }

    public func set(_ result: TranslationResult) {
        guard capacity > 0,
              let key = makeKey(sourceText: result.sourceText, direction: result.direction)
        else {
            return
        }

        if let existing = nodes[key] {
            existing.value = result
            moveToHead(existing)
            return
        }

        let node = Node(key: key, value: result)
        nodes[key] = node
        insertAtHead(node)
        evictTailIfNeeded()
    }

    public func removeAll() {
        nodes.removeAll()
        head = nil
        tail = nil
    }

    // MARK: - Helpers

    private func makeKey(sourceText: String, direction: TranslationDirection) -> Key? {
        let normalized = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        return Key(sourceText: normalized, direction: direction)
    }

    private func insertAtHead(_ node: Node) {
        node.prev = nil
        node.next = head
        head?.prev = node
        head = node
        if tail == nil {
            tail = node
        }
    }

    private func moveToHead(_ node: Node) {
        guard head !== node else { return }

        let prevNode = node.prev
        let nextNode = node.next
        prevNode?.next = nextNode
        nextNode?.prev = prevNode
        if tail === node {
            tail = prevNode
        }

        node.prev = nil
        node.next = head
        head?.prev = node
        head = node
    }

    private func evictTailIfNeeded() {
        while nodes.count > capacity, let lru = tail {
            nodes.removeValue(forKey: lru.key)
            let newTail = lru.prev
            newTail?.next = nil
            lru.prev = nil
            tail = newTail
            if tail == nil {
                head = nil
            }
        }
    }
}
