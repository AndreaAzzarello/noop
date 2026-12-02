import XCTest
import GRDB
import WhoopProtocol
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

    #if canImport(SQLite3)
    func testAnInsertRaisesTheWalPagesWrittenTotal() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await WhoopStore(path: dir.appendingPathComponent("whoop.sqlite").path)
        let before = await store.walPagesWrittenTotal()
        _ = try await store.insert(Streams(hr: [HRSample(ts: 1_700_000_000, bpm: 60)]), deviceId: "d")
        let after = await store.walPagesWrittenTotal()
        XCTAssertGreaterThan(after, before)
    }
    #endif
}
