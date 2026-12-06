import Foundation
import Observation

public enum CloudAllowanceError: Error, Sendable, Equatable, LocalizedError {
    case disabled
    case openingUsageRequired
    case deferred
    case exhausted
    case insufficientRemaining(Int)
    case unavailable
    case invalidLimit
    case invalidOpeningUsage

    public var errorDescription: String? {
        switch self {
        case .disabled: "Google 翻译额度为零，已停用云端翻译。"
        case .openingUsageRequired: "请在设置中确认本月已用 Google 翻译字符数。"
        case .deferred: "Google 翻译已暂停至下个账单月。"
        case .exhausted: "本月 Google 翻译额度已用完。"
        case let .insufficientRemaining(remaining): "本次翻译超过 Google 剩余的 \(remaining) 个字符。"
        case .unavailable: "无法读取或保存 Google 翻译额度，请检查本机存储后重新启动。"
        case .invalidLimit: "每月额度必须为 0 至 500,000 之间的整数。"
        case .invalidOpeningUsage: "本月已用字符数必须为非负整数，且仅可确认一次。"
        }
    }
}

public enum OpeningUsageStatus: String, Codable, Sendable {
    case required, confirmed, deferred
}

public struct CloudAllowanceSnapshot: Equatable, Sendable {
    public let limit: Int
    public let used: Int
    public let openingUsageStatus: OpeningUsageStatus
    public let nextReset: Date
    public let isAvailable: Bool

    public var remaining: Int { max(0, limit - used) }
    public var progress: Double { limit > 0 ? min(1, Double(used) / Double(limit)) : 0 }
    public var isExhausted: Bool { limit > 0 && used >= limit }
    public var isNearLimit: Bool { limit > 0 && progress >= 0.9 }
}

/// The single allowance store for the app session. Main-actor isolation serializes admissions
/// and Settings changes. Each successful mutation commits a complete numeric record to disk.
@Observable
@MainActor
public final class CloudTranslationAllowanceStore {
    public nonisolated static let defaultLimit = 480_000
    public nonisolated static let maximumLimit = 500_000

    private struct Record: Codable {
        var period: Int
        var limit: Int
        var openingUsage: Int
        var reserved: Int
        var status: OpeningUsageStatus
        var didShowFallbackNotice: Bool? = nil

        var isValid: Bool {
            (1...9999).contains(period / 100) && (1...12).contains(period % 100)
                && (0...CloudTranslationAllowanceStore.maximumLimit).contains(limit)
                && openingUsage >= 0 && reserved >= 0
                && !openingUsage.addingReportingOverflow(reserved).overflow
                && (status == .confirmed || (openingUsage == 0 && reserved == 0))
        }
    }

    private let fileURL: URL
    private let now: @MainActor () -> Date
    private var record: Record
    private var healthy = true

    public var snapshot: CloudAllowanceSnapshot {
        CloudAllowanceSnapshot(
            limit: record.limit,
            used: record.openingUsage + record.reserved,
            openingUsageStatus: record.status,
            nextReset: Self.resetDate(after: record.period),
            isAvailable: healthy
        )
    }

    public static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Poptrans", isDirectory: true)
            .appendingPathComponent("cloud-translation-allowance.json")
    }

    public init(fileURL: URL = CloudTranslationAllowanceStore.defaultFileURL, now: @escaping @MainActor () -> Date = Date.init) {
        self.fileURL = fileURL
        self.now = now
        record = Record(period: Self.period(for: now()), limit: Self.defaultLimit, openingUsage: 0, reserved: 0, status: .required)
        do {
            let decoded = try JSONDecoder().decode(Record.self, from: Data(contentsOf: fileURL))
            guard decoded.isValid else { throw CloudAllowanceError.unavailable }
            record = decoded
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // Create the pending record now so its billing period survives relaunch.
            do { try persist(record) } catch { healthy = false }
        } catch {
            healthy = false
        }
        refresh()
    }

    /// Advance the billing month even when the app remains open. A backwards clock
    /// change leaves the most recently observed billing period untouched.
    public func refresh() {
        guard healthy else { return }
        let currentPeriod = Self.period(for: now())
        guard currentPeriod > record.period else { return }
        let next = Record(period: currentPeriod, limit: record.limit, openingUsage: 0, reserved: 0, status: record.status == .required ? .required : .confirmed)
        try? commit(next)
    }

    public func setLimit(_ limit: Int) throws {
        guard (0...Self.maximumLimit).contains(limit) else { throw CloudAllowanceError.invalidLimit }
        refresh()
        var next = record
        next.limit = limit
        try commit(next)
    }

    public func setOpeningUsage(_ usage: Int) throws {
        refresh()
        guard healthy else { throw CloudAllowanceError.unavailable }
        guard usage >= 0, record.status == .required else { throw CloudAllowanceError.invalidOpeningUsage }
        var next = record
        next.openingUsage = usage
        next.status = .confirmed
        try commit(next)
    }

    public func deferUntilNextMonth() throws {
        refresh()
        guard healthy else { throw CloudAllowanceError.unavailable }
        guard record.status == .required else { throw CloudAllowanceError.invalidOpeningUsage }
        var next = record
        next.status = .deferred
        try commit(next)
    }

    /// Reserve the exact Unicode scalar count before the caller dispatches the HTTP request.
    public func reserve(text: String) throws {
        refresh()
        guard healthy else { throw CloudAllowanceError.unavailable }
        guard record.limit > 0 else { throw CloudAllowanceError.disabled }
        switch record.status {
        case .required: throw CloudAllowanceError.openingUsageRequired
        case .deferred: throw CloudAllowanceError.deferred
        case .confirmed: break
        }
        let remaining = snapshot.remaining
        guard remaining > 0 else { throw CloudAllowanceError.exhausted }
        let count = text.unicodeScalars.count
        guard count <= remaining else { throw CloudAllowanceError.insufficientRemaining(remaining) }
        var next = record
        next.reserved += count
        try commit(next)
    }

    /// Claim the first automatic allowance switch after a successful Apple result.
    /// The optional persisted field also accepts records from earlier versions.
    func claimFallbackNotice(error: CloudAllowanceError, nextReset: Date) -> String? {
        refresh()
        guard healthy, snapshot.nextReset == nextReset, record.didShowFallbackNotice != true else { return nil }
        let message: String
        switch error {
        case .exhausted:
            message = "本月 Google 额度已用完，已切换到 Apple 本地翻译。"
        case let .insufficientRemaining(remaining):
            message = "本次翻译超过 Google 剩余的 \(remaining) 个字符，已使用 Apple 本地翻译。"
        default:
            return nil
        }
        var next = record
        next.didShowFallbackNotice = true
        try? commit(next)
        return message
    }

    private func commit(_ next: Record) throws {
        guard healthy else { throw CloudAllowanceError.unavailable }
        do {
            try persist(next)
            record = next
        } catch {
            healthy = false
            throw CloudAllowanceError.unavailable
        }
    }

    private func persist(_ next: Record) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: fileURL, options: .atomic)
        let file = try FileHandle(forWritingTo: fileURL)
        defer { try? file.close() }
        try file.synchronize()
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private static func period(for date: Date) -> Int {
        let components = calendar.dateComponents([.year, .month], from: date)
        return components.year! * 100 + components.month!
    }

    private static func resetDate(after period: Int) -> Date {
        let date = calendar.date(from: DateComponents(year: period / 100, month: period % 100, day: 1))!
        return calendar.date(byAdding: .month, value: 1, to: date)!
    }
}
