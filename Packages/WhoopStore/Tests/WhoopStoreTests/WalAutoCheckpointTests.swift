import XCTest
import GRDB
@testable import WhoopStore

final class WalAutoCheckpointTests: XCTestCase {
    func testAFileStoreCheckpointsEveryFourThousandPages() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await WhoopStore(path: dir.appendingPathComponent("whoop.sqlite").path)
        let pages = try await store.syncWrite { db in try Int.fetchOne(db, sql: "PRAGMA wal_autocheckpoint") }
        XCTAssertEqual(pages, 4000)
        XCTAssertEqual(WhoopStore.walAutoCheckpointPages, 4000)
    }
}
