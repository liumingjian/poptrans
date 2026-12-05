import Foundation

/// Normalizes and filters Selection noise before showing a Trigger Badge.
/// Trims surrounding whitespace/newlines and rejects selections with `< 2` meaningful characters,
/// `> 5,000` characters, pure numeric literals, or pure `http://` / `https://` URLs.
public struct SelectionNoiseFilter: Sendable {
    public static let minMeaningfulCharacters = 2
    public static let maxCharacterCount = 5_000

    private static let decimalNumericRegex: NSRegularExpression = try! NSRegularExpression(
        pattern: #"^(?:[+\-\u2212]?[$€£¥￥]?|[$€£¥￥][+\-\u2212]?)(?:\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:_\d+)*(?:\.\d+(?:_\d+)*)?|\.\d+)(?:[eE][+\-\u2212]?\d+)?%?$"#
    )

    private static let radixNumericRegex: NSRegularExpression = try! NSRegularExpression(
        pattern: #"^[+\-\u2212]?0(?:[xX][0-9a-fA-F]+(?:_[0-9a-fA-F]+)*|[bB][01]+(?:_[01]+)*|[oO][0-7]+(?:_[0-7]+)*)$"#
    )

    public init() {}

    public func normalizeAndValidate(_ rawText: String) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Self.maxCharacterCount else {
            return nil
        }

        var meaningfulCount = 0
        for scalar in trimmed.unicodeScalars {
            if Self.isMeaningfulScalar(scalar) {
                meaningfulCount += 1
                if meaningfulCount >= Self.minMeaningfulCharacters {
                    break
                }
            }
        }
        guard meaningfulCount >= Self.minMeaningfulCharacters else {
            return nil
        }

        if Self.isPureNumericLiteral(trimmed) || Self.isPureHTTPURL(trimmed) {
            return nil
        }

        return trimmed
    }

    private static func isMeaningfulScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    private static func isPureNumericLiteral(_ text: String) -> Bool {
        guard text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return false
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return decimalNumericRegex.firstMatch(in: text, range: range) != nil
            || radixNumericRegex.firstMatch(in: text, range: range) != nil
    }

    private static func isPureHTTPURL(_ text: String) -> Bool {
        guard text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return false
        }
        let lowercased = text.lowercased()
        let remainder: Substring
        if lowercased.hasPrefix("https://") {
            remainder = text.dropFirst("https://".count)
        } else if lowercased.hasPrefix("http://") {
            remainder = text.dropFirst("http://".count)
        } else {
            return false
        }
        let authority = remainder.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        return !authority.isEmpty
    }
}
