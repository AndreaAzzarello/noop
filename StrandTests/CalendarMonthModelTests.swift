import SwiftUI
import XCTest
import StrandDesign
import WhoopStore
@testable import Strand

/// Pure model behind the monthly Calendar: grid geometry, the index merge, the month range and the
/// VoiceOver labels. No repository, no store, no view.
final class CalendarMonthModelTests: XCTestCase {

    private let utc = TimeZone(identifier: "UTC")!

    private func cal(firstWeekday: Int) -> Calendar {
        CalendarMonthBuilder.calendar(firstWeekday: firstWeekday, timeZone: utc)
    }

    private func bundle(_ lang: String) throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: lang, ofType: "lproj"),
                                 "\(lang).lproj missing from the app bundle")
        return try XCTUnwrap(Bundle(path: path))
    }

    // MARK: - Grid geometry

    func testLeadingBlanksFollowFirstWeekday() {
        // 2026-12-01 is a Tuesday.
        let dec = CalendarYearMonth(year: 2026, month: 12)
        let monday = CalendarMonthBuilder.build(month: dec, calendar: cal(firstWeekday: 2), index: .empty, todayKey: "2026-12-31")
        let sunday = CalendarMonthBuilder.build(month: dec, calendar: cal(firstWeekday: 1), index: .empty, todayKey: "2026-12-31")
        XCTAssertEqual(monday.leadingBlanks, 1)
        XCTAssertEqual(sunday.leadingBlanks, 2)
        // 2026-11-01 is a Sunday: no blank with Sunday first, six with Monday first.
        let nov = CalendarYearMonth(year: 2026, month: 11)
        XCTAssertEqual(CalendarMonthBuilder.build(month: nov, calendar: cal(firstWeekday: 1), index: .empty, todayKey: "2026-12-31").leadingBlanks, 0)
        XCTAssertEqual(CalendarMonthBuilder.build(month: nov, calendar: cal(firstWeekday: 2), index: .empty, todayKey: "2026-12-31").leadingBlanks, 6)
    }

    func testFebruaryLeapAndCommonYears() {
        let leap = CalendarMonthBuilder.build(month: CalendarYearMonth(year: 2024, month: 2), calendar: cal(firstWeekday: 2), index: .empty, todayKey: "2026-12-31")
        let common = CalendarMonthBuilder.build(month: CalendarYearMonth(year: 2026, month: 2), calendar: cal(firstWeekday: 2), index: .empty, todayKey: "2026-12-31")
        XCTAssertEqual(leap.cells.count, 29)
        XCTAssertEqual(leap.cells.last?.dayKey, "2024-02-29")
        XCTAssertEqual(common.cells.count, 28)
        XCTAssertEqual(common.cells.first?.dayKey, "2026-02-01")
    }

    func testWeekdaySymbolsRotateToFirstWeekday() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(CalendarMonthBuilder.weekdaySymbols(calendar: cal(firstWeekday: 1), locale: en), ["S", "M", "T", "W", "T", "F", "S"])
        XCTAssertEqual(CalendarMonthBuilder.weekdaySymbols(calendar: cal(firstWeekday: 2), locale: en), ["M", "T", "W", "T", "F", "S", "S"])
    }

    // MARK: - Values in cells

    func testGapsBecomeEmptyCells() {
        let index = CalendarIndex.build(rows: [("2026-11-02", 60, 40), ("2026-11-04", nil, 55)], rest: [])
        let m = CalendarMonthBuilder.build(month: CalendarYearMonth(year: 2026, month: 11), calendar: cal(firstWeekday: 2), index: index, todayKey: "2026-12-03")
        XCTAssertEqual(m.cells[1].values, CalendarDayValues(charge: 60, effort: 40, rest: nil))
        XCTAssertTrue(m.cells[2].values.isEmpty)
        XCTAssertEqual(m.cells[3].values, CalendarDayValues(charge: nil, effort: 55, rest: nil))
    }

    func testFutureDaysAreEmptyAndFlagged() {
        let index = CalendarIndex.build(rows: [("2026-12-05", 70, 30)], rest: [])
        let m = CalendarMonthBuilder.build(month: CalendarYearMonth(year: 2026, month: 12), calendar: cal(firstWeekday: 2), index: index, todayKey: "2026-12-03")
        XCTAssertFalse(m.cells[1].isFuture)
        XCTAssertTrue(m.cells[3].isFuture)
        XCTAssertTrue(m.cells[4].values.isEmpty)
    }

    func testTodayDropsEffortButKeepsChargeAndRest() {
        let index = CalendarIndex.build(rows: [("2026-12-03", 68, 42)], rest: [("2026-12-03", 81)])
        let m = CalendarMonthBuilder.build(month: CalendarYearMonth(year: 2026, month: 12), calendar: cal(firstWeekday: 2), index: index, todayKey: "2026-12-03")
        let today = m.cells[2]
        XCTAssertTrue(today.isToday)
        XCTAssertEqual(today.values, CalendarDayValues(charge: 68, effort: nil, rest: 81))
    }

    // MARK: - Index

    func testValuesAreClampedAndNonFiniteDropped() {
        let index = CalendarIndex.build(rows: [("2026-11-01", 140, -5), ("2026-11-02", .nan, .infinity)],
                                        rest: [("2026-11-01", 101)])
        XCTAssertEqual(index.values(for: "2026-11-01"), CalendarDayValues(charge: 100, effort: 0, rest: 100))
        XCTAssertNil(index.byDay["2026-11-02"])
    }

    func testRestLastValueWinsAndRestOnlyDaysAreIndexed() {
        let index = CalendarIndex.build(rows: [("2026-11-03", 50, nil)],
                                        rest: [("2026-11-03", 70), ("2026-11-03", 75), ("2026-10-30", 60)])
        XCTAssertEqual(index.values(for: "2026-11-03").rest, 75)
        XCTAssertEqual(index.values(for: "2026-10-30"), CalendarDayValues(charge: nil, effort: nil, rest: 60))
        XCTAssertEqual(index.earliestDay, "2026-10-30")
    }

    // MARK: - Range and stepping

    func testMonthRangeAndStep() {
        let range = CalendarMonthBuilder.monthRange(earliestDay: "2025-11-14", todayKey: "2026-12-03")
        XCTAssertEqual(range.lowerBound, CalendarYearMonth(year: 2025, month: 11))
        XCTAssertEqual(range.upperBound, CalendarYearMonth(year: 2026, month: 12))
        XCTAssertNil(CalendarMonthBuilder.step(month: range.upperBound, by: 1, range: range))
        XCTAssertNil(CalendarMonthBuilder.step(month: range.lowerBound, by: -1, range: range))
        XCTAssertEqual(CalendarMonthBuilder.step(month: range.lowerBound, by: 2, range: range), CalendarYearMonth(year: 2026, month: 1))
        XCTAssertEqual(CalendarMonthBuilder.step(month: CalendarYearMonth(year: 2026, month: 1), by: -1, range: range), CalendarYearMonth(year: 2025, month: 12))
        // No data: only the current month.
        let none = CalendarMonthBuilder.monthRange(earliestDay: nil, todayKey: "2026-12-03")
        XCTAssertEqual(none.lowerBound, none.upperBound)
    }

    func testYearMonthNormalises() {
        XCTAssertEqual(CalendarYearMonth(year: 2026, month: 13), CalendarYearMonth(year: 2027, month: 1))
        XCTAssertEqual(CalendarYearMonth(year: 2026, month: 0), CalendarYearMonth(year: 2025, month: 12))
        XCTAssertNil(CalendarYearMonth(dayKey: "garbage"))
    }

    // MARK: - VoiceOver labels

    private func sampleCell(today: Bool = false) -> CalendarCell {
        CalendarCell(dayKey: "2026-11-03", dayNumber: 3,
                     values: CalendarDayValues(charge: 68, effort: today ? nil : 47.6, rest: 81.4),
                     isToday: today, isFuture: false)
    }

    func testAccessibilityLabelsEnglish() throws {
        let b = try bundle("en")
        let loc = Locale(identifier: "en")
        let nov = CalendarYearMonth(year: 2026, month: 11)
        XCTAssertEqual(CalendarMonthBuilder.accessibilityLabel(cell: sampleCell(), month: nov, metric: .charge, calendar: cal(firstWeekday: 2), locale: loc, effortScale: .hundred, bundle: b),
                       "Tuesday, November 3, Charge 68 percent")
        XCTAssertEqual(CalendarMonthBuilder.accessibilityLabel(cell: sampleCell(), month: nov, metric: .all, calendar: cal(firstWeekday: 2), locale: loc, effortScale: .whoop, bundle: b),
                       "Tuesday, November 3, Charge 68 percent, Effort 10.0 of 21, Rest 81 percent")
        let empty = CalendarCell(dayKey: "2026-11-03", dayNumber: 3, values: .empty, isToday: false, isFuture: false)
        XCTAssertEqual(CalendarMonthBuilder.accessibilityLabel(cell: empty, month: nov, metric: .all, calendar: cal(firstWeekday: 2), locale: loc, effortScale: .hundred, bundle: b),
                       "Tuesday, November 3, No data")
    }

    func testAccessibilityLabelsItalian() throws {
        let b = try bundle("it")
        let loc = Locale(identifier: "it")
        let nov = CalendarYearMonth(year: 2026, month: 11)
        XCTAssertEqual(CalendarMonthBuilder.accessibilityLabel(cell: sampleCell(), month: nov, metric: .rest, calendar: cal(firstWeekday: 2), locale: loc, effortScale: .hundred, bundle: b),
                       "martedì 3 novembre, Riposo 81 per cento")
        XCTAssertEqual(CalendarMonthBuilder.accessibilityLabel(cell: sampleCell(), month: nov, metric: .effort, calendar: cal(firstWeekday: 2), locale: loc, effortScale: .whoop, bundle: b),
                       "martedì 3 novembre, Sforzo 10.0 su 21")
        XCTAssertEqual(CalendarMonthBuilder.accessibilityLabel(cell: sampleCell(today: true), month: nov, metric: .effort, calendar: cal(firstWeekday: 2), locale: loc, effortScale: .hundred, bundle: b),
                       "martedì 3 novembre, Sforzo in corso")
    }

    func testEffortFractionUsesMaxStrain() {
        XCTAssertEqual(CalendarMonthBuilder.fraction(50, metric: .effort), 0.5, accuracy: 1e-9)
        XCTAssertEqual(CalendarMonthBuilder.fraction(150, metric: .charge), 1)
    }

    // MARK: - Day picker support

    func testMonthLengthsAndLeadingBlanksForAllMonthSizes() {
        // (month, expected day count) in 2028, a leap year: 28 is covered by 2026 February elsewhere.
        let expected = [(2028, 2, 29), (2026, 2, 28), (2026, 4, 30), (2026, 12, 31)]
        for (y, m, days) in expected {
            let built = CalendarMonthBuilder.build(month: CalendarYearMonth(year: y, month: m), calendar: cal(firstWeekday: 2),
                                                   index: .empty, todayKey: "2030-01-01")
            XCTAssertEqual(built.cells.count, days, "\(y)-\(m)")
            XCTAssertTrue((0...6).contains(built.leadingBlanks))
            XCTAssertEqual(built.cells.last?.dayNumber, days)
        }
    }

    func testMonthRangeIncludingWidensLowerBoundOnly() {
        let earliest = "2026-05-10", today = "2026-12-03"
        let base = CalendarMonthBuilder.monthRange(earliestDay: earliest, todayKey: today)
        XCTAssertEqual(base, CalendarYearMonth(year: 2026, month: 5)...CalendarYearMonth(year: 2026, month: 12))
        let older = CalendarMonthBuilder.monthRange(earliestDay: earliest, todayKey: today,
                                                    including: CalendarYearMonth(year: 2025, month: 11))
        XCTAssertEqual(older.lowerBound, CalendarYearMonth(year: 2025, month: 11))
        XCTAssertEqual(older.upperBound, CalendarYearMonth(year: 2026, month: 12))
        let inside = CalendarMonthBuilder.monthRange(earliestDay: earliest, todayKey: today,
                                                     including: CalendarYearMonth(year: 2026, month: 8))
        XCTAssertEqual(inside, base)
        let future = CalendarMonthBuilder.monthRange(earliestDay: earliest, todayKey: today,
                                                     including: CalendarYearMonth(year: 2027, month: 3))
        XCTAssertEqual(future, base, "a month after today never extends the range")
        XCTAssertEqual(CalendarMonthBuilder.monthRange(earliestDay: nil, todayKey: today,
                                                       including: CalendarYearMonth(year: 2026, month: 9)).lowerBound,
                       CalendarYearMonth(year: 2026, month: 9))
    }

    func testStepStopsAtBothEdges() {
        let range = CalendarYearMonth(year: 2026, month: 11)...CalendarYearMonth(year: 2027, month: 1)
        XCTAssertNil(CalendarMonthBuilder.step(month: range.lowerBound, by: -1, range: range))
        XCTAssertNil(CalendarMonthBuilder.step(month: range.upperBound, by: 1, range: range))
        XCTAssertEqual(CalendarMonthBuilder.step(month: range.lowerBound, by: 1, range: range), CalendarYearMonth(year: 2026, month: 12))
        XCTAssertEqual(CalendarMonthBuilder.step(month: range.upperBound, by: -2, range: range), range.lowerBound)
    }

    func testMetricTabsAreExactlyAllChargeEffortRest() {
        XCTAssertEqual(CalendarMetric.allCases, [.all, .charge, .effort, .rest])
    }

    func testValueAndFractionForEveryMetric() {
        let v = CalendarDayValues(charge: 80, effort: 10.5, rest: 40)
        XCTAssertNil(v.value(for: .all))
        XCTAssertEqual(v.value(for: .charge), 80)
        XCTAssertEqual(v.value(for: .effort), 10.5)
        XCTAssertEqual(v.value(for: .rest), 40)
        XCTAssertEqual(CalendarMonthBuilder.fraction(80, metric: .charge), 0.8, accuracy: 1e-9)
        XCTAssertEqual(CalendarMonthBuilder.fraction(40, metric: .rest), 0.4, accuracy: 1e-9)
        XCTAssertEqual(CalendarMonthBuilder.fraction(-5, metric: .rest), 0)
        XCTAssertEqual(CalendarMonthBuilder.fraction(500, metric: .charge), 1)
    }

    func testTabTitlesAreNonEmptyInEnglishAndItalian() throws {
        for lang in ["en", "it"] {
            let b = try bundle(lang)
            for metric in CalendarMetric.allCases {
                let title = String(localized: String.LocalizationValue(metric == .all ? "All" : metric.rawValue.capitalized),
                                   table: metric == .all ? "Fork" : nil, bundle: b)
                XCTAssertFalse(title.isEmpty, "\(lang) \(metric)")
            }
        }
    }

    func testFutureDaysAreNotSelectableButTodayIs() {
        let index = CalendarIndex.build(rows: [("2026-12-02", 60, 40), ("2026-12-03", 70, 50)], rest: [])
        let m = CalendarMonthBuilder.build(month: CalendarYearMonth(year: 2026, month: 12), calendar: cal(firstWeekday: 2),
                                           index: index, todayKey: "2026-12-03")
        let today = m.cells[2], tomorrow = m.cells[3]
        XCTAssertTrue(CalendarMonthBuilder.isSelectable(today))
        XCTAssertTrue(CalendarMonthBuilder.isSelectable(m.cells[0]))
        XCTAssertFalse(CalendarMonthBuilder.isSelectable(tomorrow))
        XCTAssertTrue(tomorrow.values.isEmpty)
        XCTAssertNil(today.values.effort, "today has Charge but no Effort yet")
        XCTAssertEqual(today.values.charge, 70)
    }

    func testPickerDateIsNoonOfTheCellsDayForBothFirstWeekdays() throws {
        for firstWeekday in [1, 2] {
            let c = cal(firstWeekday: firstWeekday)
            let m = CalendarMonthBuilder.build(month: CalendarYearMonth(year: 2026, month: 12), calendar: c,
                                               index: .empty, todayKey: "2026-12-31")
            XCTAssertEqual(m.leadingBlanks, firstWeekday == 1 ? 2 : 1)
            let picked = try XCTUnwrap(CalendarMonthBuilder.pickerDate(for: m.cells[8], calendar: c))
            let parts = c.dateComponents([.year, .month, .day, .hour], from: picked)
            XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour], [2026, 12, 9, 12])
        }
    }

    // MARK: - Today day detail

    private let fullDay = CalendarDayValues(charge: 70, effort: 50, rest: 80)

    private func dailyRow(sleep: Double? = nil, workouts: Int? = nil) -> DailyMetric {
        DailyMetric(day: "2026-12-02", totalSleepMin: sleep, efficiency: nil, deepMin: nil, remMin: nil,
                    lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: nil,
                    exerciseCount: workouts)
    }

    func testDetailShowsThreeMetricsUnderAllAndOnlyTheChosenOneUnderAFilter() {
        let all = CalendarDayDetailModel.build(values: fullDay, daily: nil, metric: .all, isToday: false)
        XCTAssertEqual(all.metrics, [.charge, .effort, .rest])
        for metric in [CalendarMetric.charge, .effort, .rest] {
            let one = CalendarDayDetailModel.build(values: fullDay, daily: nil, metric: metric, isToday: false)
            XCTAssertEqual(one.metrics, [metric])
        }
    }

    func testDetailSleepAndWorkoutsOnlyUnderAll() {
        let row = dailyRow(sleep: 432, workouts: 2)
        let all = CalendarDayDetailModel.build(values: fullDay, daily: row, metric: .all, isToday: false)
        XCTAssertEqual(all.sleepMinutes, 432)
        XCTAssertEqual(all.workoutCount, 2)
        for metric in [CalendarMetric.charge, .effort, .rest] {
            let one = CalendarDayDetailModel.build(values: fullDay, daily: row, metric: metric, isToday: false)
            XCTAssertNil(one.sleepMinutes, "\(metric)")
            XCTAssertNil(one.workoutCount, "\(metric)")
        }
    }

    func testDetailHidesWorkoutsWhenZeroOrMissing() {
        for count in [0, nil] as [Int?] {
            let m = CalendarDayDetailModel.build(values: fullDay, daily: dailyRow(workouts: count), metric: .all, isToday: false)
            XCTAssertNil(m.workoutCount, "\(String(describing: count))")
        }
        XCTAssertEqual(CalendarDayDetailModel.build(values: fullDay, daily: dailyRow(workouts: 1), metric: .all,
                                                    isToday: false).workoutCount, 1)
    }

    func testDetailTodayDropsEffortButKeepsChargeAndRest() {
        let m = CalendarDayDetailModel.build(values: fullDay, daily: nil, metric: .all, isToday: true)
        XCTAssertNil(m.values.effort)
        XCTAssertEqual(m.values.charge, 70)
        XCTAssertEqual(m.values.rest, 80)
        XCTAssertTrue(m.isToday)
        // The same rule the grid cell applies, so the two cannot disagree.
        let index = CalendarIndex.build(rows: [("2026-12-03", 70, 50)], rest: [("2026-12-03", 80)])
        let month = CalendarMonthBuilder.build(month: CalendarYearMonth(year: 2026, month: 12), calendar: cal(firstWeekday: 2),
                                               index: index, todayKey: "2026-12-03")
        XCTAssertEqual(m.values.effort, month.cells[2].values.effort)
    }

    func testDetailEmptyStateOnlyForDaysThatAreNotToday() {
        let none = CalendarDayValues.empty
        XCTAssertTrue(CalendarDayDetailModel.build(values: none, daily: nil, metric: .all, isToday: false).isEmpty)
        XCTAssertTrue(CalendarDayDetailModel.build(values: none, daily: dailyRow(workouts: 0), metric: .all, isToday: false).isEmpty)
        // Today keeps its rows: Effort reads "in progress".
        XCTAssertFalse(CalendarDayDetailModel.build(values: none, daily: nil, metric: .all, isToday: true).isEmpty)
        // Anything to show clears it.
        XCTAssertFalse(CalendarDayDetailModel.build(values: fullDay, daily: nil, metric: .all, isToday: false).isEmpty)
        XCTAssertFalse(CalendarDayDetailModel.build(values: none, daily: dailyRow(sleep: 400), metric: .all, isToday: false).isEmpty)
        XCTAssertFalse(CalendarDayDetailModel.build(values: none, daily: dailyRow(workouts: 1), metric: .all, isToday: false).isEmpty)
        // A filter always keeps its one row.
        XCTAssertFalse(CalendarDayDetailModel.build(values: none, daily: nil, metric: .charge, isToday: false).isEmpty)
    }

    func testSleepTextMatchesTheSleepCardFormat() {
        XCTAssertEqual(CalendarDayDetailModel.sleepText(minutes: 432), "7h 12m")
        XCTAssertEqual(CalendarDayDetailModel.sleepText(minutes: 59), "0h 59m")
        XCTAssertEqual(CalendarDayDetailModel.sleepText(minutes: 480), "8h 0m")
    }

    private func summaryIndex() -> CalendarIndex {
        var a = CalendarDayValues(); a.charge = 60; a.effort = 40
        var b = CalendarDayValues(); b.charge = 70; b.effort = 60
        var c = CalendarDayValues(); c.rest = 80
        var other = CalendarDayValues(); other.charge = 10
        return CalendarIndex(byDay: ["2026-11-03": a, "2026-11-10": b, "2026-11-30": c, "2026-10-31": other],
                             earliestDay: "2026-10-31", revision: 0)
    }

    func testMonthSummaryCountsAndAveragesTheShownMonthOnly() {
        let nov = CalendarYearMonth(year: 2026, month: 11)
        let index = summaryIndex()
        func s(_ metric: CalendarMetric, today: String = "2026-12-07") -> CalendarMonthSummary {
            CalendarMonthBuilder.summary(month: nov, index: index, metric: metric, todayKey: today)
        }
        XCTAssertEqual(s(.charge), CalendarMonthSummary(daysWithData: 2, average: 65))
        XCTAssertEqual(s(.effort), CalendarMonthSummary(daysWithData: 2, average: 50))
        XCTAssertEqual(s(.rest), CalendarMonthSummary(daysWithData: 1, average: 80))
        // "All" counts a day once if it has any value, and gives no average.
        XCTAssertEqual(s(.all), CalendarMonthSummary(daysWithData: 3, average: nil))
        // Today's Effort is dropped, as in the cell; its other values still count.
        XCTAssertEqual(s(.effort, today: "2026-11-10"), CalendarMonthSummary(daysWithData: 1, average: 40))
        XCTAssertEqual(s(.charge, today: "2026-11-10"), CalendarMonthSummary(daysWithData: 2, average: 65))
        // A month with nothing.
        XCTAssertEqual(CalendarMonthBuilder.summary(month: CalendarYearMonth(year: 2026, month: 9), index: index,
                                                    metric: .charge, todayKey: "2026-12-07"),
                       CalendarMonthSummary(daysWithData: 0, average: nil))
    }

    func testMonthSummaryTextWording() throws {
        let en = try bundle("en"), it = try bundle("it")
        let locEn = Locale(identifier: "en"), locIt = Locale(identifier: "it")
        func text(_ s: CalendarMonthSummary, _ metric: CalendarMetric, _ scale: EffortScale = .hundred,
                  _ loc: Locale = Locale(identifier: "en"), _ b: Bundle? = nil) -> String {
            CalendarMonthBuilder.summaryText(s, metric: metric, effortScale: scale, locale: loc, bundle: b ?? en)
        }
        XCTAssertEqual(text(.init(daysWithData: 21, average: nil), .all), "21 days with data")
        XCTAssertEqual(text(.init(daysWithData: 1, average: nil), .all), "1 day with data")
        XCTAssertEqual(text(.init(daysWithData: 0, average: nil), .all), "No data this month")
        XCTAssertEqual(text(.init(daysWithData: 2, average: 65), .charge), "Average 65% · 2 days with data")
        XCTAssertEqual(text(.init(daysWithData: 21, average: nil), .all, .hundred, locIt, it), "21 giorni con dati")
        XCTAssertEqual(text(.init(daysWithData: 1, average: nil), .all, .hundred, locIt, it), "1 giorno con dati")
        XCTAssertEqual(text(.init(daysWithData: 0, average: nil), .all, .hundred, locIt, it), "Nessun dato questo mese")
        XCTAssertEqual(text(.init(daysWithData: 2, average: 65), .charge, .hundred, locIt, it), "Media 65% · 2 giorni con dati")
        // The Effort mean goes through valueText, so it is on the user's scale.
        let whoop = CalendarMonthBuilder.valueText(.effort, value: 47.6, isToday: false, effortScale: .whoop, locale: locEn, bundle: en)
        XCTAssertEqual(text(.init(daysWithData: 3, average: 47.6), .effort, .whoop), "Average \(whoop) · 3 days with data")
        XCTAssertEqual(whoop, "10.0 of 21")
    }

    func testValueTextWording() throws {
        let en = try bundle("en"), it = try bundle("it")
        let locEn = Locale(identifier: "en"), locIt = Locale(identifier: "it")
        XCTAssertEqual(CalendarMonthBuilder.valueText(.charge, value: 68.4, isToday: false, effortScale: .hundred, locale: locEn, bundle: en), "68%")
        XCTAssertEqual(CalendarMonthBuilder.valueText(.rest, value: nil, isToday: false, effortScale: .hundred, locale: locEn, bundle: en), "No data")
        XCTAssertEqual(CalendarMonthBuilder.valueText(.effort, value: 47.6, isToday: false, effortScale: .whoop, locale: locEn, bundle: en), "10.0 of 21")
        XCTAssertEqual(CalendarMonthBuilder.valueText(.effort, value: 47.6, isToday: true, effortScale: .whoop, locale: locEn, bundle: en), "Effort in progress")
        XCTAssertEqual(CalendarMonthBuilder.valueText(.effort, value: 47.6, isToday: true, effortScale: .whoop, locale: locIt, bundle: it), "Sforzo in corso")
    }

    func testDayTitleIsTheLongLocalisedDate() {
        let c = cal(firstWeekday: 2)
        XCTAssertEqual(CalendarMonthBuilder.dayTitle(dayKey: "2026-12-07", calendar: c, locale: Locale(identifier: "en")),
                       "Monday, December 7, 2026")
        XCTAssertEqual(CalendarMonthBuilder.dayTitle(dayKey: "2026-12-07", calendar: c, locale: Locale(identifier: "it")),
                       "lunedì 7 dicembre 2026")
        XCTAssertEqual(CalendarMonthBuilder.dayTitle(dayKey: "nonsense", calendar: c, locale: Locale(identifier: "en")), "nonsense")
    }

    /// The workout count is one plural-varied string: 1 reads singular, 2 plural, in both languages.
    func testWorkoutCountPluralVariantsInEnglishAndItalian() throws {
        for (lang, one, two) in [("en", "1 workout", "2 workouts"), ("it", "1 allenamento", "2 allenamenti")] {
            let b = try bundle(lang)
            let locale = Locale(identifier: lang)
            let n1 = 1, n2 = 2
            XCTAssertEqual(String(localized: "\(n1) workouts", table: "Fork", bundle: b, locale: locale), one, lang)
            XCTAssertEqual(String(localized: "\(n2) workouts", table: "Fork", bundle: b, locale: locale), two, lang)
        }
    }

    /// Every new string of the Today day detail resolves to its Italian text. A literal that drifts from
    /// its catalogue key would fall back to English without any build error, so each one is pinned here.
    /// The legend is a view; this covers the key its `.today` branch uses.
    func testTodayDayDetailStringsResolveInItalian() throws {
        let b = try bundle("it")
        let locale = Locale(identifier: "it")
        let title = "lunedì 7 dicembre 2026"
        XCTAssertEqual(String(localized: "Show this day", table: "Fork", bundle: b, locale: locale),
                       "Mostra questo giorno")
        XCTAssertEqual(String(localized: "Show \(title)", table: "Fork", bundle: b, locale: locale),
                       "Mostra lunedì 7 dicembre 2026")
        XCTAssertEqual(String(localized: "No data for this day", table: "Fork", bundle: b, locale: locale),
                       "Nessun dato per questo giorno")
        XCTAssertEqual(String(localized: "Tap a day to see its details, then Show this day.", table: "Fork", bundle: b, locale: locale),
                       "Tocca un giorno per vederne i dettagli, poi Mostra questo giorno.")
        XCTAssertEqual(String(localized: "Shows this day's details", table: "Fork", bundle: b, locale: locale),
                       "Mostra i dettagli di questo giorno")
        // "Sleep" lives in Localizable, the table the detail row reads.
        XCTAssertEqual(String(localized: "Sleep", bundle: b, locale: locale), "Sonno")
    }

    // MARK: - Bridge to Today's day offset

    /// 02:00 on 29 June: the logical day is still the 28th (04:00 rollover).
    @MainActor private func rolloverAnchor() throws -> Date {
        let wall = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 29, hour: 2)))
        return Repository.logicalDay(wall)
    }

    private func cell(_ key: String, todayKey: String) throws -> CalendarCell {
        let month = try XCTUnwrap(CalendarYearMonth(dayKey: key))
        let built = CalendarMonthBuilder.build(month: month, calendar: CalendarMonthBuilder.calendar(), index: .empty, todayKey: todayKey)
        return try XCTUnwrap(built.cells.first { $0.dayKey == key })
    }

    @MainActor func testPickerDateMapsToTodayOffsetIncludingRollover() throws {
        let anchor = try rolloverAnchor()
        let calendar = CalendarMonthBuilder.calendar()
        let todayKey = Repository.localDayKey(anchor)
        XCTAssertEqual(todayKey, "2026-06-28")
        for (key, offset) in [("2026-06-28", 0), ("2026-06-27", 1), ("2026-06-24", 4), ("2026-05-31", 28)] {
            let picked = try XCTUnwrap(CalendarMonthBuilder.pickerDate(for: try cell(key, todayKey: todayKey), calendar: calendar))
            XCTAssertEqual(TodayView.pickedDayOffset(pickedDate: picked, anchorLogicalDay: anchor), offset, key)
            XCTAssertEqual(LiquidTodayView.pickedDayOffset(pickedDate: picked, anchorLogicalDay: anchor), offset, key)
        }
    }

    @MainActor func testTodayCellSelectsOffsetZeroBeforeAndAfterRollover() throws {
        let calendar = CalendarMonthBuilder.calendar()
        for hour in [2, 5] {
            let wall = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 29, hour: hour)))
            let anchor = Repository.logicalDay(wall)
            let todayKey = Repository.logicalDayKey(wall)
            XCTAssertEqual(todayKey, hour == 2 ? "2026-06-28" : "2026-06-29")
            let picked = try XCTUnwrap(CalendarMonthBuilder.pickerDate(for: try cell(todayKey, todayKey: todayKey), calendar: calendar))
            XCTAssertEqual(TodayView.pickedDayOffset(pickedDate: picked, anchorLogicalDay: anchor), 0)
            XCTAssertEqual(LiquidTodayView.pickedDayOffset(pickedDate: picked, anchorLogicalDay: anchor), 0)
        }
    }

    // MARK: - Charge ring colour (roomy Today calendar)

    /// Dynamic palette colours are new instances on every call, so they are compared by their resolved
    /// components, in both appearances.
    @available(macOS 14.0, iOS 17.0, *)
    private func assertSameColor(_ a: Color, _ b: Color, file: StaticString = #filePath, line: UInt = #line) {
        for scheme in [ColorScheme.light, .dark] {
            var env = EnvironmentValues()
            env.colorScheme = scheme
            XCTAssertEqual(a.resolve(in: env), b.resolve(in: env), "\(scheme)", file: file, line: line)
        }
    }

    /// The compact (Trends) calendar keeps its flat Charge colour whatever the score is.
    @available(macOS 14.0, iOS 17.0, *)
    func testChargeRingColorStaysFlatWhenNotFollowingScore() {
        for value in [nil, 10, 55, 90] as [Double?] {
            assertSameColor(CalendarStackedRings.chargeRingColor(value: value, followsScore: false),
                            StrandPalette.chargeColor)
        }
    }

    /// The roomy calendar uses the Today recovery ramp, through the one `CalendarCellMark.color` resolver,
    /// and falls back to the flat colour for a day with no Charge.
    @available(macOS 14.0, iOS 17.0, *)
    func testChargeRingColorFollowsRecoveryScaleWhenRoomy() {
        for value in [5.0, 35.0, 60.0, 82.0, 100.0] {
            assertSameColor(CalendarStackedRings.chargeRingColor(value: value, followsScore: true),
                            StrandPalette.recoveryColor(value))
            assertSameColor(CalendarStackedRings.chargeRingColor(value: value, followsScore: true),
                            CalendarCellMark.color(.charge, value: value))
        }
        assertSameColor(CalendarStackedRings.chargeRingColor(value: nil, followsScore: true),
                        StrandPalette.chargeColor)
        // A low and a high day must not share a colour (the ring tracks the score, it is not flat).
        let env = EnvironmentValues()
        XCTAssertNotEqual(CalendarStackedRings.chargeRingColor(value: 20, followsScore: true).resolve(in: env),
                          CalendarStackedRings.chargeRingColor(value: 90, followsScore: true).resolve(in: env))
    }
}
