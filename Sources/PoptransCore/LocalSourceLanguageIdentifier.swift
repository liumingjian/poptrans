import Foundation
import NaturalLanguage

/// Resolution outcome for identifying a concrete on-device Source Language before invoking
/// `LocalTranslationEngine.translate`.
public enum LocalSourceResolution: Equatable, Sendable {
    /// Concrete Source Language ready to pass to the local engine (`languageCode` is canonical BCP-47
    /// for badges/cache; `localeIdentifier` preserves any engine-advertised region such as `"ar-AE"`).
    case resolved(languageCode: String, localeIdentifier: String)
    /// Cannot translate locally; surface this exact error without prompting for model downloads.
    case failure(TranslationError)
}

/// Identifies a concrete on-device Source Language for Apple Local Fallback using Unicode script cues
/// and `NLLanguageRecognizer` (ADR 0005).
public enum LocalSourceLanguageIdentifier: Sendable {
    private static let cjkLanguages: [NLLanguage] = [
        .simplifiedChinese,
        .traditionalChinese,
        .japanese,
        .korean,
    ]

    private static let unsupportedScriptFallbackConfidence = 0.50
    private static let clearUnsupportedConfidence = 0.85
    private static let combinedUnsupportedTopConfidence = 0.65
    private static let combinedUnsupportedMass = 0.90
    private static let unsupportedLatinEnglishCeiling = 0.10
    private static let clearMissingLatinConstrainedConfidence = 0.85
    private static let clearMissingLatinUnconstrainedConfidence = 0.80
    private static let minimumPureASCIILetterCount = 5

    public static func resolve(
        text: String,
        direction: TranslationDirection,
        readiness: LocalTranslationReadiness
    ) -> LocalSourceResolution {
        if readiness.isUnsupportedOS {
            return .failure(.localUnsupportedOS)
        }

        if direction == .en {
            if let error = readiness.chineseToEnglish.error(forSourceLanguageCode: "zh-Hans") {
                return .failure(error)
            }
            return .resolved(languageCode: "zh-Hans", localeIdentifier: "zh-Hans")
        }

        let signals = ScriptSignals.analyze(text)

        if signals.kanaCount > 0 {
            return resolveCandidate("ja", readiness: readiness)
        }

        if signals.hangulCount > 0 {
            return resolveCandidate("ko", readiness: readiness)
        }

        if signals.cjkCount > 0 && signals.nonCJKLetterCount == 0 {
            let cjkOnly = String(text.unicodeScalars.filter(TranslationDirectionDetector.isCJKUnifiedIdeograph))
            if let cjkNonChinese = identifyNonChineseCJK(cjkOnly) {
                return resolveCandidate(cjkNonChinese, readiness: readiness)
            }
            return .failure(.localUnsupportedLanguages)
        }

        if signals.cjkCount > signals.nonCJKLetterCount {
            let cjkOnly = String(text.unicodeScalars.filter(TranslationDirectionDetector.isCJKUnifiedIdeograph))
            if let cjkNonChinese = identifyNonChineseCJK(cjkOnly) {
                return resolveCandidate(cjkNonChinese, readiness: readiness)
            }
        }

        if signals.greekCount > 0 && signals.greekCount >= signals.latinLetterCount {
            return resolveCandidate("el", readiness: readiness)
        }

        if signals.thaiCount > 0 && signals.thaiCount >= signals.latinLetterCount {
            return resolveCandidate("th", readiness: readiness)
        }

        if signals.hebrewCount > 0 && signals.hebrewCount >= signals.latinLetterCount {
            return resolveCandidate("he", readiness: readiness)
        }

        let analysisText = signals.cjkCount > 0 ? stripCJKIdeographs(from: text) : text
        let supportedCodes = readiness.supportedNonChineseLanguageCodes
        let supportedCodeSet = Set(supportedCodes)
        let unconstrained = recognize(text: analysisText, constraints: [])
        let constrained = supportedCodes.isEmpty
            ? []
            : recognize(text: analysisText, constraints: supportedCodes.map(NLLanguage.init(rawValue:)))

        if let unsupportedCode = detectClearlyUnsupportedLanguage(
            unconstrained: unconstrained,
            constrained: constrained,
            supportedCodeSet: supportedCodeSet,
            signals: signals
        ) {
            return resolveCandidate(unsupportedCode, readiness: readiness)
        }

        if let top = constrained.first,
           let baseCode = LocalTranslationReadiness.baseLanguageCode(for: top.language.rawValue)
        {
            if shouldApplyShortLatinSafeguard(
                candidateCode: baseCode,
                constrainedConfidence: top.confidence,
                unconstrained: unconstrained,
                signals: signals,
                readiness: readiness
            ) {
                return resolveCandidate("en", readiness: readiness)
            }
            return resolveCandidate(baseCode, readiness: readiness)
        }

        if signals.latinLetterCount > 0 {
            return resolveCandidate("en", readiness: readiness)
        }

        return .failure(.localUnsupportedLanguages)
    }

    private static func detectClearlyUnsupportedLanguage(
        unconstrained: [(language: NLLanguage, confidence: Double)],
        constrained: [(language: NLLanguage, confidence: Double)],
        supportedCodeSet: Set<String>,
        signals: ScriptSignals
    ) -> String? {
        guard let top = unconstrained.first,
              let topCode = LocalTranslationReadiness.baseLanguageCode(for: top.language.rawValue),
              topCode != "en",
              !supportedCodeSet.contains(topCode)
        else {
            return nil
        }

        if !supportedCodeSet.isEmpty && constrained.isEmpty && top.confidence >= unsupportedScriptFallbackConfidence {
            return topCode
        }

        let unsupportedMass = unconstrained.reduce(into: 0.0) { total, item in
            if let code = LocalTranslationReadiness.baseLanguageCode(for: item.language.rawValue),
               !supportedCodeSet.contains(code)
            {
                total += item.confidence
            }
        }
        let isConfident = top.confidence >= clearUnsupportedConfidence
            || (top.confidence >= combinedUnsupportedTopConfidence && unsupportedMass >= combinedUnsupportedMass)
        guard isConfident else { return nil }

        if isLatinScriptLanguage(topCode) {
            let englishConfidence = unconstrained
                .first(where: { LocalTranslationReadiness.baseLanguageCode(for: $0.language.rawValue) == "en" })?
                .confidence ?? 0
            let hasSufficientLatinContext = signals.nonASCIILatinCount > 0
                || signals.latinLetterCount >= minimumPureASCIILetterCount
            guard hasSufficientLatinContext, englishConfidence < unsupportedLatinEnglishCeiling else {
                return nil
            }
        }

        return topCode
    }

    private static func shouldApplyShortLatinSafeguard(
        candidateCode: String,
        constrainedConfidence: Double,
        unconstrained: [(language: NLLanguage, confidence: Double)],
        signals: ScriptSignals,
        readiness: LocalTranslationReadiness
    ) -> Bool {
        guard candidateCode != "en",
              readiness.statusToSimplifiedChinese(for: candidateCode) == .missingModel,
              isLatinScriptLanguage(candidateCode),
              signals.latinLetterCount > 0
        else {
            return false
        }

        let unconstrainedConfidence = unconstrained
            .first(where: { LocalTranslationReadiness.baseLanguageCode(for: $0.language.rawValue) == candidateCode })?
            .confidence ?? 0
        let hasSufficientLatinContext = signals.nonASCIILatinCount > 0
            || signals.latinLetterCount >= minimumPureASCIILetterCount
        let isClearlyIdentified = hasSufficientLatinContext
            && constrainedConfidence >= clearMissingLatinConstrainedConfidence
            && unconstrainedConfidence >= clearMissingLatinUnconstrainedConfidence
        return !isClearlyIdentified
    }

    private static func isLatinScriptLanguage(_ code: String) -> Bool {
        let maximal = Locale.Language(identifier: code).maximalIdentifier
        return Locale.Language(identifier: maximal).script?.identifier == "Latn"
    }

    private static func resolveCandidate(
        _ rawCode: String,
        readiness: LocalTranslationReadiness
    ) -> LocalSourceResolution {
        guard let baseCode = LocalTranslationReadiness.baseLanguageCode(for: rawCode),
              baseCode != "zh"
        else {
            return .failure(.localUnsupportedLanguages)
        }
        let status = readiness.statusToSimplifiedChinese(for: baseCode)
        if let error = status.error(forSourceLanguageCode: baseCode) {
            return .failure(error)
        }
        let localeIdentifier = readiness.localeIdentifierToSimplifiedChinese(for: baseCode)
        return .resolved(languageCode: baseCode, localeIdentifier: localeIdentifier)
    }

    private static func identifyNonChineseCJK(_ cjkOnly: String) -> String? {
        guard !cjkOnly.isEmpty else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = cjkLanguages
        recognizer.processString(cjkOnly)
        guard let dominant = recognizer.dominantLanguage else { return nil }
        let hypotheses = recognizer.languageHypotheses(withMaximum: cjkLanguages.count)
        if dominant == .japanese,
           (hypotheses[.japanese] ?? 0) >= TranslationDirectionDetector.pureCJKNonChineseConfidence
        {
            return "ja"
        }
        if dominant == .korean,
           (hypotheses[.korean] ?? 0) >= TranslationDirectionDetector.pureCJKNonChineseConfidence
        {
            return "ko"
        }
        return nil
    }

    private static func stripCJKIdeographs(from text: String) -> String {
        var view = String.UnicodeScalarView()
        view.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            if TranslationDirectionDetector.isCJKUnifiedIdeograph(scalar) {
                view.append(" ")
            } else {
                view.append(scalar)
            }
        }
        return String(view)
    }

    private static func recognize(
        text: String,
        constraints: [NLLanguage]
    ) -> [(language: NLLanguage, confidence: Double)] {
        guard !text.isEmpty else { return [] }
        let recognizer = NLLanguageRecognizer()
        if !constraints.isEmpty {
            recognizer.languageConstraints = constraints
        }
        recognizer.processString(text)
        let maxCount = constraints.isEmpty ? 6 : max(constraints.count, 6)
        return recognizer.languageHypotheses(withMaximum: maxCount)
            .filter { language, _ in
                let base = LocalTranslationReadiness.baseLanguageCode(for: language.rawValue)
                return base != "zh" && language != .undetermined
            }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.rawValue < rhs.key.rawValue
            }
            .map { (language: $0.key, confidence: $0.value) }
    }

    private struct ScriptSignals {
        var cjkCount = 0
        var kanaCount = 0
        var hangulCount = 0
        var greekCount = 0
        var thaiCount = 0
        var hebrewCount = 0
        var latinLetterCount = 0
        var nonASCIILatinCount = 0
        var nonCJKLetterCount = 0

        static func analyze(_ text: String) -> ScriptSignals {
            var signals = ScriptSignals()
            for scalar in text.unicodeScalars {
                guard isLetter(scalar) else { continue }
                if TranslationDirectionDetector.isCJKUnifiedIdeograph(scalar) {
                    signals.cjkCount += 1
                    continue
                }
                signals.nonCJKLetterCount += 1
                if TranslationDirectionDetector.isJapaneseKana(scalar) {
                    signals.kanaCount += 1
                } else if TranslationDirectionDetector.isKoreanHangul(scalar) {
                    signals.hangulCount += 1
                } else if isGreekLetter(scalar) {
                    signals.greekCount += 1
                } else if isThaiLetter(scalar) {
                    signals.thaiCount += 1
                } else if isHebrewLetter(scalar) {
                    signals.hebrewCount += 1
                } else if isLatinLetter(scalar) {
                    signals.latinLetterCount += 1
                    if scalar.value > 0x7F {
                        signals.nonASCIILatinCount += 1
                    }
                }
            }
            return signals
        }

        private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
                return true
            default:
                return false
            }
        }

        private static func isGreekLetter(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.value {
            case 0x0370...0x03FF, 0x1F00...0x1FFF:
                return true
            default:
                return false
            }
        }

        private static func isThaiLetter(_ scalar: Unicode.Scalar) -> Bool {
            (0x0E00...0x0E7F).contains(scalar.value)
        }

        private static func isHebrewLetter(_ scalar: Unicode.Scalar) -> Bool {
            (0x0590...0x05FF).contains(scalar.value)
        }

        private static func isLatinLetter(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.value {
            case 0x0041...0x005A,
                 0x0061...0x007A,
                 0x00C0...0x00D6,
                 0x00D8...0x00F6,
                 0x00F8...0x024F,
                 0x1E00...0x1EFF,
                 0x2C60...0x2C7F,
                 0xA720...0xA7FF,
                 0xAB30...0xAB6F:
                return true
            default:
                return false
            }
        }
    }
}
