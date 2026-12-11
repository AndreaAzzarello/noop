import XCTest
import WhoopStore
@testable import Strand

final class MyDayTimelineTests: XCTestCase {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }

    private func ts(day: Int = 20, hour: Int, minute: Int = 0) -> Int {
        Int(calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
            .timeIntervalSince1970)
    }

    private var dayStart: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 20))! }

    private func workout(_ start: Int, _ end: Int, sport: String = "Running", source: String = "manual") -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: sport, source: source, durationS: nil, energyKcal: nil,
                   avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }

    private func events(_ rows: [WorkoutRow], sleep: (start: Int, end: Int)? = nil) -> [MyDayTimeline.Event] {
        MyDayTimeline.events(workouts: rows, sleep: sleep, dayStart: dayStart, calendar: calendar)
    }

    func testEmptyDayHasNoEvents() {
        XCTAssertTrue(events([]).isEmpty)
    }

    func testSleepAloneIsOneEvent() {
        let e = events([], sleep: (ts(hour: 0, minute: 30), ts(hour: 7)))
        XCTAssertEqual(e.map(\.kind), [.sleep])
        XCTAssertFalse(e[0].startsBeforeDay)
    }

    func testMoreThanFourWorkoutsAreAllKeptInAscendingOrder() {
        let rows = (0..<7).map { workout(ts(hour: 6 + 2 * (6 - $0)), ts(hour: 7 + 2 * (6 - $0))) }
        let e = events(rows)
        XCTAssertEqual(e.count, 7)
        XCTAssertEqual(e.map(\.startTs), e.map(\.startTs).sorted())
    }

    func testEqualStartOrdersSleepFirstThenEndThenSourceThenSportAtAnyInputOrder() {
        let s = ts(hour: 8)
        let a = workout(s, s + 600, sport: "Walking", source: "apple")
        let b = workout(s, s + 600, sport: "Running", source: "manual")
        let c = workout(s, s + 1_200, sport: "Cycling", source: "apple")
        let sleep = (start: s, end: s + 60)
        let expected = events([a, b, c], sleep: sleep)
        XCTAssertEqual(expected.first?.kind, .sleep)
        XCTAssertEqual(expected.dropFirst().compactMap { $0.workout?.sport }, ["Walking", "Running", "Cycling"])
        for order in [[c, b, a], [b, a, c], [a, c, b]] {
            XCTAssertEqual(events(order, sleep: sleep), expected)
        }
    }

    func testOverlappingWorkoutsStayAsTwoRowsOrderedByStart() {
        let e = events([workout(ts(hour: 9, minute: 30), ts(hour: 10, minute: 30)),
                        workout(ts(hour: 9), ts(hour: 10))])
        XCTAssertEqual(e.map(\.startTs), [ts(hour: 9), ts(hour: 9, minute: 30)])
    }

    func testWorkoutCrossingMidnightKeepsItsStartDayAndFlagsTheEnd() {
        let e = events([workout(ts(hour: 23, minute: 30), ts(day: 21, hour: 0, minute: 40)),
                        workout(ts(hour: 10), ts(hour: 11))])
        XCTAssertEqual(e.map(\.endsAfterDay), [false, true])
    }

    func testSleepFromThePreviousEveningComesFirstAndIsFlagged() {
        let e = events([workout(ts(hour: 8), ts(hour: 9))], sleep: (ts(day: 19, hour: 23), ts(hour: 7)))
        XCTAssertEqual(e.first?.kind, .sleep)
        XCTAssertEqual(e.first?.startsBeforeDay, true)
    }

    func testDegenerateSleepAndWorkoutSpansAreHandled() {
        XCTAssertTrue(events([], sleep: (ts(hour: 7), ts(hour: 7))).isEmpty)
        XCTAssertEqual(events([workout(ts(hour: 8), ts(hour: 7))]).first?.endTs, ts(hour: 8))
    }
}
