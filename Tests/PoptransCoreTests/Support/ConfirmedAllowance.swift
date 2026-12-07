import Foundation
import PoptransCore

extension CloudTranslationAllowanceStore {
    @MainActor
    static func testConfirmed() -> CloudTranslationAllowanceStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("poptrans-test-allowance-\(UUID().uuidString)")
        let store = CloudTranslationAllowanceStore(fileURL: url)
        try! store.setOpeningUsage(0)
        return store
    }
}
