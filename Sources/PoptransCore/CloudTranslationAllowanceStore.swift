import Darwin
import Foundation
import Observation

public enum CloudAllowanceError: Error, Sendable, Equatable, LocalizedError {
    case disabled
    case deferred
    case exhausted
    case insufficientRemaining(Int)
    case unavailable
    case invalidLimit
    case invalidOpeningUsage

    public var errorDescription: String? {
        switch self {
        case .disabled: "Google 翻译额度为零，已停用云端翻译。"
        case .deferred: "Google 翻译已暂停至下个账单月。"
        case .exhausted: "本月 Google 翻译额度已用完。"
        case let .insufficientRemaining(remaining): "本次翻译超过 Google 剩余的 \(remaining) 个字符。"
        case .unavailable: "无法读取或保存 Google 翻译额度，请检查本机存储后重新启动。"
        case .invalidLimit: "每月额度必须为 0 至 500,000 之间的整数。"
        case .invalidOpeningUsage: "校准字符数必须为非负整数。"
        }
    }
}

public enum OpeningUsageStatus: String, Codable, Sendable {
    case confirmed, deferred
}

public struct CloudAllowanceSnapshot: Equatable, Sendable {
    public let limit: Int
    public let openingUsage: Int
    public let used: Int
    public let openingUsageStatus: OpeningUsageStatus
    public let nextReset: Date
    public let isAvailable: Bool

    public var remaining: Int { max(0, limit - used) }
    public var progress: Double { limit > 0 ? min(1, Double(used) / Double(limit)) : 0 }
    public var isExhausted: Bool { limit > 0 && used >= limit }
    public var isNearLimit: Bool { limit > 0 && progress >= 0.9 }
}

/// Main-actor isolation serializes this store. A stable file lock serializes admissions
/// and Settings changes across running app instances.
@Observable
@MainActor
public final class CloudTranslationAllowanceStore {
    public nonisolated static let defaultLimit = 480_000
    public nonisolated static let maximumLimit = 500_000

    private enum PersistedStatus: String, Codable, Equatable {
        case required, confirmed, deferred
    }

    private struct Record: Codable, Equatable {
        var period: Int
        var limit: Int
        var openingUsage: Int
        var reserved: Int
        var status: PersistedStatus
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
            openingUsage: record.openingUsage,
            used: record.openingUsage + record.reserved,
            openingUsageStatus: record.status == .deferred ? .deferred : .confirmed,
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
        record = Record(period: Self.period(for: now()), limit: Self.defaultLimit, openingUsage: 0, reserved: 0, status: .confirmed)
        try? withCurrentRecord(createIfMissing: true) {}
    }

    /// Refresh the shared record and advance the month. A backwards clock change
    /// leaves the most recently observed billing period untouched.
    public func refresh() {
        try? withCurrentRecord {}
    }

    public func setLimit(_ limit: Int) throws {
        guard (0...Self.maximumLimit).contains(limit) else { throw CloudAllowanceError.invalidLimit }
        try withCurrentRecord {
            var next = record
            next.limit = limit
            try commit(next)
        }
    }

    /// Optionally calibrate prior or external usage for the current billing month without affecting local reservations.
    public func setOpeningUsage(_ usage: Int) throws {
        try withCurrentRecord {
            guard usage >= 0, !usage.addingReportingOverflow(record.reserved).overflow else {
                throw CloudAllowanceError.invalidOpeningUsage
            }
            var next = record
            next.openingUsage = usage
            next.status = .confirmed
            try commit(next)
        }
    }

    /// Reserve the exact Unicode scalar count before the caller dispatches the HTTP request.
    public func reserve(text: String) throws {
        try withCurrentRecord {
            guard record.limit > 0 else { throw CloudAllowanceError.disabled }
            if record.status == .deferred { throw CloudAllowanceError.deferred }
            let remaining = snapshot.remaining
            guard remaining > 0 else { throw CloudAllowanceError.exhausted }
            let count = text.unicodeScalars.count
            guard count <= remaining else { throw CloudAllowanceError.insufficientRemaining(remaining) }
            var next = record
            next.reserved += count
            try commit(next)
        }
    }

    /// Claim the first automatic allowance switch after a successful Apple result.
    /// The optional persisted field also accepts records from earlier versions.
    func claimFallbackNotice(error: CloudAllowanceError, nextReset: Date) -> String? {
        let message: String
        switch error {
        case .exhausted:
            message = "本月 Google 额度已用完，已切换到 Apple 本地翻译。"
        case let .insufficientRemaining(remaining):
            message = "本次翻译超过 Google 剩余的 \(remaining) 个字符，已使用 Apple 本地翻译。"
        default:
            return nil
        }
        return try? withCurrentRecord {
            guard snapshot.nextReset == nextReset, record.didShowFallbackNotice != true else { return nil }
            var next = record
            next.didShowFallbackNotice = true
            try commit(next)
            return message
        }
    }

    private func withCurrentRecord<T>(createIfMissing: Bool = false, _ action: () throws -> T) throws -> T {
        guard healthy else { throw CloudAllowanceError.unavailable }
        // Lock a sibling file whose inode does not change when the JSON file is replaced.
        // Keep the lock held across the read, any period reset, and the mutation.
        let descriptor: Int32
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            descriptor = open(fileURL.appendingPathExtension("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
            guard descriptor >= 0 else { throw CloudAllowanceError.unavailable }
        } catch {
            healthy = false
            throw CloudAllowanceError.unavailable
        }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else {
                healthy = false
                throw CloudAllowanceError.unavailable
            }
        }
        // Closing the descriptor releases the advisory lock.
        do {
            var current: Record
            do {
                current = try JSONDecoder().decode(Record.self, from: Data(contentsOf: fileURL))
                guard current.isValid else { throw CloudAllowanceError.unavailable }
            } catch let error as CocoaError where createIfMissing && error.code == .fileReadNoSuchFile {
                // Create the initial record only when the store is first initialized.
                current = record
                try persist(current)
            }

            let currentPeriod = Self.period(for: now())
            if currentPeriod > current.period {
                let next = Record(period: currentPeriod, limit: current.limit, openingUsage: 0, reserved: 0, status: .confirmed)
                try commit(next)
            } else if current.status == .required {
                // Auto-upgrade legacy unconfirmed records so cloud translation starts immediately at 0.
                current.status = .confirmed
                try commit(current)
            } else if record != current {
                record = current
            }
        } catch {
            healthy = false
            throw CloudAllowanceError.unavailable
        }
        return try action()
    }

    /// Keep this transaction inside the file lock. Never dispatch Google until it succeeds.
    private func commit(_ next: Record) throws {
        do {
            try persist(next)
            if record != next { record = next }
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
