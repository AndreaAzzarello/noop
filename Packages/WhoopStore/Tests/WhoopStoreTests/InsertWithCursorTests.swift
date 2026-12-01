import XCTest
import WhoopProtocol
@testable import WhoopStore

/// fork-perf: the offload chunk and its `strap_trim` cursor commit together.
final class InsertWithCursorTests: XCTestCase {

    func testRowsAndCursorLandTogether() async throws {
        let store = try await WhoopStore.inMemory()
        let streams = Streams(hr: [HRSample(ts: 1_750_000_000, bpm: 60), HRSample(ts: 1_750_000_001, bpm: 61)])
        let counts = try await store.insert(streams, deviceId: "d", cursorName: "strap_trim", cursorValue: 4242)
        XCTAssertEqual(counts.hr, 2)
        let cursor = try await store.cursor("strap_trim")
        XCTAssertEqual(cursor, 4242)
        let hr = try await store.hrSamples(deviceId: "d", from: 1_750_000_000, to: 1_750_000_010, limit: 10)
        XCTAssertEqual(hr.count, 2)
    }

    func testTheCursorOverwritesAndAnEmptyBatchStillWritesIt() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.setCursor("strap_trim", 1)
        try await store.insert(Streams(), deviceId: "d", cursorName: "strap_trim", cursorValue: 7)
        let cursor = try await store.cursor("strap_trim")
        XCTAssertEqual(cursor, 7)
    }

    func testAFailedInsertLeavesTheCursorWhereItWas() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.setCursor("strap_trim", 5)
        // A trigger that aborts the insert after the cursor-free statements ran: the whole transaction rolls back.
        try await store.syncWrite { db in
            try db.execute(sql: "CREATE TRIGGER failChunk BEFORE INSERT ON hrSample BEGIN SELECT RAISE(ABORT, 'no'); END")
        }
        do {
            try await store.insert(Streams(hr: [HRSample(ts: 1_750_000_000, bpm: 60)]), deviceId: "d",
                                   cursorName: "strap_trim", cursorValue: 99)
            XCTFail("the insert must throw")
        } catch {}
        let cursor = try await store.cursor("strap_trim")
        XCTAssertEqual(cursor, 5)
    }

    func testTheTwoStepFormGivesTheSameResult() async throws {
        let a = try await WhoopStore.inMemory(), b = try await WhoopStore.inMemory()
        let streams = Streams(hr: [HRSample(ts: 1_750_000_000, bpm: 60)])
        try await a.insert(streams, deviceId: "d", cursorName: "strap_trim", cursorValue: 11)
        try await b.insert(streams, deviceId: "d")
        try await b.setCursor("strap_trim", 11)
        let ca = try await a.cursor("strap_trim"), cb = try await b.cursor("strap_trim")
        XCTAssertEqual(ca, cb)
        let ha = try await a.hrFingerprint(deviceId: "d", from: 0, to: Int.max / 2)
        let hb = try await b.hrFingerprint(deviceId: "d", from: 0, to: Int.max / 2)
        XCTAssertEqual(ha.count, hb.count)
    }
}
