import XCTest
import StrandDesign
import WhoopStore
@testable import Strand

/// fork: the pure half of the Stress calendar: daily index, level thresholds, Monday-first grid, time zones.
final class StressCalendarModelTests: XCTestCase {

    private let utc = TimeZone(identifier: "UTC")!

    private func utcMidnight(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc
        return cal.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func month(_ y: Int, _ m: Int, zone: TimeZone, today: String = "2026-12-31") -> CalendarMonth {
        CalendarMonthBuilder.build(month: CalendarYearMonth(year: y, month: m),
                                   calendar: StressCalendarModel.calendar(timeZone: zone),
                                   index: .empty, todayKey: today)
    }

    // MARK: - Aggregation

    func testIndexKeysByUTCDayAndClamps() {
        let index = StressCalendarIndex.build(trend: [
            TrendPoint(date: utcMidnight(2026, 12, 7), value: 1.4),
            TrendPoint(date: utcMidnight(2026, 12, 8), value: 9),
            TrendPoint(date: utcMidnight(2026, 12, 9), value: .nan),
        ], revision: 3)
        XCTAssertEqual(index.byDay["2026-12-07"], 1.4)
        XCTAssertEqual(index.byDay["2026-12-08"], 3)
        XCTAssertNil(index.byDay["2026-12-09"])
        XCTAssertEqual(index.revision, 3)
    }

    func testIndexFromStoredValuesWinsOverDerived() throws {
        let days = (1...10).map {
            DailyMetric(day: String(format: "2026-12-%02d", $0), totalSleepMin: nil, efficiency: nil, deepMin: nil,
                        remMin: nil, lightMin: nil, disturbances: nil, restingHr: 55, avgHrv: 60,
                        recovery: nil, strain: nil, exerciseCount: nil)
        }
        let noVitals = DailyMetric(day: "2026-12-11", totalSleepMin: nil, efficiency: nil, deepMin: nil,
                                   remMin: nil, lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil,
                                   recovery: nil, strain: nil, exerciseCount: nil)
        let model = try XCTUnwrap(StressModel(days: days + [noVitals], stored: [(day: "2026-12-10", value: 2.5)]))
        let index = StressCalendarIndex.build(trend: model.fullTrend)
        XCTAssertEqual(index.byDay["2026-12-10"], 2.5)
        XCTAssertNotNil(index.byDay["2026-12-05"], "a derived day is shown, exactly as StressView charts it")
        XCTAssertNil(index.byDay["2026-12-11"], "a day with no vitals and no stored value has no score")
    }

    func testIndexKeysDoNotShiftWithDeviceZone() throws {
        // StressModel parses day keys at UTC midnight. West of Greenwich the local day of that instant is the
        // day before, so a key read through the device zone would shift. Run it through the real model.
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }
        let keys = ["2026-03-27", "2026-03-28", "2026-03-29", "2026-03-30"]
        let days = keys.map {
            DailyMetric(day: $0, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: 55, avgHrv: 60, recovery: nil, strain: nil, exerciseCount: nil)
        }
        let model = try XCTUnwrap(StressModel(days: days, stored: []))
        for id in ["America/Los_Angeles", "Pacific/Auckland", "Europe/Rome"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: id))
            let index = StressCalendarIndex.build(trend: model.fullTrend)
            XCTAssertEqual(Set(index.byDay.keys), Set(keys), id)
        }
    }

    // MARK: - Levels

    func testLevelThresholds() {
        let expected: [(Double, StressBand)] = [(0, .low), (0.99, .low), (1.0, .medium), (1.99, .medium), (2.0, .high), (3, .high)]
        for (score, band) in expected {
            XCTAssertEqual(StressCalendarModel.level(score), band, "\(score)")
        }
    }

    // MARK: - Grid (Monday first)

    func testMonthStartingOnMondayHasNoBlanks() {
        // 2025-12-01 is a Monday.
        XCTAssertEqual(month(2025, 12, zone: utc).leadingBlanks, 0)
    }

    func testMonthStartingOnSundayHasSixBlanks() {
        // 2026-11-01 is a Sunday.
        XCTAssertEqual(month(2026, 11, zone: utc).leadingBlanks, 6)
    }

    func testLeapFebruary() {
        XCTAssertEqual(month(2028, 2, zone: utc).cells.count, 29)
        XCTAssertEqual(month(2027, 2, zone: utc).cells.count, 28)
    }

    func testMonthStepStopsAtCurrentMonth() {
        let range = CalendarMonthBuilder.monthRange(earliestDay: "2026-10-03", todayKey: "2026-12-07")
        let dec = CalendarYearMonth(year: 2026, month: 12)
        XCTAssertNil(CalendarMonthBuilder.step(month: dec, by: 1, range: range))
        XCTAssertEqual(CalendarMonthBuilder.step(month: dec, by: -1, range: range), CalendarYearMonth(year: 2026, month: 11))
        XCTAssertNil(CalendarMonthBuilder.step(month: CalendarYearMonth(year: 2026, month: 10), by: -1, range: range))
        // Year rollover.
        XCTAssertEqual(CalendarYearMonth(year: 2026, month: 12).adding(months: 1), CalendarYearMonth(year: 2027, month: 1))
    }

    func testFutureAndMissingDays() {
        let index = StressCalendarIndex(byDay: ["2026-12-05": 1.2, "2026-12-20": 2.9])
        let shown = month(2026, 12, zone: utc, today: "2026-12-07")
        let byKey = Dictionary(uniqueKeysWithValues: shown.cells.map { ($0.dayKey, $0) })
        XCTAssertEqual(StressCalendarModel.stress(on: byKey["2026-12-05"]!, index: index), 1.2)
        XCTAssertNil(StressCalendarModel.stress(on: byKey["2026-12-06"]!, index: index), "no data stays nil, never 'low'")
        XCTAssertNil(StressCalendarModel.stress(on: byKey["2026-12-20"]!, index: index), "future days stay empty")
        XCTAssertTrue(byKey["2026-12-07"]!.isToday)
    }

    // MARK: - DST and zones

    func testDSTMonthsKeepEveryDayOnce() {
        let cases: [(String, Int, Int)] = [("Europe/Rome", 2026, 3), ("Europe/Rome", 2026, 10),
                                           ("America/Los_Angeles", 2026, 3), ("America/Los_Angeles", 2026, 11),
                                           ("Pacific/Auckland", 2026, 9), ("Pacific/Auckland", 2026, 4)]
        for (id, y, m) in cases {
            let zone = TimeZone(identifier: id)!
            let shown = month(y, m, zone: zone)
            let keys = shown.cells.map(\.dayKey)
            XCTAssertEqual(Set(keys).count, keys.count, "\(id) \(y)-\(m) duplicated a day")
            XCTAssertEqual(shown.cells.map(\.dayNumber), Array(1...keys.count), "\(id) \(y)-\(m)")
        }
        // The same month has the same blanks in every zone: the grid is calendar arithmetic, not instants.
        XCTAssertEqual(month(2026, 3, zone: TimeZone(identifier: "Europe/Rome")!).leadingBlanks,
                       month(2026, 3, zone: TimeZone(identifier: "America/Los_Angeles")!).leadingBlanks)
    }

    // MARK: - Labels

    func testAccessibilityLabelNamesDayLevelAndValue() throws {
        let cell = CalendarCell(dayKey: "2026-12-07", dayNumber: 7,
                                values: CalendarDayValues(charge: 72, effort: nil, rest: 81),
                                isToday: false, isFuture: false)
        let m = CalendarYearMonth(year: 2026, month: 12)
        let cal = StressCalendarModel.calendar(timeZone: utc)
        let stress = StressCalendarModel.accessibilityLabel(cell: cell, month: m, tab: .stress, stress: 1.4,
                                                            calendar: cal, locale: Locale(identifier: "en_US"))
        XCTAssertTrue(stress.contains("Monday"), stress)
        XCTAssertTrue(stress.contains("1.4"), stress)
        XCTAssertFalse(stress.contains("72"), "the Stress chip speaks stress only")
        let all = StressCalendarModel.accessibilityLabel(cell: cell, month: m, tab: .all, stress: 1.4,
                                                         calendar: cal, locale: Locale(identifier: "en_US"))
        XCTAssertTrue(all.contains("72") && all.contains("81"), all)
        let none = StressCalendarModel.accessibilityLabel(cell: cell, month: m, tab: .stress, stress: nil,
                                                          calendar: cal, locale: Locale(identifier: "en_US"))
        XCTAssertTrue(none.hasSuffix("No data"), none)
    }
}
