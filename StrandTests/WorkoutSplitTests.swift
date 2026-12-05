import XCTest
import Foundation
import WhoopProtocol
import WhoopStore
@testable import Strand

/// Synthetic rows and heart rate only. The tournament-shaped case at the end follows a day saved as one long row.
@MainActor
final class WorkoutSplitTests: XCTestCase {

    private let t0 = 1_800_000_000
    private let deviceId = "my-whoop"

    private func row(_ startMin: Int, _ endMin: Int, sport: String = "Karate", source: String = "manual",
                     kcal: Double? = 600, avg: Int? = 95, max: Int? = 180, strain: Double? = 40,
                     distance: Double? = 1_000, notes: String? = "keep me", steps: Int? = 900,
                     zones: String? = "{\"z\":1}") -> WorkoutRow {
        WorkoutRow(startTs: t0 + startMin * 60, endTs: t0 + endMin * 60, sport: sport, source: source,
                   durationS: Double((endMin - startMin) * 60), energyKcal: kcal, avgHr: avg, maxHr: max,
                   strain: strain, distanceM: distance, zonesJSON: zones, notes: notes, steps: steps)
    }

    /// 1 Hz readings from minute `a` to `b` inclusive at a constant rate.
    private func hr(_ a: Int, _ b: Int, bpm: Int) -> [HRSample] {
        (a * 60...b * 60).map { HRSample(ts: t0 + $0, bpm: bpm) }
    }

    // MARK: Which rows can be split, and where

    func testCutRangeLeavesAMinuteOnEachSide() {
        let r = row(0, 60)
        XCTAssertEqual(WorkoutSplit.cutRange(for: r), (r.startTs + 60)...(r.endTs - 60))
        XCTAssertNotNil(WorkoutSplit.cutRange(for: row(0, 2)))
        XCTAssertNil(WorkoutSplit.cutRange(for: row(0, 1)), "no room for two parts of a minute")
    }

    func testImportedHistoryCanNeverBeSplit() {
        for source in ["my-whoop", "apple-health", "apple_health", "lifting", "activity-file"] {
            let r = row(0, 60, source: source)
            XCTAssertFalse(WorkoutMerge.isMergeable(r), "\(source) must classify as imported")
            XCTAssertNil(WorkoutSplit.cutRange(for: r), source)
            XCTAssertNil(WorkoutSplit.split(row: r, at: r.startTs + 1_800, samples: []), source)
        }
    }

    func testTheCutMustLieInsideTheAllowedRange() {
        let r = row(0, 60)
        XCTAssertNil(WorkoutSplit.split(row: r, at: r.startTs + 59, samples: []))
        XCTAssertNil(WorkoutSplit.split(row: r, at: r.endTs - 59, samples: []))
        XCTAssertNotNil(WorkoutSplit.split(row: r, at: r.startTs + 60, samples: []))
        XCTAssertNotNil(WorkoutSplit.split(row: r, at: r.endTs - 60, samples: []))
    }

    // MARK: The two rows

    func testPartsTileTheOriginalAndKeepItsKeyOnTheFirst() throws {
        let r = row(0, 90)
        let cut = r.startTs + 40 * 60
        let (first, second) = try XCTUnwrap(WorkoutSplit.split(row: r, at: cut, samples: []))
        XCTAssertEqual(first.startTs, r.startTs)
        XCTAssertEqual(first.sport, r.sport, "the first part keeps the original natural key")
        XCTAssertEqual(first.endTs, cut)
        XCTAssertEqual(second.startTs, cut)
        XCTAssertEqual(second.endTs, r.endTs)
        XCTAssertEqual(second.sport, r.sport)
        XCTAssertEqual(first.source, "manual")
        XCTAssertEqual(second.source, "manual")
        XCTAssertEqual((first.durationS ?? 0) + (second.durationS ?? 0), r.durationS ?? -1)
    }

    func testNotesDistanceAndStepsStayOnTheFirstPartOnly() throws {
        let r = row(0, 60)
        let (first, second) = try XCTUnwrap(WorkoutSplit.split(row: r, at: r.startTs + 1_800, samples: []))
        XCTAssertEqual(first.notes, "keep me")
        XCTAssertEqual(first.distanceM, 1_000)
        XCTAssertEqual(first.steps, 900)
        XCTAssertNil(second.notes)
        XCTAssertNil(second.distanceM)
        XCTAssertNil(second.steps)
        XCTAssertNil(first.zonesJSON)
        XCTAssertNil(second.zonesJSON)
    }

    func testMetricsComeFromEachPartsOwnReadings() throws {
        let r = row(0, 60)
        let cut = r.startTs + 30 * 60
        // 100 bpm for the first half, 160 with a peak of 175 for the second.
        var samples = hr(0, 29, bpm: 100)
        samples += hr(30, 60, bpm: 160)
        samples.append(HRSample(ts: t0 + 45 * 60 + 5, bpm: 175))
        let (first, second) = try XCTUnwrap(WorkoutSplit.split(row: r, at: cut, samples: samples))
        XCTAssertEqual(first.avgHr, 100)
        XCTAssertEqual(first.maxHr, 100)
        XCTAssertEqual(second.avgHr, 160)
        XCTAssertEqual(second.maxHr, 175)
        // Calories and Effort are left for the rescore to compute from each part's readings.
        XCTAssertNil(first.energyKcal)
        XCTAssertNil(second.energyKcal)
        XCTAssertNil(first.strain)
        XCTAssertNil(second.strain)
    }

    func testAPartWithoutReadingsKeepsTheOriginalFiguresAndSharesCaloriesByDuration() throws {
        let r = row(0, 60)
        // Readings only in the first half: the second has none.
        let (first, second) = try XCTUnwrap(WorkoutSplit.split(row: r, at: r.startTs + 20 * 60,
                                                              samples: hr(0, 19, bpm: 120)))
        XCTAssertEqual(first.avgHr, 120)
        XCTAssertNil(first.energyKcal)
        XCTAssertEqual(second.avgHr, 95, "no readings: the original average stays")
        XCTAssertEqual(second.maxHr, 180)
        XCTAssertEqual(try XCTUnwrap(second.energyKcal), 600 * 40.0 / 60.0, accuracy: 0.001)
        XCTAssertNil(second.strain)
    }

    func testNoReadingsAtAllSharesCaloriesInProportion() throws {
        let r = row(0, 60)
        let (first, second) = try XCTUnwrap(WorkoutSplit.split(row: r, at: r.startTs + 15 * 60, samples: []))
        let firstKcal = try XCTUnwrap(first.energyKcal)
        let secondKcal = try XCTUnwrap(second.energyKcal)
        XCTAssertEqual(firstKcal + secondKcal, 600, accuracy: 0.001)
        XCTAssertEqual(first.avgHr, 95)
        XCTAssertEqual(second.maxHr, 180)
    }

    func testALegacyDetectedRowBecomesNamedManualParts() throws {
        let r = row(0, 60, sport: "detected", source: "my-whoop-noop")
        guard WorkoutMerge.isMergeable(r) else { return XCTFail("fixture must classify as detected") }
        let (first, second) = try XCTUnwrap(WorkoutSplit.split(row: r, at: r.startTs + 1_800, samples: []))
        XCTAssertEqual(first.sport, "Activity")
        XCTAssertEqual(second.sport, "Activity")
        XCTAssertEqual(first.source, "manual")
    }

    // MARK: The day that prompted this

    func testALongRowCutTwiceBecomesThreeContiguousRowsAndKeepsEveryReading() throws {
        // A 172-minute row, cut inside two rests: three rows that tile it, with no reading lost.
        let r = row(0, 172)
        var samples = hr(0, 30, bpm: 110)
        samples += hr(31, 80, bpm: 85)
        samples += hr(81, 172, bpm: 140)
        let cut1 = r.startTs + 40 * 60, cut2 = r.startTs + 95 * 60
        let (a, rest) = try XCTUnwrap(WorkoutSplit.split(row: r, at: cut1, samples: samples))
        let (b, c) = try XCTUnwrap(WorkoutSplit.split(row: rest, at: cut2, samples: samples))
        XCTAssertEqual([a.startTs, b.startTs, c.startTs], [r.startTs, cut1, cut2])
        XCTAssertEqual([a.endTs, b.endTs, c.endTs], [cut1, cut2, r.endTs])
        XCTAssertEqual([a, b, c].reduce(0) { $0 + ($1.durationS ?? 0) }, r.durationS ?? -1)
        // Every reading falls inside some part's span.
        let covered = samples.filter { s in [a, b, c].contains { s.ts >= $0.startTs && s.ts <= $0.endTs } }
        XCTAssertEqual(covered.count, samples.count)
        let restAvg = try XCTUnwrap(b.avgHr)
        let effortAvg = try XCTUnwrap(c.avgHr)
        XCTAssertLessThan(restAvg, effortAvg, "the rest part is calmer than the effort")
    }

    // MARK: Repository

    private func makeRepo(rows: [WorkoutRow], samples: [HRSample]) async throws -> (Repository, WhoopStore) {
        let store = try await WhoopStore.inMemory()
        _ = try await store.insert(Streams(hr: samples), deviceId: deviceId)
        _ = try await store.upsertWorkouts(rows, deviceId: deviceId)
        let repo = Repository(deviceId: deviceId)
        repo.setStoreForTesting(store)
        return (repo, store)
    }

    private func stored(_ store: WhoopStore) async throws -> [WorkoutRow] {
        try await store.workouts(deviceId: deviceId, from: 0, to: Int.max / 2, limit: 100)
            .sorted { $0.startTs < $1.startTs }
    }

    func testSplitWorkoutWritesTheSecondPartAndUpdatesTheFirstOnItsKey() async throws {
        let r = row(0, 60)
        let (repo, store) = try await makeRepo(rows: [r], samples: hr(0, 60, bpm: 130))
        let cut = r.startTs + 25 * 60

        let ok = await repo.splitWorkout(r, at: cut)
        let rows = try await stored(store)

        XCTAssertTrue(ok)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.map(\.startTs), [r.startTs, cut])
        XCTAssertEqual(rows.map(\.endTs), [cut, r.endTs])
        XCTAssertEqual(rows.map(\.sport), ["Karate", "Karate"])
        XCTAssertEqual(rows[0].notes, "keep me")
        XCTAssertEqual(rows[0].avgHr, 130)
    }

    func testSplitWorkoutRefusesWhenTheSecondPartsKeyIsTaken() async throws {
        let r = row(0, 60)
        let cut = r.startTs + 25 * 60
        let other = WorkoutRow(startTs: cut, endTs: cut + 600, sport: "Karate", source: "manual", durationS: 600,
                               energyKcal: 50, avgHr: 100, maxHr: 120, strain: nil, distanceM: nil,
                               zonesJSON: nil, notes: "other", steps: nil)
        let (repo, store) = try await makeRepo(rows: [r, other], samples: hr(0, 60, bpm: 130))
        let before = try await stored(store)

        let ok = await repo.splitWorkout(r, at: cut)

        XCTAssertFalse(ok)
        let after = try await stored(store)
        XCTAssertEqual(after, before, "a refused split must change nothing, and never overwrite the other workout")
    }

    func testSplitWorkoutRefusesAnOutOfRangeCutAndAnImportedRow() async throws {
        let r = row(0, 60)
        let (repo, store) = try await makeRepo(rows: [r], samples: hr(0, 60, bpm: 130))
        let outside = await repo.splitWorkout(r, at: r.endTs - 10)
        XCTAssertFalse(outside)
        let imported = row(100, 160, source: "apple-health")
        let importedOK = await repo.splitWorkout(imported, at: imported.startTs + 1_800)
        XCTAssertFalse(importedOK)
        let rows = try await stored(store)
        XCTAssertEqual(rows, [r])
    }
}
