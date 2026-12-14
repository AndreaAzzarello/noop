import XCTest
import WhoopStore
@testable import Strand

final class DayWorkoutListTests: XCTestCase {

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }

    private func at(day: Int, hour: Int, minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2025, month: 8, day: day, hour: hour, minute: minute))!
    }

    private func ts(day: Int, hour: Int, minute: Int = 0) -> Int { Int(at(day: day, hour: hour, minute: minute).timeIntervalSince1970) }

    private func row(_ start: Int, sport: String = "Running", durationS: Double? = 1_800, end: Int? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end ?? start + 1_800, sport: sport, source: "manual",
                   durationS: durationS, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                   distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }

    private let now = Date(timeIntervalSince1970: 4_000_000_000)

    func testKeepsOnlyTheDayAndListsOldestFirst() {
        let late = row(ts(day: 20, hour: 18))
        let early = row(ts(day: 20, hour: 7))
        let before = row(ts(day: 19, hour: 23, minute: 59))
        let after = row(ts(day: 21, hour: 0))
        let listed = DayWorkoutList.rows([late, after, before, early], onDayOf: at(day: 20, hour: 12), now: now, calendar: cal)
        XCTAssertEqual(listed.map(\.startTs), [early.startTs, late.startTs])
    }

    func testAWorkoutPastMidnightBelongsToItsStartDay() {
        let night = row(ts(day: 20, hour: 23, minute: 30), end: ts(day: 21, hour: 0, minute: 30))
        XCTAssertEqual(DayWorkoutList.rows([night], onDayOf: at(day: 20, hour: 9), now: now, calendar: cal).count, 1)
        XCTAssertTrue(DayWorkoutList.rows([night], onDayOf: at(day: 21, hour: 9), now: now, calendar: cal).isEmpty)
    }

    func testTiesAreOrderedBySportSoTheOrderIsTotal() {
        let start = ts(day: 20, hour: 8)
        let swim = row(start, sport: "Swimming")
        let run = row(start, sport: "Running")
        let listed = DayWorkoutList.rows([swim, run], onDayOf: at(day: 20, hour: 9), now: now, calendar: cal)
        XCTAssertEqual(listed.map(\.sport), ["Running", "Swimming"])
    }

    func testDropsAWorkoutStartingAfterNow() {
        let nowDate = at(day: 20, hour: 12)
        let later = row(ts(day: 20, hour: 15))
        XCTAssertTrue(DayWorkoutList.rows([later], onDayOf: nowDate, now: nowDate, calendar: cal).isEmpty)
    }

    func testMinutesPreferTheStoredDurationThenTheSpan() {
        XCTAssertEqual(DayWorkoutList.minutes(row(0, durationS: 2_700)), 45)
        XCTAssertEqual(DayWorkoutList.minutes(row(0, durationS: nil, end: 3_600)), 60)
        XCTAssertEqual(DayWorkoutList.minutes(row(0, durationS: .nan, end: 600)), 10)
        XCTAssertEqual(DayWorkoutList.minutes(row(100, durationS: nil, end: 50)), 0)
    }

    func testDaysToReadReachesTheStartOfTheDay() {
        let now = at(day: 24, hour: 12)
        // Noon on the 24th back to midnight on the 20th is 4.5 days: round up to 5, plus the margin day.
        XCTAssertEqual(DayWorkoutList.daysToRead(from: at(day: 20, hour: 12), now: now, calendar: cal), 6)
        XCTAssertEqual(DayWorkoutList.daysToRead(from: now, now: now, calendar: cal), 2)
        let reach = now.timeIntervalSince1970 - Double(DayWorkoutList.daysToRead(from: at(day: 20, hour: 12), now: now, calendar: cal)) * 86_400
        XCTAssertLessThanOrEqual(reach, cal.startOfDay(for: at(day: 20, hour: 12)).timeIntervalSince1970)
    }
}
