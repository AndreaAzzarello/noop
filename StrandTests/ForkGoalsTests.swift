import XCTest
import StrandAnalytics
import WhoopStore
@testable import Strand

final class ForkGoalsTests: XCTestCase {

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        c.firstWeekday = 2
        return c
    }

    // 2026-12-07 is a Monday; the week runs to Sunday 2026-12-13.
    private func ts(_ day: Int, _ hour: Int, month: Int = 12) -> Int {
        Int(cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!.timeIntervalSince1970)
    }

    private func row(_ start: Int, _ sport: String = "Strength Training") -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: start + 3_600, sport: sport, source: "manual",
                   durationS: 3_600, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                   distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }

    private func sessions(_ rows: [WorkoutRow], day: String = "2026-12-10", nowDay: Int = 13) -> Int {
        ForkGoals.strengthSessions(rows: rows, weekContaining: day, now: Date(timeIntervalSince1970: TimeInterval(ts(nowDay, 23))),
                                   calendar: cal)
    }

    func testStorageKeysAreStable() {
        XCTAssertEqual(ForkGoals.Keys.steps, "noop.fork.goals.steps")
        XCTAssertEqual(ForkGoals.Keys.zoneHighMinutes, "noop.fork.goals.zoneHighMin")
        XCTAssertEqual(ForkGoals.Keys.strengthSessions, "noop.fork.goals.strengthSessions")
    }

    func testStepsFillTargetIsTheGoalWhenOnElseTheOldTenThousand() {
        XCTAssertEqual(ForkGoals.stepsFillTarget(goal: 8_000), 8_000)
        XCTAssertEqual(ForkGoals.stepsFillTarget(goal: 1), 1)
        XCTAssertEqual(ForkGoals.stepsFillTarget(goal: ForkGoals.Limits.steps), Double(ForkGoals.Limits.steps))
        // Off, negative and out of the stepper's range all keep the bar exactly as it was.
        for goal in [0, -1, -8_000, ForkGoals.Limits.steps + 1, Int.max] {
            XCTAssertEqual(ForkGoals.stepsFillTarget(goal: goal), 10_000, "goal \(goal)")
        }
    }

    func testProgressIsHiddenWhenTheGoalIsOff() {
        XCTAssertNil(ForkGoals.progress(5_000, goal: 0))
        XCTAssertNil(ForkGoals.progress(5_000, goal: -1))
    }

    func testProgressFractionIsCappedButTheValueIsKept() throws {
        let half = try XCTUnwrap(ForkGoals.progress(4_000, goal: 8_000))
        XCTAssertEqual(half.fraction, 0.5, accuracy: 1e-9)
        XCTAssertFalse(half.isMet)
        let over = try XCTUnwrap(ForkGoals.progress(12_000, goal: 8_000))
        XCTAssertEqual(over.fraction, 1)
        XCTAssertEqual(over.value, 12_000)
        XCTAssertTrue(over.isMet)
        XCTAssertEqual(try XCTUnwrap(ForkGoals.progress(-3, goal: 8)).value, 0)
    }

    func testZoneHighIsTheZoneCardTotalAndFlagsAMinimumWhileDaysAreMissing() throws {
        let rec = HRZoneMinutes.DayRecord(minutes: [0, 0, 0, 20, 10], fingerprint: 1, sampleCount: 10)
        let records = ["2026-12-07": rec, "2026-12-08": rec]
        let wed = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-09", records: records,
                                                   currentFingerprint: 1, today: "2026-12-09"))
        let row = try XCTUnwrap(ForkGoals.zoneHigh(week: wed, goal: 75))
        XCTAssertEqual(row.progress.value, wed.totalHigh)
        XCTAssertEqual(row.progress.value, 60)
        XCTAssertTrue(row.isMinimum)   // Wednesday has no record yet
        // A closed week with every day recorded is exact.
        let all = Dictionary(uniqueKeysWithValues: (7...13).map { ("2026-12-\(String(format: "%02d", $0))", rec) })
        let full = try XCTUnwrap(HRZoneMinutes.week(containing: "2026-12-09", records: all,
                                                    currentFingerprint: 1, today: "2026-12-20"))
        XCTAssertFalse(try XCTUnwrap(ForkGoals.zoneHigh(week: full, goal: 75)).isMinimum)
        XCTAssertNil(ForkGoals.zoneHigh(week: wed, goal: 0))
        XCTAssertNil(ForkGoals.zoneHigh(week: nil, goal: 75))
    }

    func testStrengthLabelsIncludeImportsAndExcludeOtherSports() {
        for s in ["Strength Training", "Traditional Strength Training", "Weightlifting", "Powerlifting", "Bodybuilding"] {
            XCTAssertTrue(ForkGoals.isStrength(sport: s), s)
        }
        for s in ["Running", "Crossfit", "Functional Fitness", "Yoga", ""] {
            XCTAssertFalse(ForkGoals.isStrength(sport: s), s)
        }
    }

    func testEverySessionOfTheSameDayCounts() {
        let rows = [row(ts(8, 7)), row(ts(8, 12)), row(ts(8, 19))]
        XCTAssertEqual(sessions(rows), 3)
    }

    func testOnlyStrengthSessionsOfThatWeekCount() {
        let rows = [row(ts(7, 8)),                 // first day of the week, in
                    row(ts(13, 20)),               // Sunday evening, in
                    row(ts(6, 20)),                // previous Sunday, out
                    row(ts(14, 8)),                // next Monday, out
                    row(ts(9, 8), "Running")]      // not strength
        XCTAssertEqual(sessions(rows, nowDay: 20), 2)
    }

    func testAWorkoutAfterNowIsNotCountedYet() {
        let rows = [row(ts(10, 8)), row(ts(11, 18))]
        XCTAssertEqual(sessions(rows, nowDay: 10), 1)
    }

    func testABadDayKeyCountsNothing() {
        XCTAssertEqual(sessions([row(ts(8, 8))], day: "not-a-day"), 0)
    }

    func testStepsPrecedenceIsStrapThenImportedThenEstimate() {
        XCTAssertEqual(ForkGoals.steps(strap: 900, imported: 700, estimate: 500), 900)
        XCTAssertEqual(ForkGoals.steps(strap: nil, imported: 700, estimate: 500), 700)
        XCTAssertEqual(ForkGoals.steps(strap: nil, imported: nil, estimate: 500), 500)
        XCTAssertNil(ForkGoals.steps(strap: nil, imported: nil, estimate: nil))
    }

    func testAZeroStrapCountIsStillARealCount() {
        // Same as the cards before: a strap that reports 0 does not fall through to Health.
        XCTAssertEqual(ForkGoals.steps(strap: 0, imported: 700, estimate: 500), 0)
    }
}
