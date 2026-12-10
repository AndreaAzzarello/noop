import XCTest
import StrandAnalytics
import WhoopStore
@testable import Strand

/// fork: helpers behind the weekly zone-minutes card, and its Today-hosting contract.
final class ZoneMinutesWeekTests: XCTestCase {

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        c.firstWeekday = 2
        return c
    }

    // 2026-12-09 is a Wednesday; its week starts Monday 2026-12-07.
    func testAnchorDayShiftsWholeWeeks() {
        XCTAssertEqual(ZoneMinutesWeek.anchorDay(offset: 0, today: "2026-12-09"), "2026-12-09")
        XCTAssertEqual(ZoneMinutesWeek.anchorDay(offset: -2, today: "2026-12-09"), "2026-11-25")
    }

    func testMinOffsetCountsWholeWeeksToTheEarliestRecord() {
        XCTAssertEqual(ZoneMinutesWeek.minOffset(earliestRecordDay: nil, today: "2026-12-09"), 0)
        XCTAssertEqual(ZoneMinutesWeek.minOffset(earliestRecordDay: "2026-12-07", today: "2026-12-09"), 0)
        // Sunday 2026-12-06 belongs to the previous week.
        XCTAssertEqual(ZoneMinutesWeek.minOffset(earliestRecordDay: "2026-12-06", today: "2026-12-09"), -1)
        XCTAssertEqual(ZoneMinutesWeek.minOffset(earliestRecordDay: "2026-11-04", today: "2026-12-09"), -5)
    }

    func testScaleNeverDropsBelowAnHour() {
        func days(_ minutes: [Double]) -> [HRZoneMinutes.DayEntry] {
            let rec = HRZoneMinutes.DayRecord(minutes: minutes, fingerprint: 1, sampleCount: 10)
            let records = ["2026-12-07": rec, "2026-12-08": rec]
            return HRZoneMinutes.week(containing: "2026-12-07", records: records,
                                      currentFingerprint: 1, today: "2026-12-09")!.days
        }
        XCTAssertEqual(ZoneMinutesWeek.scaleMax(days([5, 0, 0, 0, 0])), 60)
        XCTAssertEqual(ZoneMinutesWeek.scaleMax(days([30, 30, 30, 30, 30])), 150)
        XCTAssertEqual(ZoneMinutesWeek.scaleMax([]), 60)
    }

    func testWorkoutCountUsesTheTodaySummaryFunnel() {
        func ts(_ day: Int, _ hour: Int) -> Int {
            Int(cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!.timeIntervalSince1970)
        }
        func row(_ start: Int) -> WorkoutRow {
            WorkoutRow(startTs: start, endTs: start + 1_800, sport: "Running", source: "manual",
                       durationS: 1_800, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                       distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        }
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 20))!
        let rows = [row(ts(8, 7)), row(ts(8, 18)), row(ts(9, 7)), row(ts(7, 23))]
        XCTAssertEqual(ZoneMinutesWeek.workoutCount(rows: rows, dayKey: "2026-12-08", now: now, calendar: cal), 2)
        XCTAssertEqual(ZoneMinutesWeek.workoutCount(rows: rows, dayKey: "2026-12-09", now: now, calendar: cal), 1)
        XCTAssertEqual(ZoneMinutesWeek.workoutCount(rows: rows, dayKey: "2026-12-10", now: now, calendar: cal), 0)
    }

    func testPointsBarStopsAtFullButTheNumberIsNotCapped() {
        XCTAssertEqual(ZoneMinutesWeek.pointsFraction(-5), 0)
        XCTAssertEqual(ZoneMinutesWeek.pointsFraction(40), 0.4, accuracy: 1e-9)
        XCTAssertEqual(ZoneMinutesWeek.pointsFraction(100), 1)
        XCTAssertEqual(ZoneMinutesWeek.pointsFraction(250), 1)
        XCTAssertEqual(ZoneMinutesWeek.pointsRounded(250.4), 250)
        XCTAssertEqual(ZoneMinutesWeek.pointsRounded(71.5), 72)
    }

    func testPointsNotesMarkTheCurrentWeekAndMissingDaysOnce() throws {
        let rec = HRZoneMinutes.DayRecord(minutes: [0, 0, 30, 0, 0], fingerprint: 1, sampleCount: 10)
        let records = ["2026-12-07": rec, "2026-12-08": rec]
        let current = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-09", records: records,
                                                       currentFingerprint: 1, today: "2026-12-09"))
        XCTAssertEqual(ZoneMinutesWeek.pointsNotes(current), [.inProgress, .missingDays(1)])
        let past = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-09", records: records,
                                                    currentFingerprint: 1, today: "2026-12-20"))
        XCTAssertEqual(ZoneMinutesWeek.pointsNotes(past), [.missingDays(5)])
    }

    func testAverageLabelNamesTheRealWeekCount() {
        for weeks in [1, 3, 4] {
            let label = ZoneMinutesWeek.averageLabel(90, weeks: weeks)
            XCTAssertTrue(label.contains("\(weeks)"), label)
            XCTAssertFalse(label.contains("4") && weeks != 4, label)
        }
        let none = ZoneMinutesWeek.averageLabel(nil, weeks: 0)
        XCTAssertEqual(ZoneMinutesWeek.averageLabel(90, weeks: 0), none)
        XCTAssertEqual(ZoneMinutesWeek.averageLabel(nil, weeks: 3), none)
    }

    func testTheCardIsHostedButOffByDefault() {
        XCTAssertTrue(HostedCard.allCases.contains(.trendZoneMinutes))
        XCTAssertFalse(HostedCard.defaultSelection.contains(.trendZoneMinutes))
        XCTAssertFalse(HostedCardPrefs.decodeEnabled("").contains(.trendZoneMinutes))
        XCTAssertEqual(HostedCardPrefs.decodeEnabled(HostedCardPrefs.encode([.trendZoneMinutes])), [.trendZoneMinutes])
    }
}
