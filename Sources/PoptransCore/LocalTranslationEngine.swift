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
}

public struct LocalTranslationReadiness: Equatable, Sendable {
    public let englishToChinese: LocalLanguageStatus
    public let chineseToEnglish: LocalLanguageStatus

    public init(englishToChinese: LocalLanguageStatus, chineseToEnglish: LocalLanguageStatus) {
        self.englishToChinese = englishToChinese
        self.chineseToEnglish = chineseToEnglish
    }

    public static let checking = Self(englishToChinese: .checking, chineseToEnglish: .checking)
    public static let unsupportedOS = Self(englishToChinese: .unsupportedOS, chineseToEnglish: .unsupportedOS)
    public var isReady: Bool { englishToChinese == .installed && chineseToEnglish == .installed }

    public func status(for direction: TranslationDirection) -> LocalLanguageStatus {
        direction == .en ? chineseToEnglish : englishToChinese
    }
}

/// The platform boundary for the on-device Translation Engine. Readiness checks and translation
/// must not request model downloads. Preparation belongs to the explicit Settings action.
@MainActor
public protocol LocalTranslationEngine: AnyObject {
    func checkReadiness() async -> LocalTranslationReadiness
    func translate(text: String, direction: TranslationDirection) async throws -> String
}

@MainActor
public final class UnavailableLocalEngine: LocalTranslationEngine {
    public init() {}
    public func checkReadiness() async -> LocalTranslationReadiness { .unsupportedOS }
    public func translate(text: String, direction: TranslationDirection) async throws -> String {
        throw TranslationError.localUnsupportedOS
    }
}
