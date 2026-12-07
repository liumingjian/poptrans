import Foundation
import Testing
import PoptransCore

@Suite("Cloud Translation Allowance storage")
@MainActor
struct CloudTranslationAllowanceTests {
    @Test("A new counter starts automatically at zero and legacy unconfirmed records auto-upgrade")
    func startsAutomaticallyAndUpgradesLegacyRequiredRecord() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = CloudTranslationAllowanceStore(fileURL: url)
        #expect(store.snapshot.limit == 480_000)
        #expect(store.snapshot.openingUsageStatus == .confirmed)
        #expect(store.snapshot.openingUsage == 0)
        #expect(store.snapshot.used == 0)
        try store.reserve(text: "Hello")
        #expect(store.snapshot.used == 5)
        let relaunched = CloudTranslationAllowanceStore(fileURL: url)
        #expect(relaunched.snapshot.used == 5)
        #expect(relaunched.snapshot.remaining == 479_995)

        // Legacy on-disk records written with status "required" must auto-upgrade without blocking.
        let legacyURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: legacyURL) }
        let formatter = ISO8601DateFormatter()
        let fixedNow = formatter.date(from: "2026-12-07T02:00:00Z")!
        let legacyJSON = #"{"status":"required","period":202612,"openingUsage":0,"limit":250000,"reserved":0}"#
        try Data(legacyJSON.utf8).write(to: legacyURL)
        let upgraded = CloudTranslationAllowanceStore(fileURL: legacyURL, now: { fixedNow })
        #expect(upgraded.snapshot.openingUsageStatus == .confirmed)
        #expect(upgraded.snapshot.limit == 250_000)
        try upgraded.reserve(text: "Hello")
        #expect(upgraded.snapshot.used == 5)
        #expect(upgraded.snapshot.remaining == 249_995)
    }

    @Test("Optional calibration updates opening usage reversibly while preserving local reservations")
    func optionalCalibrationPreservesReservations() throws {
        let store = CloudTranslationAllowanceStore.testConfirmed()
        try store.setLimit(100)
        try store.reserve(text: "0123456789")
        #expect(store.snapshot.used == 10)
        #expect(store.snapshot.openingUsage == 0)

        try store.setOpeningUsage(85)
        #expect(store.snapshot.openingUsage == 85)
        #expect(store.snapshot.used == 95)
        #expect(store.snapshot.remaining == 5)
        #expect(store.snapshot.isNearLimit)

        // Calibration can be corrected or cleared back to 0 without losing reserved characters.
        try store.setOpeningUsage(0)
        #expect(store.snapshot.openingUsage == 0)
        #expect(store.snapshot.used == 10)
        #expect(store.snapshot.remaining == 90)

        #expect(throws: CloudAllowanceError.invalidOpeningUsage) { try store.setOpeningUsage(-1) }
        #expect(throws: CloudAllowanceError.invalidOpeningUsage) { try store.setOpeningUsage(Int.max) }
    }
}

extension CloudTranslationAllowanceTests {
    @Test("Exact Unicode code-point allowance admits only complete requests")
    func exactCodePointBoundary() throws {
        let store = CloudTranslationAllowanceStore.testConfirmed()
        try store.setLimit(100)
        let prefix = "e\u{301} 中! 👨‍👩‍👧‍👦"
        let text = prefix + String(repeating: "x", count: 87)
        #expect(text.unicodeScalars.count == 100)
        #expect(throws: CloudAllowanceError.insufficientRemaining(100)) {
            try store.reserve(text: text + "x")
        }
        #expect(store.snapshot.used == 0)
        try store.reserve(text: text)
        #expect(store.snapshot.used == 100)
        #expect(store.snapshot.isExhausted)
        #expect(store.snapshot.isNearLimit)
    }

    @Test("Limit changes preserve opening usage and reservations")
    func limitChangesPreserveUsage() throws {
        let store = CloudTranslationAllowanceStore.testConfirmed()
        try store.reserve(text: String(repeating: "a", count: 90))
        try store.setLimit(100)
        #expect(store.snapshot.isNearLimit)
        #expect(!store.snapshot.isExhausted)
        try store.setLimit(89)
        #expect(store.snapshot.isExhausted)
        try store.setLimit(0)
        #expect(throws: CloudAllowanceError.disabled) { try store.reserve(text: "hi") }
        #expect(store.snapshot.used == 90)
        #expect(throws: CloudAllowanceError.invalidLimit) { try store.setLimit(500_001) }
        #expect(throws: CloudAllowanceError.invalidLimit) { try store.setLimit(-1) }
        try store.setLimit(500_000)
        #expect(store.snapshot.remaining == 499_910)
    }

    @Test("Legacy deferred record and calibrated usage reset at Pacific midnight with daylight saving and never reset backwards")
    func deferredAndPacificMonth() throws {
        let formatter = ISO8601DateFormatter()
        var now = formatter.date(from: "2026-03-01T07:59:59Z")!
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let legacyDeferredJSON = #"{"status":"deferred","period":202602,"openingUsage":0,"limit":100,"reserved":0}"#
        try Data(legacyDeferredJSON.utf8).write(to: url)
        let store = CloudTranslationAllowanceStore(fileURL: url, now: { now })
        #expect(store.snapshot.nextReset == formatter.date(from: "2026-03-01T08:00:00Z"))
        #expect(throws: CloudAllowanceError.deferred) { try store.reserve(text: "hello") }
        now = formatter.date(from: "2026-03-01T08:00:00Z")!
        store.refresh()
        #expect(store.snapshot.openingUsageStatus == .confirmed)
        #expect(store.snapshot.nextReset == formatter.date(from: "2026-04-01T07:00:00Z"))
        try store.setOpeningUsage(10)
        try store.reserve(text: "hello")
        #expect(store.snapshot.used == 15)
        now = formatter.date(from: "2026-03-01T07:59:59Z")!
        store.refresh()
        #expect(store.snapshot.used == 15)
        now = formatter.date(from: "2026-04-01T06:59:59Z")!
        store.refresh()
        #expect(store.snapshot.used == 15)
        now = formatter.date(from: "2026-04-01T07:00:00Z")!
        store.refresh()
        #expect(store.snapshot.used == 0)
        #expect(store.snapshot.openingUsage == 0)
        #expect(store.snapshot.limit == 100)
    }

    @Test("Corrupt records and persistence failures block cloud admission")
    func storageFailureClosesAdmission() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("invalid JSON".utf8).write(to: url)
        let corrupt = CloudTranslationAllowanceStore(fileURL: url)
        #expect(!corrupt.snapshot.isAvailable)
        #expect(throws: CloudAllowanceError.unavailable) { try corrupt.reserve(text: "hi") }
        #expect(throws: CloudAllowanceError.unavailable) { try corrupt.setOpeningUsage(0) }

        try FileManager.default.removeItem(at: url)
        let store = CloudTranslationAllowanceStore(fileURL: url)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        #expect(throws: CloudAllowanceError.unavailable) { try store.reserve(text: "hi") }
        #expect(!store.snapshot.isAvailable)
        #expect(throws: CloudAllowanceError.unavailable) { try store.reserve(text: "hi") }
    }

    @Test("Concurrent admissions on the shared store cannot exceed the allowance")
    func concurrentAdmissions() async throws {
        let store = CloudTranslationAllowanceStore.testConfirmed()
        try store.setLimit(100)
        let successful = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
            for _ in 0..<30 {
                group.addTask {
                    do {
                        try await store.reserve(text: "0123456789")
                        return true
                    } catch {
                        return false
                    }
                }
            }
            var count = 0
            for await admitted in group where admitted { count += 1 }
            return count
        }
        #expect(successful == 10)
        #expect(store.snapshot.used == 100)
    }
}

extension CloudTranslationAllowanceTests {
    @Test("Two running stores cannot reserve the same remaining allowance or overwrite usage")
    func sharedFileAdmissions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("allowance.json")
        let first = CloudTranslationAllowanceStore(fileURL: url)
        try first.setLimit(10)
        let second = CloudTranslationAllowanceStore(fileURL: url)
        try first.reserve(text: "123456")
        #expect(throws: CloudAllowanceError.insufficientRemaining(4)) {
            try second.reserve(text: "123456")
        }
        try second.setLimit(20)
        try first.reserve(text: "1234567890")
        second.refresh()
        #expect(second.snapshot.limit == 20)
        #expect(second.snapshot.used == 16)
        #expect(CloudTranslationAllowanceStore(fileURL: url).snapshot.used == 16)
    }
}
