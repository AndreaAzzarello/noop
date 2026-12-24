import XCTest
@testable import StrandAnalytics

final class MonthlyReportTests: XCTestCase {
    private typealias E = MonthlyReportEngine

    private func day(_ y: Int, _ m: Int, _ d: Int) -> String { String(format: "%04d-%02d-%02d", y, m, d) }

    /// `value` on days `from...to` of one month.
    private func fill(_ y: Int, _ m: Int, _ from: Int, _ to: Int, _ value: Double) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: (from...to).map { (day(y, m, $0), value) })
    }

    // MARK: windows

    func testFullMonthAgainstWholePreviousMonth() throws {
        let w = try XCTUnwrap(E.window(year: 2026, month: 11, today: "2026-12-24"))
        XCTAssertEqual([w.start, w.end, w.previousStart, w.previousEnd], ["2026-11-01", "2026-11-30", "2026-10-01", "2026-10-31"])
        XCTAssertFalse(w.isPartial)
        XCTAssertEqual([w.days, w.previousDays], [30, 31])
    }

    func testCurrentMonthEndsYesterdayAndPreviousIsCutToSameDays() throws {
        let w = try XCTUnwrap(E.window(year: 2026, month: 12, today: "2026-12-24"))
        XCTAssertEqual([w.start, w.end, w.previousStart, w.previousEnd], ["2026-12-01", "2026-12-23", "2026-11-01", "2026-11-23"])
        XCTAssertTrue(w.isPartial)
    }

    func testPartialMonthClampsToShorterPreviousMonth() throws {
        let w = try XCTUnwrap(E.window(year: 2026, month: 3, today: "2026-03-31"))
        XCTAssertEqual(w.end, "2026-03-30")
        XCTAssertEqual(w.previousEnd, "2026-02-28")
        let leap = try XCTUnwrap(E.window(year: 2028, month: 3, today: "2028-03-31"))
        XCTAssertEqual(leap.previousEnd, "2028-02-29")
        XCTAssertEqual(leap.previousDays, 29)
    }

    func testFirstOfMonthHasNoWindowAndDefaultsToPreviousMonth() {
        XCTAssertNil(E.window(year: 2026, month: 12, today: "2026-12-01"))
        let d = E.defaultMonth(today: "2026-12-01")
        XCTAssertEqual(d?.year, 2026); XCTAssertEqual(d?.month, 11)
        let mid = E.defaultMonth(today: "2026-12-02")
        XCTAssertEqual(mid?.year, 2026); XCTAssertEqual(mid?.month, 12)
    }

    func testYearChange() throws {
        let d = E.defaultMonth(today: "2027-01-01")
        XCTAssertEqual(d?.year, 2026); XCTAssertEqual(d?.month, 12)
        let w = try XCTUnwrap(E.window(year: 2027, month: 1, today: "2027-01-10"))
        XCTAssertEqual([w.end, w.previousStart, w.previousEnd], ["2027-01-09", "2026-12-01", "2026-12-09"])
    }

    func testFutureMonthHasNoWindow() {
        XCTAssertNil(E.window(year: 2027, month: 1, today: "2026-12-24"))
        XCTAssertNil(E.window(year: 2026, month: 13, today: "2026-12-24"))
    }

    // MARK: comparison

    func testComparisonMeansDeltaAndVerdict() throws {
        let w = try XCTUnwrap(E.window(year: 2026, month: 11, today: "2026-12-24"))
        var s: [MonthlyMetric: [String: Double]] = [:]
        s[.charge] = fill(2026, 11, 1, 20, 70).merging(fill(2026, 10, 1, 20, 60)) { a, _ in a }
        s[.restingHr] = fill(2026, 11, 1, 10, 52).merging(fill(2026, 10, 1, 10, 58)) { a, _ in a }
        s[.hrv] = fill(2026, 11, 1, 10, 50).merging(fill(2026, 10, 1, 10, 49)) { a, _ in a }
        let r = E.build(series: s, workouts: [], window: w)
        let charge = try XCTUnwrap(r.metrics.first { $0.metric == .charge })
        XCTAssertEqual(charge.current?.mean, 70); XCTAssertEqual(charge.current?.n, 20)
        XCTAssertEqual(charge.delta, 10); XCTAssertEqual(charge.verdict, .better)
        // Resting HR fell: lower is better.
        XCTAssertEqual(r.metrics.first { $0.metric == .restingHr }?.verdict, .better)
        XCTAssertEqual(r.metrics.first { $0.metric == .hrv }?.verdict, .steady)
    }

    func testMissingSideIsNoDataNeverZero() throws {
        let w = try XCTUnwrap(E.window(year: 2026, month: 11, today: "2026-12-24"))
        let r = E.build(series: [.steps: fill(2026, 11, 1, 20, 8000)], workouts: [], window: w)
        let steps = try XCTUnwrap(r.metrics.first { $0.metric == .steps })
        XCTAssertNil(steps.previous); XCTAssertNil(steps.delta); XCTAssertEqual(steps.verdict, .noData)
        XCTAssertEqual(r.metrics.first { $0.metric == .hrv }?.current, nil)
    }

    func testFewDaysGivesRoughVerdictAndGapsAreNotFilled() throws {
        let w = try XCTUnwrap(E.window(year: 2026, month: 11, today: "2026-12-24"))
        var cur = fill(2026, 11, 1, 3, 90)
        cur["2026-11-20"] = 90
        let s: [MonthlyMetric: [String: Double]] = [.charge: cur.merging(fill(2026, 10, 1, 20, 50)) { a, _ in a }]
        let c = try XCTUnwrap(E.build(series: s, workouts: [], window: w).metrics.first { $0.metric == .charge })
        XCTAssertEqual(c.current?.n, 4)           // 4 days with data out of 30, no gap filling
        XCTAssertEqual(c.current?.mean, 90)
        XCTAssertEqual(c.verdict, .rough)
    }

    func testNeutralMetricsHaveNoVerdict() throws {
        let w = try XCTUnwrap(E.window(year: 2026, month: 11, today: "2026-12-24"))
        let s: [MonthlyMetric: [String: Double]] = [
            .zoneHighMinutes: fill(2026, 11, 1, 10, 30).merging(fill(2026, 10, 1, 10, 10)) { a, _ in a }]
        XCTAssertEqual(E.build(series: s, workouts: [], window: w).metrics
            .first { $0.metric == .zoneHighMinutes }?.verdict, .neutral)
    }

    func testEveryWorkoutOfADayCountsInTotals() throws {
        let w = try XCTUnwrap(E.window(year: 2026, month: 11, today: "2026-12-24"))
        let ws = [MonthlyWorkout(day: "2026-11-05", durationS: 1800, distanceM: nil, sport: "run"),
                  MonthlyWorkout(day: "2026-11-05", durationS: 3600, distanceM: nil, sport: "bike"),
                  MonthlyWorkout(day: "2026-10-31", durationS: 600, distanceM: nil, sport: "walk"),
                  MonthlyWorkout(day: "2026-12-02", durationS: 600, distanceM: nil, sport: "walk")]
        let r = E.build(series: [:], workouts: ws, window: w)
        XCTAssertEqual(r.workouts, WorkoutTotals(sessions: 2, minutes: 90, days: 1))   // two sessions, one day
        XCTAssertEqual(r.previousWorkouts, WorkoutTotals(sessions: 1, minutes: 10, days: 1))
    }

    // MARK: records

    private func history(days: Int, hrv: Double = 50) -> [MonthlyMetric: [String: Double]] {
        // 2026-01-01 ... days long, with 8 h of sleep each night.
        let keys = (0..<days).map { WeeklyDigestEngine.addDays("2026-01-01", $0) }
        return [.hrv: Dictionary(uniqueKeysWithValues: keys.map { ($0, hrv) }),
                .sleepHours: Dictionary(uniqueKeysWithValues: keys.map { ($0, 8.0) })]
    }

    func testShortHistoryIsNotAPresentedRecord() {
        let r = E.records(series: history(days: 29), workouts: [], today: "2026-12-24")
        XCTAssertEqual(r.items.first { $0.kind == .hrv }?.result, .tooShort(have: 29, needed: 30))
        XCTAssertEqual(r.since, "2026-01-01")
    }

    func testTieGoesToEarliestDayAndPlausibilityFilters() throws {
        var s = history(days: 40)
        s[.hrv]?["2026-01-10"] = 80
        s[.hrv]?["2026-01-20"] = 80          // tie: earliest wins
        s[.hrv]?["2026-01-30"] = 400         // implausible
        s[.sleepHours]?["2026-02-02"] = 1    // short night
        s[.hrv]?["2026-02-02"] = 120
        let rec = try XCTUnwrap(E.records(series: s, workouts: [], today: "2026-12-24").items.first { $0.kind == .hrv })
        guard case .record(let v) = rec.result else { return XCTFail("expected a record") }
        XCTAssertEqual(v.value, 80); XCTAssertEqual(v.day, "2026-01-10")
    }

    func testRestingHrLowestAndStepsExcludeTodayAndEstimateGaps() throws {
        var s = history(days: 40)
        let keys = Array(s[.hrv]!.keys)
        s[.restingHr] = Dictionary(uniqueKeysWithValues: keys.map { ($0, 55.0) })
        s[.restingHr]?["2026-01-15"] = 48
        s[.steps] = Dictionary(uniqueKeysWithValues: keys.map { ($0, 6000.0) })
        s[.steps]?["2026-02-09"] = 20000
        let rs = E.records(series: s, workouts: [], today: "2026-02-09").items
        guard case .record(let rhr) = try XCTUnwrap(rs.first { $0.kind == .restingHr }).result,
              case .record(let st) = try XCTUnwrap(rs.first { $0.kind == .steps }).result else { return XCTFail() }
        XCTAssertEqual(rhr.value, 48); XCTAssertEqual(rhr.day, "2026-01-15")
        XCTAssertEqual(st.value, 6000)   // today's 20000 excluded
    }

    func testWorkoutRecordsFilterDirtyDataAndNeedFiveSessions() throws {
        func w(_ d: String, _ s: Double, _ m: Double?, _ sp: String = "run") -> MonthlyWorkout {
            MonthlyWorkout(day: d, durationS: s, distanceM: m, sport: sp)
        }
        let few = [w("2026-03-01", 3600, 10_000)]
        XCTAssertEqual(E.records(series: [:], workouts: few, today: "2026-12-24").items
            .first { $0.kind == .longestWorkout }?.result, .tooShort(have: 1, needed: 5))
        let ws = [w("2026-03-01", 3600, 10_000), w("2026-03-02", 7 * 3600, nil),      // 7 h excluded
                  w("2026-03-03", 5400, 12_000, "bike"), w("2026-03-04", 1800, 50_000), // 100 km/h excluded
                  w("2026-03-05", 5400, 9_000), w("2026-03-06", 600, nil),
                  w("2026-03-07", 3000, 5_000), w("2026-03-08", 3000, 6_000)]   // distance needs 5 valid sessions
        let items = E.records(series: [:], workouts: ws, today: "2026-12-24").items
        guard case .record(let long) = try XCTUnwrap(items.first { $0.kind == .longestWorkout }).result,
              case .record(let dist) = try XCTUnwrap(items.first { $0.kind == .longestDistance }).result else { return XCTFail() }
        XCTAssertEqual(long.value, 5400); XCTAssertEqual(long.day, "2026-03-03")   // tie: earliest
        XCTAssertEqual(dist.value, 12_000); XCTAssertEqual(dist.sport, "bike")
    }

    func testStreaksCarryDatesAcrossYearEndAndCountADayOnce() throws {
        let days: Set<String> = ["2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02", "2027-01-10"]
        let run = try XCTUnwrap(E.longestRun(days))
        XCTAssertEqual(run.length, 5); XCTAssertEqual(run.start, "2026-12-29"); XCTAssertEqual(run.end, "2027-01-02")
        // Several workouts on one day are one streak day.
        let ws = ["2026-12-30", "2026-12-30", "2026-12-31", "2027-01-01", "2027-01-01", "2027-01-02"]
            .map { MonthlyWorkout(day: $0, durationS: 1200, distanceM: nil, sport: "run") }
        guard case .record(let v) = try XCTUnwrap(E.records(series: [:], workouts: ws, today: "2027-02-01").items
            .first { $0.kind == .workoutStreak }).result else { return XCTFail() }
        XCTAssertEqual(v.value, 4); XCTAssertEqual(v.endDay, "2027-01-02")
    }

    func testLongestRunMatchesStreakCalculator() {
        let keys = ["2026-05-01", "2026-05-02", "2026-05-04", "2026-05-05", "2026-05-06", "2026-05-09"]
        let calc = StreakCalculator.streaks(dayKeys: keys, qualified: keys.map { _ in true }, today: "2026-06-01")
        XCTAssertEqual(E.longestRun(Set(keys))?.length, calc.longest)
        XCTAssertNil(E.longestRun([]))
    }

    func testValenceMatchesPdfReport() {
        XCTAssertEqual(MonthlyMetric.restingHr.higherIsBetter, ReportMetric.restingHr.higherIsBetter)
        XCTAssertEqual(MonthlyMetric.effort.higherIsBetter, ReportMetric.strain.higherIsBetter)
        XCTAssertNil(MonthlyMetric.zoneHighMinutes.higherIsBetter)
    }
}
