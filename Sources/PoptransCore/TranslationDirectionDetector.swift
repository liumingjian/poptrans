import Foundation
import NaturalLanguage

/// Determines `TranslationDirection` for a Selection using layered Unicode script signals
/// and `NLLanguageRecognizer`: Chinese (Simplified and Traditional) routes to `.en`,
/// and any other language routes to `.zhCN` (ADR 0005).
public enum TranslationDirectionDetector: Sendable {
    private static let cjkLanguages: [NLLanguage] = [
        .simplifiedChinese,
        .traditionalChinese,
        .japanese,
        .korean,
    ]

    /// Confidence threshold for treating Kana-containing text as an isolated quote inside Chinese prose.
    private static let isolatedKanaQuoteChineseConfidence = 0.80

    /// Confidence threshold for identifying pure-Kanji Japanese (or pure-Hanja Korean) via `NLLanguageRecognizer`.
    private static let pureCJKNonChineseConfidence = 0.65

    public static func detect(for text: String) -> TranslationDirection {
        var meaningfulCount = 0
        var cjkCount = 0
        var kanaCount = 0
        var hangulCount = 0
        var nonCJKWordCount = 0
        var inNonCJKWord = false

        for scalar in text.unicodeScalars {
            guard scalar.isPoptransMeaningful else {
                inNonCJKWord = false
                continue
            }
            meaningfulCount += 1
            if isCJKUnifiedIdeograph(scalar) {
                cjkCount += 1
                inNonCJKWord = false
            } else {
                if isJapaneseKana(scalar) {
                    kanaCount += 1
                } else if isKoreanHangul(scalar) {
                    hangulCount += 1
                }
                if !inNonCJKWord {
                    nonCJKWordCount += 1
                    inNonCJKWord = true
                }
            }
        }

        guard meaningfulCount > 0 else {
            return .zhCN
        }

        if kanaCount > 0 {
            if isIsolatedKanaQuoteInChineseProse(
                text: text,
                meaningfulCount: meaningfulCount,
                cjkCount: cjkCount,
                kanaCount: kanaCount
            ) {
                return .en
            }
            return .zhCN
        }

        if hangulCount > 0 {
            return .zhCN
        }

        let isCJKDominant = cjkCount * 2 > meaningfulCount
        let isChineseProseWithEmbeddedCode = cjkCount >= 6
            && nonCJKWordCount > 0
            && cjkCount > nonCJKWordCount * 2

        if isCJKDominant || isChineseProseWithEmbeddedCode {
            if highConfidenceNonChineseCJKLanguageCode(in: text) != nil {
                return .zhCN
            }
            return .en
        }

        return .zhCN
    }

    /// Returns `"ja"` or `"ko"` when the CJK unified ideographs in `text` are identified
    /// as Japanese or Korean with high confidence, or `nil` otherwise.
    static func highConfidenceNonChineseCJKLanguageCode(in text: String) -> String? {
        let cjkOnly = String(text.unicodeScalars.filter(isCJKUnifiedIdeograph))
        let (dominant, hypotheses) = recognizeCJKLanguage(for: cjkOnly)
        guard let dominant else { return nil }
        if dominant == .japanese, (hypotheses[.japanese] ?? 0) >= pureCJKNonChineseConfidence {
            return "ja"
        }
        if dominant == .korean, (hypotheses[.korean] ?? 0) >= pureCJKNonChineseConfidence {
            return "ko"
        }
        return nil
    }

    private static func isIsolatedKanaQuoteInChineseProse(
        text: String,
        meaningfulCount: Int,
        cjkCount: Int,
        kanaCount: Int
    ) -> Bool {
        guard cjkCount * 2 > meaningfulCount, cjkCount >= kanaCount * 3 else {
            return false
        }
        let cjkAndKana = String(text.unicodeScalars.filter { scalar in
            isCJKUnifiedIdeograph(scalar) || (scalar.isPoptransMeaningful && isJapaneseKana(scalar))
        })
        let (_, hypotheses) = recognizeCJKLanguage(for: cjkAndKana)
        let chineseConfidence = (hypotheses[.simplifiedChinese] ?? 0) + (hypotheses[.traditionalChinese] ?? 0)
        return chineseConfidence >= isolatedKanaQuoteChineseConfidence
    }

    private static func recognizeCJKLanguage(for text: String) -> (NLLanguage?, [NLLanguage: Double]) {
        guard !text.isEmpty else { return (nil, [:]) }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = cjkLanguages
        recognizer.processString(text)
        return (recognizer.dominantLanguage, recognizer.languageHypotheses(withMaximum: cjkLanguages.count))
    }

    static func isJapaneseKana(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x309F,   // Hiragana
             0x30A0...0x30FF,   // Katakana
             0x31F0...0x31FF,   // Katakana Phonetic Extensions
             0xFF66...0xFF9F,   // Halfwidth Katakana
             0x1B000...0x1B16F: // Kana Supplement / Extended-A / Small Kana Extension
            return true
        default:
            return false
        }
    }

    static func isKoreanHangul(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xAC00...0xD7A3, // Hangul Syllables
             0x1100...0x11FF, // Hangul Jamo
             0x3130...0x318F, // Hangul Compatibility Jamo
             0xA960...0xA97F, // Hangul Jamo Extended-A
             0xD7B0...0xD7FF: // Hangul Jamo Extended-B
            return true
        default:
            return false
        }
    }

    static func isCJKUnifiedIdeograph(_ scalar: Unicode.Scalar) -> Bool {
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
