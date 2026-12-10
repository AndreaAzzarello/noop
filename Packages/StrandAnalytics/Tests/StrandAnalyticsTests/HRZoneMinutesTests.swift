import XCTest
import WhoopProtocol
@testable import StrandAnalytics

final class HRZoneMinutesTests: XCTestCase {

    // maxHR 200 -> zone lower bounds 100/120/140/160/180.
    private let zs = HRZones.zones(maxHR: 200)

    private func steady(bpm: Int, minutes: Int, startTs: Int = 0) -> [HRSample] {
        (0..<(minutes * 60)).map { HRSample(ts: startTs + $0, bpm: bpm) }
    }

    // MARK: day minutes

    func testDayMinutesLandInTheRightZone() {
        let m = HRZoneMinutes.dayMinutes(hr: steady(bpm: 130, minutes: 10), zoneSet: zs)
        XCTAssertEqual(m.count, 5)
        XCTAssertEqual(m[1], 10, accuracy: 0.05)   // 130 bpm = zone 2
        XCTAssertEqual(m[0] + m[2] + m[3] + m[4], 0, accuracy: 1e-9)
    }

    func testNoHeartRateGivesFiveZeros() {
        XCTAssertEqual(HRZoneMinutes.dayMinutes(hr: [], zoneSet: zs), [0, 0, 0, 0, 0])
    }

    func testSeveralWorkoutsInOneDayAreAllCounted() {
        // Morning 20 min zone 3, evening 15 min zone 5, hours of nothing in between (gap > 300 s).
        let am = steady(bpm: 150, minutes: 20, startTs: 6 * 3600)
        let pm = steady(bpm: 185, minutes: 15, startTs: 18 * 3600)
        let m = HRZoneMinutes.dayMinutes(hr: am + pm, zoneSet: zs)
        XCTAssertEqual(m[2], 20, accuracy: 0.1)
        XCTAssertEqual(m[4], 15, accuracy: 0.1)
        XCTAssertEqual(HRZoneMinutes.lowMinutes(m), 20, accuracy: 0.1)
        XCTAssertEqual(HRZoneMinutes.highMinutes(m), 15, accuracy: 0.1)
    }

    func testDayMinutesAgreeWithTheWorkoutFunctionPerZone() {
        // A workout window is a subset of the day: its zone minutes can never exceed the day's.
        let day = steady(bpm: 130, minutes: 30) + steady(bpm: 170, minutes: 30, startTs: 4000)
        let workout = Array(day.filter { $0.ts >= 4000 })
        let d = HRZoneMinutes.dayMinutes(hr: day, zoneSet: zs)
        let w = HRZones.timeInZone(workout, zoneSet: zs).seconds.map { $0 / 60 }
        for i in 0..<5 { XCTAssertLessThanOrEqual(w[i], d[i] + 1e-9) }
    }

    func testLowerBoundBelongsToTheUpperZoneLikeTheWorkoutDetail() {
        // 120 bpm is exactly zone 2's lower edge.
        let m = HRZoneMinutes.dayMinutes(hr: steady(bpm: 120, minutes: 5), zoneSet: zs)
        XCTAssertGreaterThan(m[1], 0)
        XCTAssertEqual(m[0], 0, accuracy: 1e-9)
    }

    // MARK: fingerprint

    func testFingerprintIsStableAndSensitiveToTheDefinition() {
        XCTAssertEqual(HRZoneMinutes.fingerprint(zs), HRZoneMinutes.fingerprint(HRZones.zones(maxHR: 200)))
        XCTAssertNotEqual(HRZoneMinutes.fingerprint(zs), HRZoneMinutes.fingerprint(HRZones.zones(maxHR: 190)))
        let custom = HRZones.zones(maxHR: 200, customLowerBounds: [95, 120, 140, 160, 180])
        XCTAssertNotEqual(HRZoneMinutes.fingerprint(zs), HRZoneMinutes.fingerprint(custom))
    }

    // MARK: series keys

    func testForkKeysAreRecognisedByPrefix() {
        for k in HRZoneMinutes.minuteKeys + [HRZoneMinutes.fingerprintKey] {
            XCTAssertTrue(HRZoneMinutes.isForkSeriesKey(k))
        }
        XCTAssertFalse(HRZoneMinutes.isForkSeriesKey("sleep_performance"))
    }

    func testRecordsRoundTripAndRejectPartialDays() {
        let fp = HRZoneMinutes.fingerprint(zs)
        var raw: [String: [String: Double]] = [:]
        var full: [String: Double] = [:]
        for (k, v) in HRZoneMinutes.seriesValues(minutes: [1, 2, 3, 4, 5], fingerprint: fp, sampleCount: 4321) {
            full[k] = v
        }
        raw["2026-12-01"] = full
        var partial = full
        partial.removeValue(forKey: HRZoneMinutes.minuteKeys[2])
        raw["2026-12-02"] = partial
        let recs = HRZoneMinutes.records(from: raw)
        XCTAssertEqual(recs["2026-12-01"], .init(minutes: [1, 2, 3, 4, 5], fingerprint: fp, sampleCount: 4321))
        XCTAssertNil(recs["2026-12-02"])
    }

    func testAnOldDayWithoutTheCountKeyReadsAsNotComputed() throws {
        let fp = HRZoneMinutes.fingerprint(zs)
        var kv: [String: Double] = [:]
        for (k, v) in HRZoneMinutes.seriesValues(minutes: [1, 2, 3, 4, 5], fingerprint: fp, sampleCount: 10) { kv[k] = v }
        kv.removeValue(forKey: HRZoneMinutes.sampleCountKey)
        let recs = HRZoneMinutes.records(from: ["2026-11-01": kv])
        XCTAssertNil(recs["2026-11-01"])
        // ...so the weekly card shows "no data" (never zero) and the refresh selector picks it up.
        let w = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-11-01", records: recs,
                                                 currentFingerprint: fp, today: "2026-12-09"))
        XCTAssertEqual(w.days[6].day, "2026-11-01")     // a Sunday: last day of the Monday-first week
        XCTAssertEqual(w.days[6].state, .notComputed)
        XCTAssertEqual(HRZoneMinutes.daysToRefresh(window: ["2026-11-01"], records: recs,
                                                   currentFingerprint: fp, limit: 7), ["2026-11-01"])
    }

    // MARK: refresh selection

    func testRefreshTakesAtMostSevenDaysMostRecentFirstAndSkipsValidOnes() {
        let fp: UInt32 = 7
        let window = (0..<35).map { WeeklyDigestEngine.addDays("2026-12-09", -$0) }
        // 12-09 and 12-08 carry a valid record (current fingerprint); 12-07 was computed under another
        // fingerprint, so it is the most recent day that needs recomputing, followed by the days with no record.
        let valid = ["2026-12-09": HRZoneMinutes.DayRecord(minutes: [0, 0, 0, 0, 0], fingerprint: fp, sampleCount: 5),
                     "2026-12-08": HRZoneMinutes.DayRecord(minutes: [0, 0, 0, 0, 0], fingerprint: fp, sampleCount: 5),
                     "2026-12-07": HRZoneMinutes.DayRecord(minutes: [0, 0, 0, 0, 0], fingerprint: 99, sampleCount: 5)]
        let pick = HRZoneMinutes.daysToRefresh(window: window, records: valid, currentFingerprint: fp, limit: 7)
        XCTAssertEqual(pick.count, 7)
        XCTAssertEqual(pick.first, "2026-12-07")
        XCTAssertEqual(pick, pick.sorted(by: >))
        XCTAssertFalse(pick.contains("2026-12-09"))
        XCTAssertFalse(pick.contains("2026-12-08"))
    }

    func testRefreshIsEmptyWhenEverythingIsFresh() {
        let fp: UInt32 = 3
        let window = ["2026-12-09", "2026-12-08"]
        let recs = Dictionary(uniqueKeysWithValues: window.map {
            ($0, HRZoneMinutes.DayRecord(minutes: [1, 1, 1, 1, 1], fingerprint: fp, sampleCount: 100)) })
        XCTAssertTrue(HRZoneMinutes.daysToRefresh(window: window, records: recs, currentFingerprint: fp, limit: 7).isEmpty)
    }

    func testADayWhoseSourceCountChangedIsRecomputed() {
        let fp: UInt32 = 3
        let window = ["2026-12-09", "2026-12-08"]
        let recs = Dictionary(uniqueKeysWithValues: window.map {
            ($0, HRZoneMinutes.DayRecord(minutes: [1, 1, 1, 1, 1], fingerprint: fp, sampleCount: 100)) })
        // 12-09 gained rows (late sync); 12-08 is unchanged; a day with no live count is never flagged for count.
        let pick = HRZoneMinutes.daysToRefresh(window: window, records: recs, currentFingerprint: fp,
                                               liveCounts: ["2026-12-09": 140, "2026-12-08": 100], limit: 7)
        XCTAssertEqual(pick, ["2026-12-09"])
        XCTAssertTrue(HRZoneMinutes.daysToRefresh(window: window, records: recs, currentFingerprint: fp,
                                                  liveCounts: [:], limit: 7).isEmpty)
    }

    func testRefreshWithZeroLimitPicksNothing() {
        XCTAssertTrue(HRZoneMinutes.daysToRefresh(window: ["2026-12-09"], records: [:],
                                                  currentFingerprint: 1, limit: 0).isEmpty)
    }

    // MARK: week

    private func rec(_ z: [Double], fp: UInt32 = 1) -> HRZoneMinutes.DayRecord { .init(minutes: z, fingerprint: fp) }

    func testWeekRunsMondayToSundayAndFutureDaysAreFuture() throws {
        // 2026-12-09 is a Wednesday; its week is Mon 12-07 ... Sun 12-13.
        let w = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-09", records: [:],
                                                 currentFingerprint: 1, today: "2026-12-09"))
        XCTAssertEqual(w.weekStart, "2026-12-07")
        XCTAssertEqual(w.days.map(\.day).first, "2026-12-07")
        XCTAssertEqual(w.days.map(\.day).last, "2026-12-13")
        XCTAssertEqual(w.days[2].state, .notComputed)   // Wed = today, no record
        XCTAssertEqual(w.days[3].state, .future)
        XCTAssertTrue(w.isCurrentWeek)
        XCTAssertEqual(w.missingDays, 3)
    }

    func testSundayBelongsToTheWeekThatStartedOnMonday() throws {
        let w = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-13", records: [:],
                                                 currentFingerprint: 1, today: "2026-12-20"))
        XCTAssertEqual(w.weekStart, "2026-12-07")
        XCTAssertFalse(w.isCurrentWeek)
        let next = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-14", records: [:],
                                                    currentFingerprint: 1, today: "2026-12-20"))
        XCTAssertEqual(next.weekStart, "2026-12-14")
    }

    func testWeekAcrossAYearBoundary() throws {
        let w = try XCTUnwrap(HRZoneMinutes.week(containing: "2027-01-01", records: [:],
                                                 currentFingerprint: 1, today: "2027-01-10"))
        XCTAssertEqual(w.weekStart, "2026-12-28")
        XCTAssertEqual(w.days.last?.day, "2027-01-03")
    }

    func testTotalsGroupZonesOneToThreeAndFourToFive() throws {
        let recs = ["2026-12-07": rec([1, 2, 3, 4, 5]), "2026-12-08": rec([10, 0, 0, 0, 1])]
        let w = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-08", records: recs,
                                                 currentFingerprint: 1, today: "2026-12-09"))
        XCTAssertEqual(w.totalLow, 6 + 10)
        XCTAssertEqual(w.totalHigh, 9 + 1)
        XCTAssertEqual(w.days[0].low, 6)
        XCTAssertEqual(w.days[0].high, 9)
    }

    func testAComputedZeroDayIsDifferentFromANotComputedDay() throws {
        let recs = ["2026-12-07": rec([0, 0, 0, 0, 0])]
        let w = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-07", records: recs,
                                                 currentFingerprint: 1, today: "2026-12-09"))
        XCTAssertEqual(w.days[0].state, .computed(zones: [0, 0, 0, 0, 0]))
        XCTAssertEqual(w.days[1].state, .notComputed)
    }

    func testAStaleFingerprintReadsAsNotComputed() throws {
        let recs = ["2026-12-07": rec([5, 5, 5, 5, 5], fp: 2)]
        let w = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-07", records: recs,
                                                 currentFingerprint: 1, today: "2026-12-09"))
        XCTAssertEqual(w.days[0].state, .notComputed)
        XCTAssertEqual(w.totalLow, 0)
    }

    /// Fill one whole week (Mon..Sun) with the same per-day minutes.
    private func fillWeek(_ monday: String, zones: [Double], into recs: inout [String: HRZoneMinutes.DayRecord]) {
        for i in 0..<7 { recs[WeeklyDigestEngine.addDays(monday, i)] = rec(zones) }
    }

    func testAverageIsOverTheClosedCompleteWeeksOnly() throws {
        var recs: [String: HRZoneMinutes.DayRecord] = [:]
        // Today Wed 2026-12-09; closed weeks start 12-07 -7, -14, -21, -28.
        fillWeek("2026-11-30", zones: [10, 0, 0, 0, 1], into: &recs)   // low 70, high 7
        fillWeek("2026-11-23", zones: [20, 0, 0, 0, 3], into: &recs)   // low 140, high 21
        // 2026-11-16: only 6 of 7 days -> incomplete, excluded.
        for i in 0..<6 { recs[WeeklyDigestEngine.addDays("2026-11-16", i)] = rec([99, 0, 0, 0, 99]) }
        // 2026-11-09: a complete week with no zone time at all -> excluded.
        fillWeek("2026-11-09", zones: [0, 0, 0, 0, 0], into: &recs)
        // Current week must never feed the average.
        recs["2026-12-07"] = rec([500, 0, 0, 0, 500])
        let w = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-09", records: recs,
                                                 currentFingerprint: 1, today: "2026-12-09"))
        XCTAssertEqual(w.averageWeeks, 2)
        XCTAssertEqual(try XCTUnwrap(w.averageLow), (70 + 140) / 2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(w.averageHigh), (7 + 21) / 2, accuracy: 1e-9)
    }

    func testAverageIsNilWithoutAnyQualifyingWeek() throws {
        let w = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-09", records: [:],
                                                 currentFingerprint: 1, today: "2026-12-09"))
        XCTAssertNil(w.averageLow)
        XCTAssertNil(w.averageHigh)
        XCTAssertEqual(w.averageWeeks, 0)
    }

    func testViewingAPastWeekAveragesTheFourWeeksBeforeIt() throws {
        var recs: [String: HRZoneMinutes.DayRecord] = [:]
        fillWeek("2026-11-23", zones: [10, 0, 0, 0, 0], into: &recs)   // 70
        let w = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-02", records: recs,
                                                 currentFingerprint: 1, today: "2026-12-09"))
        XCTAssertEqual(w.weekStart, "2026-11-30")
        XCTAssertFalse(w.isCurrentWeek)
        XCTAssertEqual(w.averageWeeks, 1)
        XCTAssertEqual(try XCTUnwrap(w.averageLow), 70, accuracy: 1e-9)
    }

    // MARK: activity points (G29)

    func testActivityPointsWeightZonesAndIgnoreZonesOneAndTwo() {
        XCTAssertEqual(HRZoneMinutes.activityPoints([500, 500, 0, 0, 0]), 0)
        XCTAssertEqual(HRZoneMinutes.activityPoints([0, 0, 150, 0, 0]), 100, accuracy: 1e-9)
        XCTAssertEqual(HRZoneMinutes.activityPoints([0, 0, 0, 75, 0]), 100, accuracy: 1e-9)
        XCTAssertEqual(HRZoneMinutes.activityPoints([0, 0, 0, 0, 75]), 100, accuracy: 1e-9)
        XCTAssertEqual(HRZoneMinutes.activityPoints([0, 0, 0, 0, 300]), 400, accuracy: 1e-9) // uncapped
        XCTAssertEqual(HRZoneMinutes.activityPoints([]), 0)
    }

    func testWeekPointsSumSeveralDaysAndSkipMissingAndFutureDays() throws {
        let recs = ["2026-12-07": rec([0, 0, 75, 0, 0]),      // 50
                    "2026-12-08": rec([0, 0, 0, 30, 0]),      // 40
                    "2026-12-09": rec([0, 0, 0, 0, 0])]       // 0, computed
        let w = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-08", records: recs,
                                                 currentFingerprint: 1, today: "2026-12-10"))
        XCTAssertEqual(w.activityPoints, 90, accuracy: 1e-9)
        XCTAssertEqual(w.missingDays, 1)   // 12-10 has no record; 12-11..13 are future
    }

    func testInvalidDayYieldsNoWeek() {
        XCTAssertNil(HRZoneMinutes.week(containing: "nope", records: [:], currentFingerprint: 1, today: "2026-12-09"))
    }
}
