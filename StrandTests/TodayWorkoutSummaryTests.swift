import XCTest
import StrandAnalytics
import StrandDesign
import WhoopStore
@testable import Strand

final class TodayWorkoutSummaryTests: XCTestCase {

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }

    /// 2025-08-24 12:00 in Rome.
    private var now: Date {
        cal.date(from: DateComponents(year: 2025, month: 8, day: 24, hour: 12))!
    }

    private func ts(day: Int, hour: Int, minute: Int = 0, second: Int = 0) -> Int {
        Int(cal.date(from: DateComponents(year: 2025, month: 8, day: day, hour: hour,
                                          minute: minute, second: second))!.timeIntervalSince1970)
    }

    private func row(_ start: Int, zones: String? = nil, durationS: Double? = 1_800) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: start + 1_800, sport: "Running", source: "manual",
                   durationS: durationS, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                   distanceM: nil, zonesJSON: zones, notes: nil, steps: nil)
    }

    // MARK: selection

    func testKeepsTodayAndDropsYesterdayAtMidnight() {
        let midnight = row(ts(day: 24, hour: 0))
        let lastSecond = row(ts(day: 23, hour: 23, minute: 59, second: 59))
        let kept = TodayWorkoutSummary.todaysWorkouts([lastSecond, midnight], now: now, calendar: cal)
        XCTAssertEqual(kept.map(\.startTs), [midnight.startTs])
    }

    func testDropsAWorkoutStartingAfterNow() {
        let later = row(ts(day: 24, hour: 15))
        XCTAssertTrue(TodayWorkoutSummary.todaysWorkouts([later], now: now, calendar: cal).isEmpty)
    }

    func testNewestFirst() {
        let a = row(ts(day: 24, hour: 7)), b = row(ts(day: 24, hour: 11)), c = row(ts(day: 24, hour: 9))
        let kept = TodayWorkoutSummary.todaysWorkouts([a, b, c], now: now, calendar: cal)
        XCTAssertEqual(kept.map(\.startTs), [b.startTs, c.startTs, a.startTs])
    }

    func testAPastDayKeepsItsOwnWorkoutsWholeDay() {
        let evening = row(ts(day: 23, hour: 20, minute: 3)), morning = row(ts(day: 23, hour: 7))
        let today = row(ts(day: 24, hour: 8))
        let yesterday = Date(timeIntervalSince1970: TimeInterval(evening.startTs))
        let kept = TodayWorkoutSummary.workouts([today, morning, evening], onDayOf: yesterday, now: now, calendar: cal)
        XCTAssertEqual(kept.map(\.startTs), [evening.startTs, morning.startTs])
        XCTAssertTrue(TodayWorkoutSummary.workouts([today], onDayOf: yesterday, now: now, calendar: cal).isEmpty)
    }

    // MARK: N workouts on one day (none lost, none merged, every chart model terminates)

    private func row(_ start: Int, end: Int, avgHr: Int? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: "Running", source: "manual",
                   durationS: Double(max(end - start, 0)), energyKcal: nil, avgHr: avgHr, maxHr: nil, strain: nil,
                   distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }

    /// Mirrors what `TodayWorkoutSummaryContent` does for one workout: HR range, padded domain, drawn runs.
    private func chartModelTerminates(for workout: WorkoutRow, maxHR: Double) {
        let finished = expectation(description: "chart model \(workout.startTs)")
        DispatchQueue.global().async {
            let seconds = max(workout.endTs - workout.startTs, 0)
            let points: [TrendPoint] = stride(from: 0, to: max(seconds, 1), by: 5).map { s in
                TrendPoint(date: Date(timeIntervalSince1970: TimeInterval(workout.startTs + s)),
                           value: Double(58 + (s / 5) % 91), segment: "default")
            }
            let values = points.map(\.value)
            let lo = max(0, (values.min() ?? 60) - 8)
            let hi = (values.max() ?? 180) + 8
            let zones = HRZones.zones(maxHR: maxHR, source: "manual")
            if points.count > 1, let usable = HRZoneChartModel.usableZoneSet(zones) {
                let padded = HRZoneChartModel.paddedDomain(lo...max(hi, lo + 1), zoneSet: usable)
                _ = HRZoneChartModel.thresholds(usable, in: padded)
                _ = HRZoneChartModel.drawn(points, zoneSet: usable)
            }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)
    }

    private func assertAllKept(_ rows: [WorkoutRow], expected: Int,
                               file: StaticString = #filePath, line: UInt = #line) {
        for ordering in [rows, Array(rows.reversed())] {
            let shown = TodayWorkoutSummary.todaysWorkouts(ordering, now: now, calendar: cal)
            XCTAssertEqual(shown.count, expected, file: file, line: line)
            XCTAssertEqual(shown.map(\.startTs), shown.map(\.startTs).sorted(by: >), file: file, line: line)
        }
        // HRmax 171 puts the Z5 rule at 153.9, the value that froze build 1044; 190 is the common case.
        for r in rows { chartModelTerminates(for: r, maxHR: 171); chartModelTerminates(for: r, maxHR: 190) }
    }

    func testOneTwoThreeFiveWorkoutsOnTheSameDayAreAllKept() {
        for n in [1, 2, 3, 5] {
            let rows = (0..<n).map { i in
                row(ts(day: 24, hour: 6 + i, minute: 10), end: ts(day: 24, hour: 6 + i, minute: 50))
            }
            assertAllKept(rows, expected: n)
        }
    }

    func testBackToBackOverlappingAndHourApartWorkoutsAreAllKept() {
        let a = row(ts(day: 24, hour: 7), end: ts(day: 24, hour: 7, minute: 30))
        let backToBack = row(ts(day: 24, hour: 7, minute: 30, second: 1), end: ts(day: 24, hour: 8))
        let overlapping = row(ts(day: 24, hour: 7, minute: 15), end: ts(day: 24, hour: 7, minute: 45))
        let hourLater = row(ts(day: 24, hour: 9), end: ts(day: 24, hour: 9, minute: 40))
        assertAllKept([a, backToBack, overlapping, hourLater], expected: 4)
    }

    func testDegenerateWorkoutsAreKeptAndDoNotBreakTheChartModel() {
        let zeroDuration = row(ts(day: 24, hour: 8), end: ts(day: 24, hour: 8))
        let inverted = row(ts(day: 24, hour: 9), end: ts(day: 24, hour: 8, minute: 30))
        let noHr = row(ts(day: 24, hour: 10), end: ts(day: 24, hour: 10, minute: 20), avgHr: nil)
        let sameStart1 = row(ts(day: 24, hour: 11), end: ts(day: 24, hour: 11, minute: 20))
        let sameStart2 = row(ts(day: 24, hour: 11), end: ts(day: 24, hour: 11, minute: 40))
        assertAllKept([zeroDuration, inverted, noHr, sameStart1, sameStart2], expected: 5)
    }

    // MARK: zone minutes

    func testImportedSplitWinsOverDerived() {
        let json = #"{"z1":0,"z2":0,"z3":50,"z4":50,"z5":0}"#
        let r = row(ts(day: 24, hour: 7), zones: json, durationS: 3_600)
        let m = TodayWorkoutSummary.zoneMinutes(row: r, derived: [60, 0, 0, 0, 0])
        XCTAssertEqual(m?[2] ?? 0, 30, accuracy: 0.001)
        XCTAssertEqual(m?[3] ?? 0, 30, accuracy: 0.001)
    }

    func testDerivedUsedWhenNoImportedSplit() {
        let r = row(ts(day: 24, hour: 7))
        XCTAssertEqual(TodayWorkoutSummary.zoneMinutes(row: r, derived: [1, 2, 3, 4, 5]), [1, 2, 3, 4, 5])
        XCTAssertNil(TodayWorkoutSummary.zoneMinutes(row: r, derived: nil))
    }

    // MARK: highlights

    func testHighlightsKeepTheTwoBusiestInZoneOrder() {
        let h = TodayWorkoutSummary.highlights([2, 5, 15, 42, 0])
        XCTAssertEqual(h, [.init(zone: 3, minutes: 15), .init(zone: 4, minutes: 42)])
    }

    func testHighlightsTieGoesToTheHigherZone() {
        let h = TodayWorkoutSummary.highlights([10, 10, 10, 0, 0])
        XCTAssertEqual(h.map(\.zone), [2, 3])
    }

    func testHighlightsDropSubMinuteAndEmpty() {
        XCTAssertTrue(TodayWorkoutSummary.highlights([0.4, 0.2, 0, 0, 0]).isEmpty)
        XCTAssertEqual(TodayWorkoutSummary.highlights([0, 0, 20, 0.3, 0]), [.init(zone: 3, minutes: 20)])
    }

    func testHighlightsIgnoreNonFinite() {
        XCTAssertEqual(TodayWorkoutSummary.highlights([.nan, .infinity, 8, 0, 0]),
                       [.init(zone: 3, minutes: 8)])
    }

    func testWholeMinutesTotalMatchesTheZones() {
        XCTAssertEqual(TodayWorkoutSummary.wholeMinutes([3.6, 0, 0, 0, 0]), [3, 0, 0, 0, 0], "3m in the header and in Z1")
        // 10.5 + 10.5 + 0.9 = 21.9: 21 whole minutes, the one left over to the largest remainder.
        XCTAssertEqual(TodayWorkoutSummary.wholeMinutes([10.5, 10.5, 0.9, 0, 0]), [10, 10, 1, 0, 0])
        XCTAssertEqual(TodayWorkoutSummary.wholeMinutes([0.5, 0.5, 0, 0, 0]), [0, 1, 0, 0, 0], "a tie goes to the higher zone")
        XCTAssertEqual(TodayWorkoutSummary.wholeMinutes([0, 0, 0, 0, 0]), [0, 0, 0, 0, 0])
        XCTAssertEqual(TodayWorkoutSummary.wholeMinutes([.nan, .infinity, -2, 8, 0]), [0, 0, 0, 8, 0])
        XCTAssertEqual(TodayWorkoutSummary.wholeMinutes([45.4, 30.4, 0.4, 0, 0]).reduce(0, +), 76)
        XCTAssertEqual(TodayWorkoutSummary.wholeMinutes([29.9999999, 0, 0, 0, 0]), [30, 0, 0, 0, 0])
        XCTAssertEqual(TodayWorkoutSummary.wholeMinutes([40.0 / 60, 12, 0, 0, 0]), [0, 12, 0, 0, 0], "40 s stays under a minute")
    }

    // MARK: sentence (names injected so the test does not depend on the simulator language)

    private let h = [TodayWorkoutSummary.ZoneHighlight(zone: 3, minutes: 15),
                     TodayWorkoutSummary.ZoneHighlight(zone: 4, minutes: 42)]

    func testSentenceEnglish() {
        let s = TodayWorkoutSummary.sentence(
            h, minutesLabel: { "\($0) min" },
            zoneName: { $0 == 3 ? "Aerobic" : "Threshold" }, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(s, "15 min · Aerobic and 42 min · Threshold")
    }

    func testSentenceItalian() {
        let s = TodayWorkoutSummary.sentence(
            h, minutesLabel: { "\($0) min" },
            zoneName: { $0 == 3 ? "Aerobico" : "Soglia" }, locale: Locale(identifier: "it_IT"))
        XCTAssertEqual(s, "15 min · Aerobico e 42 min · Soglia")
    }

    func testSentenceSinglePieceHasNoConjunction() {
        let s = TodayWorkoutSummary.sentence(
            [h[0]], minutesLabel: { "\($0) min" }, zoneName: { _ in "Aerobic" },
            locale: Locale(identifier: "en_US"))
        XCTAssertEqual(s, "15 min · Aerobic")
    }

    func testSentenceNilWhenNothingToSay() {
        XCTAssertNil(TodayWorkoutSummary.sentence([], locale: Locale(identifier: "en_US")))
    }

    // MARK: editability

    func testOnlyManualAndDetectedAreEditable() {
        func with(_ source: String) -> WorkoutRow {
            WorkoutRow(startTs: 1, endTs: 2, sport: "Run", source: source, durationS: nil, energyKcal: nil,
                       avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        }
        XCTAssertTrue(TodayWorkoutSummary.isEditable(with("manual")))
        XCTAssertFalse(TodayWorkoutSummary.isEditable(with("whoop")))
    }
}
