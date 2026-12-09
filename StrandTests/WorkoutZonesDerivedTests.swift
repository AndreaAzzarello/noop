import XCTest
import WhoopStore
@testable import Strand

/// fork: the Workouts-list HR Zones summary falls back to strap-derived minutes per session.
final class WorkoutZonesDerivedTests: XCTestCase {

    private let fp: UInt32 = 42

    private func row(_ start: Int, zones: String? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: start + 1_800, sport: "Running", source: "manual",
                   durationS: 1_800, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                   distanceM: nil, zonesJSON: zones, notes: nil, steps: nil)
    }

    private let importJSON = #"{"z1":0,"z2":0,"z3":100,"z4":0,"z5":0}"#

    private func derivedKey(_ r: WorkoutRow, fp: UInt32? = nil) -> String {
        WorkoutZonesDerived.key(startTs: r.startTs, endTs: r.endTs, fingerprint: fp ?? self.fp)
    }

    func testWithoutImportOrDerivedThereIsNoSummary() {
        XCTAssertNil(WorkoutZonesDerived.summary(from: [row(1_000)], derived: [:], fingerprint: fp))
    }

    func testStrapOnlyUsesDerivedMinutes() {
        let r = row(1_000)
        let out = WorkoutZonesDerived.summary(from: [r], derived: [derivedKey(r): [1, 2, 3, 4, 5]],
                                              fingerprint: fp)
        XCTAssertEqual(out?.origin, .strap)
        XCTAssertEqual(out?.summary.minutes, [1, 2, 3, 4, 5])
        XCTAssertEqual(out?.summary.sessionsWithZones, 1)
    }

    func testImportWinsOverDerivedForTheSameSession() {
        let r = row(1_000, zones: importJSON)
        let out = WorkoutZonesDerived.summary(from: [r], derived: [derivedKey(r): [30, 0, 0, 0, 0]],
                                              fingerprint: fp)
        XCTAssertEqual(out?.origin, .imported)
        XCTAssertEqual(out?.summary.minutes[2] ?? 0, 30, accuracy: 0.0001)
        XCTAssertEqual(out?.summary.minutes[0] ?? -1, 0, accuracy: 0.0001)
    }

    func testMixedSumsBothAndCountsBoth() {
        let imported = row(1_000, zones: importJSON)
        let strap = row(5_000)
        let out = WorkoutZonesDerived.summary(from: [imported, strap],
                                              derived: [derivedKey(strap): [10, 0, 0, 0, 0]],
                                              fingerprint: fp)
        XCTAssertEqual(out?.origin, .mixed)
        XCTAssertEqual(out?.summary.sessionsWithZones, 2)
        XCTAssertEqual(out?.summary.minutes[0] ?? 0, 10, accuracy: 0.0001)
        XCTAssertEqual(out?.summary.minutes[2] ?? 0, 30, accuracy: 0.0001)
    }

    func testADerivedEntryFromAnotherFingerprintIsIgnored() {
        let r = row(1_000)
        let out = WorkoutZonesDerived.summary(from: [r], derived: [derivedKey(r, fp: 7): [1, 1, 1, 1, 1]],
                                              fingerprint: fp)
        XCTAssertNil(out)
    }

    func testRowsToDeriveSkipsImportedAndTriedAndIsNewestFirstAndCapped() {
        let imported = row(9_000, zones: importJSON)
        let a = row(1_000), b = row(2_000), c = row(3_000)
        let todo = WorkoutZonesDerived.rowsToDerive(from: [imported, a, b, c], tried: [derivedKey(b)],
                                                    fingerprint: fp, limit: 5)
        XCTAssertEqual(todo.map(\.startTs), [3_000, 1_000])
        let capped = WorkoutZonesDerived.rowsToDerive(from: [a, b, c], tried: [], fingerprint: fp, limit: 2)
        XCTAssertEqual(capped.map(\.startTs), [3_000, 2_000])
    }

    func testTriedKeysDependOnTheFingerprint() {
        let a = row(1_000)
        let todo = WorkoutZonesDerived.rowsToDerive(from: [a], tried: [derivedKey(a, fp: 7)], fingerprint: fp)
        XCTAssertEqual(todo.count, 1)
    }
}
