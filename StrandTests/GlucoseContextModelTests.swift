import XCTest
@testable import Strand

final class GlucoseContextModelTests: XCTestCase {

    private let t0 = 1_700_000_000   // workout start
    private var end: Int { t0 + 3600 }

    private func r(_ ts: Int, _ mgdl: Int) -> GlucoseReading {
        GlucoseReading(date: Date(timeIntervalSince1970: Double(ts)), mgdl: mgdl, trend: .flat)
    }

    /// One reading every 5 minutes from `from` (inclusive) to `to` (exclusive), all at `value`.
    private func run(from: Int, to: Int, _ value: Int) -> [GlucoseReading] {
        stride(from: from, to: to, by: 300).map { r($0, value) }
    }

    private func now(afterEnd s: Int) -> Date { Date(timeIntervalSince1970: Double(end + s)) }

    // MARK: Coverage

    func testCoverage() {
        let a = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(GlucoseContextModel.coveragePercent(count: 12, from: a, to: a.addingTimeInterval(3600)), 100)
        XCTAssertEqual(GlucoseContextModel.coveragePercent(count: 6, from: a, to: a.addingTimeInterval(3600)), 50)
        XCTAssertEqual(GlucoseContextModel.coveragePercent(count: 30, from: a, to: a.addingTimeInterval(3600)), 100, "capped")
        XCTAssertNil(GlucoseContextModel.coveragePercent(count: 3, from: a, to: a))
    }

    func testMedian() {
        XCTAssertEqual(GlucoseContextModel.median([3, 1, 2]), 2)
        XCTAssertEqual(GlucoseContextModel.median([4, 1, 2, 3]), 2.5)
        XCTAssertNil(GlucoseContextModel.median([]))
    }

    // MARK: Workout window

    func testWindowIsAbsoluteAndStopsAtNow() {
        let w = GlucoseContextModel.workoutWindow(startTs: t0, endTs: end, now: now(afterEnd: 600))!
        XCTAssertEqual(w.window.lowerBound.timeIntervalSince1970, Double(t0 - 3600))
        XCTAssertEqual(w.window.upperBound.timeIntervalSince1970, Double(end + 600))
        XCTAssertTrue(w.isOpen)
        let full = GlucoseContextModel.workoutWindow(startTs: t0, endTs: end, now: now(afterEnd: 9000))!
        XCTAssertEqual(full.window.upperBound.timeIntervalSince1970, Double(end + 7200))
        XCTAssertFalse(full.isOpen)
        XCTAssertNil(GlucoseContextModel.workoutWindow(startTs: t0, endTs: end, now: Date(timeIntervalSince1970: Double(t0 - 7200))))
    }

    func testEmptyWindowHasNoFiguresAndNoCoverage() {
        let a = GlucoseContextModel.analyseWorkout(startTs: t0, endTs: end, readings: [], now: now(afterEnd: 9000))!
        XCTAssertTrue(a.readings.isEmpty)
        XCTAssertEqual(a.coveragePercent, 0)
        XCTAssertNil(a.minimum)
        XCTAssertNil(a.maximum)
        XCTAssertEqual(a.recovery, .noBaseline)
    }

    func testPartialCoverageIsReportedAndExtremesAreReal() {
        var rows = run(from: t0 - 3600, to: t0, 100)
        rows += [r(t0 + 600, 85), r(t0 + 1200, 160)]
        let a = GlucoseContextModel.analyseWorkout(startTs: t0, endTs: end, readings: rows, now: now(afterEnd: 9000))!
        XCTAssertEqual(a.readings.count, 14)
        XCTAssertEqual(a.minimum?.mgdl, 85)
        XCTAssertEqual(a.maximum?.mgdl, 160)
        // The window is 4 h (1 h before, 1 h workout, 2 h after): 48 expected readings, 14 present = 29%.
        XCTAssertEqual(a.coveragePercent, 29)
    }

    // MARK: Return to baseline

    func testReturnFound() {
        var rows = run(from: t0 - 3600, to: t0, 100)          // baseline 100
        rows += run(from: t0, to: end, 150)                    // during the workout
        rows += [r(end + 300, 140), r(end + 600, 130), r(end + 900, 120)]
        rows += [r(end + 1200, 110), r(end + 1500, 105), r(end + 1800, 98)]   // 110/105/98 all within 15 of 100
        let a = GlucoseContextModel.analyseWorkout(startTs: t0, endTs: end, readings: rows, now: now(afterEnd: 9000))!
        XCTAssertEqual(a.baselineMgdl, 100)
        XCTAssertEqual(a.recovery, .returned(minutesAfterEnd: 20))
    }

    func testBoundaryOfTheBandCounts() {
        var rows = run(from: t0 - 3600, to: t0, 100)
        rows += [r(end, 115), r(end + 300, 85), r(end + 600, 100)]
        let a = GlucoseContextModel.analyseWorkout(startTs: t0, endTs: end, readings: rows, now: now(afterEnd: 9000))!
        XCTAssertEqual(a.recovery, .returned(minutesAfterEnd: 0))
    }

    func testNotReturnedWithinTwoHours() {
        var rows = run(from: t0 - 3600, to: t0, 100)
        rows += run(from: end, to: end + 7200, 150)
        let a = GlucoseContextModel.analyseWorkout(startTs: t0, endTs: end, readings: rows, now: now(afterEnd: 9000))!
        XCTAssertEqual(a.recovery, .notReturned)
    }

    func testGapAcrossTheEndMakesItUndecidable() {
        var rows = run(from: t0 - 3600, to: t0, 100)
        rows += run(from: end + 3600, to: end + 7200, 150)     // the first hour after the end is missing
        let a = GlucoseContextModel.analyseWorkout(startTs: t0, endTs: end, readings: rows, now: now(afterEnd: 9000))!
        XCTAssertEqual(a.recovery, .missingData)
    }

    func testRunBrokenByAGapDoesNotCount() {
        var rows = run(from: t0 - 3600, to: t0, 100)
        rows += [r(end, 100), r(end + 300, 100), r(end + 1200, 100)]   // 15 min hole inside the run
        rows += run(from: end + 1500, to: end + 7200, 150)
        let a = GlucoseContextModel.analyseWorkout(startTs: t0, endTs: end, readings: rows, now: now(afterEnd: 9000))!
        XCTAssertEqual(a.recovery, .missingData)
    }

    func testBaselineNeedsSixReadings() {
        var rows = run(from: t0 - 1500, to: t0, 100)           // 5 readings
        rows += run(from: end, to: end + 3600, 100)
        let a = GlucoseContextModel.analyseWorkout(startTs: t0, endTs: end, readings: rows, now: now(afterEnd: 9000))!
        XCTAssertEqual(a.recovery, .noBaseline)
        XCTAssertNil(a.baselineMgdl)
    }

    func testWindowEndingInTheFutureIsOpen() {
        var rows = run(from: t0 - 3600, to: t0, 100)
        rows += run(from: end, to: end + 600, 150)
        let a = GlucoseContextModel.analyseWorkout(startTs: t0, endTs: end, readings: rows, now: now(afterEnd: 600))!
        XCTAssertTrue(a.windowIsOpen)
        XCTAssertEqual(a.recovery, .windowOpen)
        XCTAssertEqual(a.window.upperBound, now(afterEnd: 600))
    }

    func testOvernightWorkoutNeedsNoDayRollover() {
        // 02:00 local on any day: the window is plain instants around it.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Rome")!
        let two = cal.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 2))!   // DST night
        let s = Int(two.timeIntervalSince1970)
        let w = GlucoseContextModel.workoutWindow(startTs: s, endTs: s + 1800, now: two.addingTimeInterval(86400))!
        XCTAssertEqual(w.window.upperBound.timeIntervalSince(w.window.lowerBound), 3600 + 1800 + 7200)
    }

    // MARK: Night

    private let targets = 70...180

    func testVariabilityKnownValues() throws {
        // mean 100, deviations -10, 0, +10: population SD = sqrt(200/3) = 8.165 -> 8.165%.
        let cv = try XCTUnwrap(GlucoseContextModel.variabilityPercent([90, 100, 110]))
        XCTAssertEqual(cv, 8.1650, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(GlucoseContextModel.variabilityPercent([100, 100, 100])), 0)
        XCTAssertNil(GlucoseContextModel.variabilityPercent([100]))
        XCTAssertNil(GlucoseContextModel.variabilityPercent([]))
    }

    func testVariabilityIsUnitFreeAndLevelIndependent() throws {
        let a = try XCTUnwrap(GlucoseContextModel.variabilityPercent([90, 100, 110]))
        let mmol = try XCTUnwrap(GlucoseContextModel.variabilityPercent([90, 100, 110].map { $0 / 18 }))
        let scaled = try XCTUnwrap(GlucoseContextModel.variabilityPercent([180, 200, 220]))
        XCTAssertEqual(a, mmol, accuracy: 1e-9)
        XCTAssertEqual(a, scaled, accuracy: 1e-9)
    }

    func testNightTimeInRangeAtTheEdges() throws {
        // 12 readings over one hour: 70 and 180 are inside, 69 and 181 outside.
        let values = [69, 70, 70, 100, 100, 100, 100, 100, 100, 180, 180, 181]
        let rows = values.enumerated().map { r(t0 + $0.offset * 300, $0.element) }
        let a = try XCTUnwrap(GlucoseContextModel.analyseNight(readings: rows, startTs: t0, endTs: t0 + 3600, targets: targets))
        XCTAssertEqual(a.stats?.inRangePercent, 83)   // 10 of 12
        XCTAssertEqual(a.stats?.minimum.mgdl, 69)
        XCTAssertEqual(a.stats?.maximum.mgdl, 181)
        XCTAssertEqual(a.coveragePercent, 100)
        XCTAssertFalse(a.isIncomplete)
    }

    func testNightWithFewerThanTwelveReadingsHasNoFigures() throws {
        let rows = (0..<11).map { r(t0 + $0 * 300, 100) }
        let a = try XCTUnwrap(GlucoseContextModel.analyseNight(readings: rows, startTs: t0, endTs: t0 + 3300, targets: targets))
        XCTAssertNil(a.stats)
        XCTAssertEqual(a.readingCount, 11)
        XCTAssertFalse(a.isUsableForComparison)
    }

    func testNightCoverageBelowSeventyIsIncomplete() throws {
        // 24 readings over an 8 h span (96 expected): 25%.
        let rows = (0..<24).map { r(t0 + $0 * 300, 100 + $0) }
        let a = try XCTUnwrap(GlucoseContextModel.analyseNight(readings: rows, startTs: t0, endTs: t0 + 8 * 3600, targets: targets))
        XCTAssertEqual(a.coveragePercent, 25)
        XCTAssertTrue(a.isIncomplete)
        XCTAssertNotNil(a.stats, "figures are still shown, flagged as incomplete")
        XCTAssertFalse(a.isUsableForComparison)
    }

    func testNightCoverageAtSeventyPercentIsComplete() throws {
        // 84 of 120 expected readings over 10 h = 70%.
        let rows = (0..<84).map { r(t0 + $0 * 300, 100) }
        let a = try XCTUnwrap(GlucoseContextModel.analyseNight(readings: rows, startTs: t0, endTs: t0 + 10 * 3600, targets: targets))
        XCTAssertEqual(a.coveragePercent, 70)
        XCTAssertFalse(a.isIncomplete)
        XCTAssertTrue(a.isUsableForComparison)
    }
}
