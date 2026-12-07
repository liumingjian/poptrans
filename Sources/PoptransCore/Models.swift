import CoreGraphics
import Foundation

/// Automatically chosen target language for a Selection (`GLOSSARY.md`: Translation Direction).
public enum TranslationDirection: String, Sendable, Equatable, Hashable {
    case en = "en"
    case zhCN = "zh-CN"

    private static let simplifiedChineseLocale = Locale(identifier: "zh-Hans")
    private static let nonLanguageCodes: Set<String> = ["und", "zxx", "mul", "mis"]

    /// Default card badge label before a Translation Engine reports a concrete Source Language.
    public var badgeLabel: String {
        switch self {
        case .en: "中文 → 英文"
        case .zhCN: "自动 → 中文"
        }
    }

    /// Formats the card badge label for a completed translation using an optional engine-reported
    /// BCP-47 Source Language code. Falls back to `自动 → 中文` when missing, unformattable,
    /// or Simplified Chinese on a `.zhCN`-targeted Selection.
    public func badgeLabel(sourceLanguageCode: String?) -> String {
        switch self {
        case .en:
            return "中文 → 英文"
        case .zhCN:
            guard let name = Self.localizedSourceNameForSimplifiedChineseTarget(sourceLanguageCode) else {
                return badgeLabel
            }
            return "\(name) → 中文"
        }
    }

    /// Normalizes a raw BCP-47 / ISO language tag (trimming whitespace, replacing `_` with `-`,
    /// and canonicalizing subtag casing). Returns `nil` for empty or syntactically invalid values.
    public static func normalizeLanguageCode(_ rawCode: String?) -> String? {
        guard let rawCode else { return nil }
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let subtags = trimmed
            .replacingOccurrences(of: "_", with: "-")
            .split(separator: "-", omittingEmptySubsequences: false)
        guard !subtags.isEmpty else { return nil }

        var normalized: [String] = []
        normalized.reserveCapacity(subtags.count)
        for (index, subtag) in subtags.enumerated() {
            guard !subtag.isEmpty, subtag.unicodeScalars.allSatisfy(Self.isASCIIAlphanumeric) else {
                return nil
            }
            let token = String(subtag)
            if index == 0 {
                normalized.append(token.lowercased())
            } else if token.count == 4, token.unicodeScalars.allSatisfy(Self.isASCIILetter) {
                normalized.append(token.prefix(1).uppercased() + token.dropFirst().lowercased())
            } else if token.count == 2, token.unicodeScalars.allSatisfy(Self.isASCIILetter) {
                normalized.append(token.uppercased())
            } else {
                normalized.append(token.lowercased())
            }
        }
        return normalized.joined(separator: "-")
    }

    /// Extracts the canonical lowercase ISO language subtag from a BCP-47 tag (for example, `"en-GB"` → `"en"`).
    static func baseLanguageCode(for rawCode: String?) -> String? {
        parseLanguageCode(rawCode)?.language
    }

    /// Formats a BCP-47 language code as a localized Simplified Chinese language name
    /// (for example, `"ja"` → `"日语"`, `"fr"` → `"法语"`, `"zh-TW"` → `"繁体中文"`).
    public static func localizedChineseLanguageName(for rawCode: String?) -> String? {
        guard let parsed = parseLanguageCode(rawCode) else { return nil }
        if parsed.language == "zh" {
            if parsed.isTraditionalChinese {
                return "繁体中文"
            }
            if parsed.script == "Hans" || parsed.region == "CN" || parsed.region == "SG" {
                return "简体中文"
            }
            return "中文"
        }
        return lookupLocalizedChineseName(language: parsed.language, normalized: parsed.normalized)
    }

    private struct ParsedLanguageCode {
        let normalized: String
        let language: String
        let script: String?
        let region: String?

        var isTraditionalChinese: Bool {
            script == "Hant" || (script == nil && (region == "TW" || region == "HK" || region == "MO"))
        }
    }

    private static func parseLanguageCode(_ rawCode: String?) -> ParsedLanguageCode? {
        guard let normalized = normalizeLanguageCode(rawCode) else { return nil }
        let components = Locale.Components(identifier: normalized)
        guard let language = components.languageComponents.languageCode?.identifier.lowercased(),
              (2...3).contains(language.count),
              language.unicodeScalars.allSatisfy(Self.isASCIILetter),
              !nonLanguageCodes.contains(language)
        else {
            return nil
        }
        return ParsedLanguageCode(
            normalized: normalized,
            language: language,
            script: components.languageComponents.script?.identifier,
            region: components.languageComponents.region?.identifier.uppercased()
        )
    }

    private static func localizedSourceNameForSimplifiedChineseTarget(_ rawCode: String?) -> String? {
        guard let parsed = parseLanguageCode(rawCode) else { return nil }
        if parsed.language == "zh" {
            return parsed.isTraditionalChinese ? "繁体中文" : nil
        }
        return lookupLocalizedChineseName(language: parsed.language, normalized: parsed.normalized)
    }

    private static func lookupLocalizedChineseName(language: String, normalized: String) -> String? {
        guard let name = simplifiedChineseLocale.localizedString(forLanguageCode: language),
              !name.isEmpty,
              name.caseInsensitiveCompare(language) != .orderedSame,
              name.caseInsensitiveCompare(normalized) != .orderedSame
        else {
            return nil
        }
        return name
    }

    private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value)
    }

    private static func isASCIIAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        isASCIILetter(scalar) || (0x30...0x39).contains(scalar.value)
    }
}

/// Identifies a desktop application by bundle ID and user-facing display name.
public struct AppIdentity: Sendable, Equatable, Hashable {
    public let bundleIdentifier: String
    public let localizedName: String

    public init(bundleIdentifier: String, localizedName: String) {
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
    }
}

/// Result of querying macOS Accessibility for the currently selected text and optional Cocoa bounds.
public struct AccessibilitySelection: Sendable, Equatable {
    public let text: String
    /// Selection bounding rect in Cocoa global screen coordinates (bottom-left origin, +Y upward).
    public let bounds: CGRect?

    public init(text: String, bounds: CGRect? = nil) {
        self.text = text
        self.bounds = bounds
    }
}

/// User mouse gesture that initiated Selection Capture.
public enum SelectionTriggerKind: String, Sendable, Equatable {
    case drag
    case doubleClick
    case tripleClick
}

/// Mouse-up Selection trigger event delivered from the OS event monitor.
public struct SelectionEvent: Sendable, Equatable {
    public let trigger: SelectionTriggerKind
    /// Cursor location in Cocoa global screen coordinates.
    public let mouseLocation: CGPoint
    /// True when the event occurred inside one of Poptrans's own floating panels.
    public let isFromOwnWindow: Bool

    public init(
        trigger: SelectionTriggerKind,
        mouseLocation: CGPoint,
        isFromOwnWindow: Bool = false
    ) {
        self.trigger = trigger
        self.mouseLocation = mouseLocation
        self.isFromOwnWindow = isFromOwnWindow
    }
}

/// Captured Selection text along with the desktop app it originated from.
public struct SelectionSnapshot: Sendable, Equatable, Hashable {
    public let text: String
    public let sourceApp: AppIdentity?

    public init(text: String, sourceApp: AppIdentity? = nil) {
        self.text = text
        self.sourceApp = sourceApp
    }
}

/// Anchor rectangle in Cocoa global screen coordinates for positioning the Trigger Badge and Translation Card.
public struct AnchorRect: Sendable, Equatable {
    public let rect: CGRect

    public init(rect: CGRect) {
        self.rect = rect
    }

    public init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        self.rect = CGRect(x: x, y: y, width: width, height: height)
    }

    public var midX: CGFloat { rect.midX }

    public static func point(_ point: CGPoint) -> AnchorRect {
        AnchorRect(rect: CGRect(origin: point, size: .zero))
    }
}

/// Side of the anchor where the floating panel is placed.
public enum PlacementSide: Sendable, Equatable {
    /// Panel sits above the Selection; pointer arrow points downward at the bottom edge.
    case above
    /// Panel sits below the Selection; pointer arrow points upward at the top edge.
    case below
}

/// Computed Cocoa-coordinate frame and pointer geometry for a floating panel.
public struct AnchorPlacement: Sendable, Equatable {
    /// Panel body frame in Cocoa global screen coordinates.
    public let frame: CGRect
    public let side: PlacementSide
    /// Horizontal center of the directional pointer arrow relative to `frame.minX`.
    public let arrowOffsetX: CGFloat

    public init(frame: CGRect, side: PlacementSide, arrowOffsetX: CGFloat) {
        self.frame = frame
        self.side = side
        self.arrowOffsetX = arrowOffsetX
    }
}

public enum TranslationEngine: String, Sendable, Equatable {
    case google, apple

    public var label: String {
        switch self {
        case .google: "Google 翻译"
        case .apple: "Apple 本地翻译"
        }
    }
}

/// Completed translation output shown inside the Translation Card.
public struct TranslationResult: Sendable, Equatable {
    public let sourceText: String
    public let translatedText: String
    public let direction: TranslationDirection
    public let detectedSourceLanguage: String?

    public let engine: TranslationEngine
    public let isCached: Bool
    public let allowanceFallbackNotice: String?

    public var engineLabel: String { engine.label + (isCached ? " · 缓存" : "") }
    public var badgeLabel: String { direction.badgeLabel(sourceLanguageCode: detectedSourceLanguage) }

    public init(
        sourceText: String,
        translatedText: String,
        direction: TranslationDirection,
        detectedSourceLanguage: String? = nil,
        engine: TranslationEngine = .google,
        isCached: Bool = false,
        allowanceFallbackNotice: String? = nil
    ) {
        self.sourceText = sourceText
        self.translatedText = translatedText
        self.direction = direction
        self.detectedSourceLanguage = TranslationDirection.normalizeLanguageCode(detectedSourceLanguage)
        self.engine = engine
        self.isCached = isCached
        self.allowanceFallbackNotice = allowanceFallbackNotice
    }

    public func asCached() -> TranslationResult {
        TranslationResult(
            sourceText: sourceText,
            translatedText: translatedText,
            direction: direction,
            detectedSourceLanguage: detectedSourceLanguage,
            engine: engine,
            isCached: true
        )
    }
}

/// Core presentation state machine driving the Trigger Badge and Translation Card.
public enum PresentationState: Sendable, Equatable {
    case idle
    case badgeVisible(SelectionSnapshot, AnchorRect)
    case loading(SelectionSnapshot, TranslationDirection, AnchorRect)
    case translated(TranslationResult, AnchorRect)
    case error(SelectionSnapshot, TranslationDirection, String, AnchorRect)
}

/// Input or timeout event that may dismiss an active Trigger Badge or Translation Card.
public enum DismissalEvent: Sendable, Equatable {
    case outsideClick
    case escapeKey
    case keyPress
    case scroll
    case appSwitch
    case idleTimeout
}

/// Single pasteboard item captured for lossless transient backup and restore (ADR 0001).
public struct PasteboardItemSnapshot: Sendable, Equatable {
    public let dataByType: [String: Data]

    public init(dataByType: [String: Data]) {
        self.dataByType = dataByType
    }
}

/// Full pasteboard backup used by transient clipboard fallback capture (ADR 0001).
public struct PasteboardSnapshot: Sendable, Equatable {
    public let items: [PasteboardItemSnapshot]

    public init(items: [PasteboardItemSnapshot]) {
        self.items = items
    }

    public static let empty = PasteboardSnapshot(items: [])
}

/// Domain errors returned by the Translation Engines and cloud admission.
public enum TranslationError: Error, Sendable, Equatable, LocalizedError {
    case missingAPIKey
    case invalidAPIKey
    case quotaExceeded
    case cloudAllowance(CloudAllowanceError)
    case timeout
    case networkError(String)
    case httpError(statusCode: Int, message: String?)
    case decodingError
    case localUnsupportedOS
    case localUnsupportedLanguages
    case localUnsupportedLanguage(String)
    case localModelMissing
    case localModelMissingForLanguage(String)
    case localFailure
    indirect case unavailable(cloud: TranslationError, local: TranslationError)

    public var userMessage: String {
        switch self {
        case .missingAPIKey:
            return "未配置 Google 翻译 API Key，请在设置中填写。"
        case .invalidAPIKey:
            return "API Key 无效或无翻译权限，请检查设置。"
        case .quotaExceeded:
            return "Google 翻译服务额度已用完，请检查 Cloud Billing 和服务配额。"
        case let .cloudAllowance(error):
            return error.localizedDescription
        case .timeout:
            return "翻译请求超时（6 秒），请检查网络或代理后重试。"
        case let .networkError(detail):
            return "网络请求失败：\(detail)"
        case let .httpError(statusCode, message):
            if let message, !message.isEmpty {
                return "翻译服务错误（HTTP \(statusCode)）：\(message)"
            }
            return "翻译服务返回错误（HTTP \(statusCode)），请重试。"
        case .localUnsupportedOS:
            return "Apple 本地翻译需要 macOS 15 或更新版本。"
        case .localUnsupportedLanguages:
            return "Apple 本地翻译不支持当前语言。请在设置中检查语言状态。"
        case let .localUnsupportedLanguage(languageCode):
            if let name = TranslationDirection.localizedChineseLanguageName(for: languageCode) {
                return "Apple 本地翻译暂不支持\(name)，请检查 Google API Key 或额度设置。"
            }
            return "Apple 本地翻译暂不支持当前语言，请检查 Google API Key 或额度设置。"
        case .localModelMissing:
            return "Apple 本地翻译语言尚未就绪，请在设置中下载英语和简体中文。"
        case let .localModelMissingForLanguage(languageCode):
            if let name = TranslationDirection.localizedChineseLanguageName(for: languageCode) {
                return "Apple 本地翻译尚未下载\(name)模型，请在设置中下载。"
            }
            return "Apple 本地翻译尚未下载当前语言模型，请在设置中下载。"
        case .localFailure:
            return "Apple 本地翻译失败，请在设置中检查语言状态后重试。"
        case let .unavailable(cloud, local):
            return cloud.userMessage + "\n" + local.userMessage
        case .decodingError:
            return "无法解析翻译服务响应，请重试。"
        }
    }

    public var errorDescription: String? { userMessage }
}
