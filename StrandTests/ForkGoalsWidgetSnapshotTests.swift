import XCTest

final class ForkGoalsWidgetSnapshotTests: XCTestCase {

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        c.firstWeekday = 1   // Sunday-first on purpose: the week must still be Monday-first
        return c
    }

    // 2026-12-07 is a Monday, 2026-12-13 the Sunday that closes that week.
    private func date(_ day: Int, _ hour: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func snapshot(measuredOn measured: Date, goals: (Int, Int, Int) = (8_000, 75, 2)) -> ForkGoalsWidgetSnapshot {
        var s = ForkGoalsWidgetSnapshot()
        let day = WidgetSnapshot.localDayNumber(measured, calendar: cal)
        let week = ForkGoalsWidgetSnapshot.weekStart(now: measured, calendar: cal)
        s.steps = .init(goal: goals.0, label: "Steps today", goalText: "8,000", scope: day, value: 4_000, valueText: "4,000")
        s.zone = .init(goal: goals.1, label: "Zones 4-5", goalText: "1 h 15 min", scope: week, value: 90, valueText: "1 h 30 min")
        s.strength = .init(goal: goals.2, label: "Strength", goalText: "2", scope: week, value: 1, valueText: "1")
        s.zoneNote = "2 days without data yet"
        return s
    }

    func testKeyAndKindArePinned() {
        XCTAssertEqual(ForkGoalsWidgetSnapshot.storageKey, "noop.fork.widget.goals")
        XCTAssertEqual(ForkGoalsWidgetSnapshot.kind, "NOOPGoalsWidget")
    }

    func testGoalAtZeroHidesTheRow() {
        let rows = snapshot(measuredOn: date(10), goals: (0, 75, 0)).rows(now: date(10), calendar: cal)
        XCTAssertEqual(rows.map(\.kind), [.zone])
        XCTAssertTrue(snapshot(measuredOn: date(10), goals: (0, 0, 0)).rows(now: date(10), calendar: cal).isEmpty)
    }

    func testFractionIsCappedAndMetIsFlagged() {
        let rows = snapshot(measuredOn: date(10)).rows(now: date(10), calendar: cal)
        XCTAssertEqual(rows[0].fraction, 0.5, accuracy: 1e-9)
        XCTAssertFalse(rows[0].isMet)
        XCTAssertEqual(rows[1].fraction, 1)      // 90 of 75
        XCTAssertTrue(rows[1].isMet)
        XCTAssertEqual(rows[1].valueText, "1 h 30 min")   // the overshoot stays readable
    }

    func testNextDayShowsDashForStepsButKeepsTheWeek() {
        // Measured Wednesday, read Thursday: steps belong to Wednesday, the week is the same.
        let rows = snapshot(measuredOn: date(9)).rows(now: date(10), calendar: cal)
        XCTAssertNil(rows[0].valueText)
        XCTAssertEqual(rows[0].fraction, 0)
        XCTAssertEqual(rows[1].valueText, "1 h 30 min")
        XCTAssertEqual(rows[2].valueText, "1")
    }

    func testSundayToMondayDropsTheWeekRows() {
        let sunday = snapshot(measuredOn: date(13, 23))
        XCTAssertEqual(sunday.rows(now: date(13, 23), calendar: cal)[1].valueText, "1 h 30 min")
        let monday = sunday.rows(now: date(14, 0), calendar: cal)   // 2026-12-14 is the next Monday
        XCTAssertEqual(monday.map(\.valueText), [nil, nil, nil])
        XCTAssertNil(monday[1].note)   // the lower-bound note belongs to the old week too
    }

    func testWeekStartIsMondayFirstWhateverTheLocale() {
        let monday = ForkGoalsWidgetSnapshot.weekStart(now: date(7, 0), calendar: cal)
        for d in 7...13 { XCTAssertEqual(ForkGoalsWidgetSnapshot.weekStart(now: date(d), calendar: cal), monday, "day \(d)") }
        XCTAssertEqual(ForkGoalsWidgetSnapshot.weekStart(now: date(14), calendar: cal), monday + 7)
    }

    func testNeverMeasuredShowsDash() {
        var s = ForkGoalsWidgetSnapshot()
        s.steps = .init(goal: 8_000, label: "Steps today", goalText: "8,000")
        let rows = s.rows(now: date(10), calendar: cal)
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows[0].valueText)
    }

    func testNextMidnight() {
        XCTAssertEqual(ForkGoalsWidgetSnapshot.nextMidnight(after: date(10, 23), calendar: cal), date(11, 0))
        XCTAssertEqual(ForkGoalsWidgetSnapshot.nextMidnight(after: date(10, 0), calendar: cal), date(11, 0))
    }

    func testCodableRoundTripAndContentEquals() throws {
        var s = snapshot(measuredOn: date(10))
        s.publishedAt = date(10)
        let back = try JSONDecoder().decode(ForkGoalsWidgetSnapshot.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        var later = s
        later.publishedAt = date(11)
        XCTAssertTrue(s.contentEquals(later))
        later.steps.goal = 9_000
        XCTAssertFalse(s.contentEquals(later))
    }
}
