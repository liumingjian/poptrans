import Foundation

/// Determines `TranslationDirection` for a Selection:
/// strips whitespace, punctuation, and symbols; routes to `.en` when CJK characters exceed 50%,
/// and `.zhCN` otherwise.
public enum TranslationDirectionDetector: Sendable {
    public static func detect(for text: String) -> TranslationDirection {
        var meaningfulCount = 0
        var cjkCount = 0

        for scalar in text.unicodeScalars {
            guard isMeaningfulScalar(scalar) else { continue }
            meaningfulCount += 1
            if isCJKUnifiedIdeograph(scalar) {
                cjkCount += 1
            }
        }

        if meaningfulCount > 0 && cjkCount * 2 > meaningfulCount {
            return .en
        }
        return .zhCN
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

    private static func isCJKUnifiedIdeograph(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF,   // CJK Unified Ideographs Extension A
             0x4E00...0x9FFF,   // CJK Unified Ideographs
             0xF900...0xFAFF,   // CJK Compatibility Ideographs
             0x20000...0x2EBEF, // CJK Extensions B–F
             0x2F800...0x2FA1F, // CJK Compatibility Ideographs Supplement
             0x30000...0x323AF: // CJK Extensions G–H
            return true
        default:
            return false
        }
    }
}
