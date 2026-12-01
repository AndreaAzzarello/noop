import XCTest
import GRDB
@testable import WhoopStore

/// The session low-water mark the re-score uses to skip per-night fingerprints: what it reports as new, and when it
/// refuses to prove anything.
final class ScoringLowWaterTests: XCTestCase {

    private func hr(_ store: WhoopStore, _ ts: Int, device: String = "d") async throws {
        try await store.syncWrite { db in
            try db.execute(sql: "INSERT OR IGNORE INTO hrSample (deviceId, ts, bpm) VALUES (?, ?, 60)", arguments: [device, ts])
        }
    }

    func testNothingNewReportsMax() async throws {
        let store = try await WhoopStore.inMemory()
        try await hr(store, 100)
        let base = try await store.scoringReuseSnapshot()
        let low = try await store.scoringLowWater(since: base)
        XCTAssertEqual(low, Int.max)
    }

    func testLowWaterIsTheOldestNewRowAcrossTables() async throws {
        let store = try await WhoopStore.inMemory()
        try await hr(store, 100)
        let base = try await store.scoringReuseSnapshot()
        try await hr(store, 500)
        try await hr(store, 300, device: "other")
        try await store.syncWrite { db in
            try db.execute(sql: "INSERT INTO event (deviceId, ts, kind, payloadJSON) VALUES ('d', 250, 'k', '{}')")
        }
        let low = try await store.scoringLowWater(since: base)
        XCTAssertEqual(low, 250)
    }

    func testAConflictingInsertIsNotNew() async throws {
        let store = try await WhoopStore.inMemory()
        try await hr(store, 100)
        let base = try await store.scoringReuseSnapshot()
        try await hr(store, 100) // OR IGNORE: no row lands
        let low = try await store.scoringLowWater(since: base)
        XCTAssertEqual(low, Int.max)
    }

    func testAnUpdateOrADeleteOnAScoredStreamRefusesToProve() async throws {
        for statement in ["UPDATE rrInterval SET tsSuspect = 1 WHERE deviceId = 'd'",
                          "DELETE FROM hrSample WHERE ts = 100",
                          "DELETE FROM hrSample"] { // the whole-table form must be seen too
            let store = try await WhoopStore.inMemory()
            try await hr(store, 100)
            try await store.syncWrite { db in
                try db.execute(sql: "INSERT INTO rrInterval (deviceId, ts, ord, rrMs) VALUES ('d', 100, 0, 800)")
            }
            let base = try await store.scoringReuseSnapshot()
            try await store.syncWrite { db in try db.execute(sql: statement) }
            let low = try await store.scoringLowWater(since: base)
            XCTAssertNil(low, statement)
        }
    }

    func testAnUnrelatedTableDoesNotMoveTheEpoch() async throws {
        let store = try await WhoopStore.inMemory()
        try await hr(store, 100)
        let base = try await store.scoringReuseSnapshot()
        try await store.syncWrite { db in try db.execute(sql: "DELETE FROM pairedDevice") }
        let low = try await store.scoringLowWater(since: base)
        XCTAssertEqual(low, Int.max)
    }

    func testARolledBackDeleteDoesNotMoveTheEpoch() async throws {
        let store = try await WhoopStore.inMemory()
        try await hr(store, 100)
        let base = try await store.scoringReuseSnapshot()
        do {
            try await store.syncWrite { db in
                try db.execute(sql: "DELETE FROM hrSample")
                throw NSError(domain: "rollback", code: 1)
            }
        } catch {}
        let low = try await store.scoringLowWater(since: base)
        XCTAssertEqual(low, Int.max)
    }

    func testNoBaseOrAnotherStoreCannotBeProven() async throws {
        let a = try await WhoopStore.inMemory()
        let b = try await WhoopStore.inMemory()
        let none = try await a.scoringLowWater(since: nil)
        XCTAssertNil(none)
        let snapshotOfA = try await a.scoringReuseSnapshot()
        let crossed = try await b.scoringLowWater(since: snapshotOfA)
        XCTAssertNil(crossed)
    }

    func testStaticFingerprintFollowsTheRegistryAndTheRRTag() async throws {
        let store = try await WhoopStore.inMemory()
        let before = try await store.dayStreamStaticFingerprint(deviceId: "d")
        try await store.syncWrite { db in
            try db.execute(sql: "INSERT INTO rrInterval (deviceId, ts, ord, rrMs, srcChannel) VALUES ('d', 100, 0, 800, 5)")
        }
        let after = try await store.dayStreamStaticFingerprint(deviceId: "d")
        XCTAssertNotEqual(before, after)
        XCTAssertTrue(after.contains("ownerTagged1"))
        let full = try await store.dayStreamFingerprint(deviceId: "d", from: 0, to: 1000)
        XCTAssertTrue(full.hasSuffix(after), "the static part is exactly the tail the full fingerprint carries")
    }

    /// Oracle: after any mix of inserts, every window that ends before the reported low-water mark has exactly the
    /// fingerprints it had at the snapshot. This is the property the skip relies on; the windows at or past the mark
    /// are allowed to change, and the test checks the fixture actually moves some of them.
    func testWindowsBelowTheLowWaterKeepTheirFingerprints() async throws {
        var rng = SplitMixInTest(seed: 0x10EA7E4)
        var movedAtOrAbove = 0
        var checkedBelow = 0
        for _ in 0..<12 {
            let store = try await WhoopStore.inMemory()
            let base = 1_790_000_000
            try await store.seedFingerprintRowsInTest(rng: &rng, base: base, beats: 3_000)
            let snapshot = try await store.scoringReuseSnapshot()
            let windows: [(Int, Int)] = (0..<6).map { i in
                let from = base - 3_600 + i * 20_000
                return (from, from + 54 * 3_600 / 3)
            }
            var before: [String] = []
            for (from, to) in windows {
                let hrFp = try await store.hrFingerprint(deviceId: "my-whoop", from: from, to: to)
                let sFp = try await store.dayStreamFingerprint(deviceId: "my-whoop", from: from, to: to)
                before.append("\(hrFp.count):\(hrFp.maxTs)|\(sFp)")
            }
            let newest = base + 150_000
            for _ in 0..<(1 + Int(rng.next() % 6)) {
                let ts = newest + Int(rng.next() % 90_000)
                let pick = Int(rng.next() % 3)
                try await store.syncWrite { db in
                    switch pick {
                    case 0: try db.execute(sql: "INSERT OR IGNORE INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', ?, 61)", arguments: [ts])
                    case 1: try db.execute(sql: "INSERT OR IGNORE INTO event (deviceId, ts, kind, payloadJSON) VALUES ('my-whoop', ?, 'k', '{}')", arguments: [ts])
                    default: try db.execute(sql: "INSERT OR IGNORE INTO rrInterval (deviceId, ts, ord, rrMs) VALUES ('my-whoop', ?, 0, 800)", arguments: [ts])
                    }
                }
            }
            let low = try await store.scoringLowWater(since: snapshot)
            let lowWater = try XCTUnwrap(low)
            for (index, (from, to)) in windows.enumerated() {
                let hrFp = try await store.hrFingerprint(deviceId: "my-whoop", from: from, to: to)
                let sFp = try await store.dayStreamFingerprint(deviceId: "my-whoop", from: from, to: to)
                let after = "\(hrFp.count):\(hrFp.maxTs)|\(sFp)"
                if to < lowWater { checkedBelow += 1; XCTAssertEqual(after, before[index], "window \(index) below the low-water changed") }
                else if after != before[index] { movedAtOrAbove += 1 }
            }
        }
        XCTAssertGreaterThan(checkedBelow, 0)
        XCTAssertGreaterThan(movedAtOrAbove, 0, "the fixture never moved a window at or above the mark, so the oracle proved little")
    }
}
