import Foundation
import PoptransCore

extension CloudTranslationAllowanceStore {
    @MainActor
    static func testConfirmed() -> CloudTranslationAllowanceStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("poptrans-test-allowance-\(UUID().uuidString)")
        return CloudTranslationAllowanceStore(fileURL: url)
    }
}
