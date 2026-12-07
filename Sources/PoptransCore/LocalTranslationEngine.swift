import Foundation

public enum LocalLanguageStatus: Sendable, Equatable {
    case checking
    case unsupportedOS
    case unsupported
    case missingModel
    case installed

    public var label: String {
        switch self {
        case .checking: "检查中…"
        case .unsupportedOS: "需要 macOS 15 或更新版本"
        case .unsupported: "不支持"
        case .missingModel: "未下载"
        case .installed: "已下载"
        }
    }

    public var error: TranslationError? {
        switch self {
        case .checking, .missingModel: .localModelMissing
        case .unsupportedOS: .localUnsupportedOS
        case .unsupported: .localUnsupportedLanguages
        case .installed: nil
        }
    }

    /// Maps this local availability status to a language-specific `TranslationError` when translating
    /// from `languageCode`, keeping core `en ↔ zh-Hans` errors tied to the primary Settings download action.
    public func error(forSourceLanguageCode languageCode: String) -> TranslationError? {
        let base = LocalTranslationReadiness.baseLanguageCode(for: languageCode)
        switch self {
        case .installed:
            return nil
        case .unsupportedOS:
            return .localUnsupportedOS
        case .checking, .missingModel:
            guard let base, base != "en", base != "zh" else {
                return .localModelMissing
            }
            return .localModelMissingForLanguage(base)
        case .unsupported:
            guard let base, base != "en", base != "zh" else {
                return .localUnsupportedLanguages
            }
            return .localUnsupportedLanguage(base)
        }
    }
}

/// Availability of an additional macOS-supported Source Language translating toward Simplified Chinese (`zh-Hans`).
public struct LocalLanguageAvailability: Equatable, Hashable, Sendable, Identifiable {
    /// Canonical lowercase ISO language code (for example, `"ja"`, `"fr"`, `"ar"`).
    public let languageCode: String
    /// Platform locale identifier reported by the local engine (for example, `"ja"` or `"ar-AE"`).
    public let localeIdentifier: String
    public let status: LocalLanguageStatus

    public var id: String { languageCode }

    public var localizedChineseName: String {
        TranslationDirection.localizedChineseLanguageName(for: languageCode) ?? languageCode
    }

    public init(
        languageCode: String,
        localeIdentifier: String? = nil,
        status: LocalLanguageStatus
    ) {
        let normalizedCode = LocalTranslationReadiness.baseLanguageCode(for: languageCode)
            ?? TranslationDirection.normalizeLanguageCode(languageCode)
            ?? languageCode.lowercased()
        let normalizedLocale = TranslationDirection.normalizeLanguageCode(localeIdentifier ?? languageCode)
            ?? normalizedCode
        self.languageCode = normalizedCode
        self.localeIdentifier = normalizedLocale
        self.status = status
    }
}

public struct LocalTranslationReadiness: Equatable, Sendable {
    private static let simplifiedChineseLocale = Locale(identifier: "zh-Hans")

    public let englishToChinese: LocalLanguageStatus
    public let chineseToEnglish: LocalLanguageStatus
    /// Deduplicated macOS-supported non-Chinese, non-English languages translating to `zh-Hans`,
    /// sorted deterministically for display and inspection.
    public let additionalLanguages: [LocalLanguageAvailability]

    public init(
        englishToChinese: LocalLanguageStatus,
        chineseToEnglish: LocalLanguageStatus,
        additionalLanguages: [LocalLanguageAvailability] = []
    ) {
        self.englishToChinese = englishToChinese
        self.chineseToEnglish = chineseToEnglish
        if englishToChinese == .unsupportedOS || chineseToEnglish == .unsupportedOS {
            self.additionalLanguages = []
        } else {
            self.additionalLanguages = Self.canonicalizeAdditionalLanguages(additionalLanguages)
        }
    }

    public static let checking = Self(englishToChinese: .checking, chineseToEnglish: .checking)
    public static let unsupportedOS = Self(englishToChinese: .unsupportedOS, chineseToEnglish: .unsupportedOS)

    /// Core onboarding readiness gate: satisfied once `en ↔ zh-Hans` is installed,
    /// independent of whether additional offline languages are downloaded.
    public var isReady: Bool { englishToChinese == .installed && chineseToEnglish == .installed }

    public var isUnsupportedOS: Bool {
        englishToChinese == .unsupportedOS || chineseToEnglish == .unsupportedOS
    }

    public var installedAdditionalLanguageCount: Int {
        additionalLanguages.filter { $0.status == .installed }.count
    }

    /// Collapsed summary text for the Settings additional offline languages disclosure section.
    public var additionalLanguagesSummary: String {
        if isUnsupportedOS {
            return LocalLanguageStatus.unsupportedOS.label
        }
        if additionalLanguages.isEmpty, englishToChinese == .checking || chineseToEnglish == .checking {
            return LocalLanguageStatus.checking.label
        }
        return "已下载 \(installedAdditionalLanguageCount) / \(additionalLanguages.count)"
    }

    public func status(for direction: TranslationDirection) -> LocalLanguageStatus {
        direction == .en ? chineseToEnglish : englishToChinese
    }

    /// Looks up the local availability status for translating `sourceLanguageCode` to Simplified Chinese (`zh-Hans`).
    public func statusToSimplifiedChinese(for sourceLanguageCode: String) -> LocalLanguageStatus {
        if isUnsupportedOS { return .unsupportedOS }
        guard let base = Self.baseLanguageCode(for: sourceLanguageCode) else { return .unsupported }
        if base == "zh" { return .unsupported }
        if base == "en" { return englishToChinese }
        if let entry = additionalLanguages.first(where: { $0.languageCode == base }) {
            return entry.status
        }
        return .unsupported
    }

    /// Returns the platform locale identifier to submit for `sourceLanguageCode` toward Simplified Chinese.
    public func localeIdentifierToSimplifiedChinese(for sourceLanguageCode: String) -> String {
        guard let base = Self.baseLanguageCode(for: sourceLanguageCode) else { return sourceLanguageCode }
        if base == "en" { return "en" }
        return additionalLanguages.first(where: { $0.languageCode == base })?.localeIdentifier ?? base
    }

    /// Non-Chinese base language codes supported by the local engine toward Simplified Chinese.
    public var supportedNonChineseLanguageCodes: [String] {
        guard !isUnsupportedOS else { return [] }
        var codes: [String] = []
        if englishToChinese != .unsupported && englishToChinese != .unsupportedOS {
            codes.append("en")
        }
        for entry in additionalLanguages where entry.status != .unsupported && entry.status != .unsupportedOS {
            if !codes.contains(entry.languageCode) {
                codes.append(entry.languageCode)
            }
        }
        return codes
    }

    /// Extracts the canonical lowercase ISO language subtag from a BCP-47 tag (for example, `"en-GB"` → `"en"`).
    public static func baseLanguageCode(for rawCode: String?) -> String? {
        guard let normalized = TranslationDirection.normalizeLanguageCode(rawCode) else { return nil }
        let components = Locale.Components(identifier: normalized)
        guard let code = components.languageComponents.languageCode?.identifier.lowercased(),
              !code.isEmpty
        else {
            return nil
        }
        return code
    }

    private static func canonicalizeAdditionalLanguages(
        _ entries: [LocalLanguageAvailability]
    ) -> [LocalLanguageAvailability] {
        var byCode: [String: LocalLanguageAvailability] = [:]
        for entry in entries {
            guard let base = baseLanguageCode(for: entry.languageCode),
                  base != "en",
                  base != "zh",
                  entry.status != .unsupported,
                  entry.status != .unsupportedOS
            else {
                continue
            }
            let normalizedEntry = LocalLanguageAvailability(
                languageCode: base,
                localeIdentifier: entry.localeIdentifier,
                status: entry.status
            )
            if let existing = byCode[base] {
                if shouldPrefer(normalizedEntry, over: existing) {
                    byCode[base] = normalizedEntry
                }
            } else {
                byCode[base] = normalizedEntry
            }
        }
        return byCode.values.sorted { lhs, rhs in
            let order = lhs.localizedChineseName.compare(
                rhs.localizedChineseName,
                locale: Self.simplifiedChineseLocale
            )
            if order != .orderedSame {
                return order == .orderedAscending
            }
            return lhs.languageCode < rhs.languageCode
        }
    }

    private static func shouldPrefer(
        _ candidate: LocalLanguageAvailability,
        over existing: LocalLanguageAvailability
    ) -> Bool {
        let candidatePriority = statusPriority(candidate.status)
        let existingPriority = statusPriority(existing.status)
        if candidatePriority != existingPriority {
            return candidatePriority > existingPriority
        }
        let candidateIsBase = candidate.localeIdentifier == candidate.languageCode
        let existingIsBase = existing.localeIdentifier == existing.languageCode
        if candidateIsBase != existingIsBase {
            return candidateIsBase
        }
        return candidate.localeIdentifier < existing.localeIdentifier
    }

    private static func statusPriority(_ status: LocalLanguageStatus) -> Int {
        switch status {
        case .installed: 4
        case .missingModel: 3
        case .checking: 2
        case .unsupported: 1
        case .unsupportedOS: 0
        }
    }
}

/// The platform boundary for the on-device Translation Engine. Readiness checks and translation
/// must not request model downloads. Preparation belongs to the explicit Settings action.
@MainActor
public protocol LocalTranslationEngine: AnyObject {
    func checkReadiness() async -> LocalTranslationReadiness
    func translate(
        text: String,
        sourceLanguageIdentifier: String,
        direction: TranslationDirection
    ) async throws -> String
}

@MainActor
public final class UnavailableLocalEngine: LocalTranslationEngine {
    public init() {}
    public func checkReadiness() async -> LocalTranslationReadiness { .unsupportedOS }
    public func translate(
        text: String,
        sourceLanguageIdentifier: String,
        direction: TranslationDirection
    ) async throws -> String {
        throw TranslationError.localUnsupportedOS
    }
}
