import XCTest

final class SmartWakeWakeCheckTests: XCTestCase {
    private let tap = Date(timeIntervalSince1970: 1_800_000_000)
    private var maximum: Date { tap.addingTimeInterval(20 * 60) }

    private func makeCheck(baseline: Double? = 55) -> SmartWakeWakeCheck {
        SmartWakeWakeCheck(doubleTapAt: tap, maximumWakeTime: maximum, sleepBaselineBPM: baseline)
    }

    /// Feeds 1 Hz samples for tap+from ... tap+to (inclusive); stops at the first non-waiting outcome.
    @discardableResult
    private func feed(
        _ check: inout SmartWakeWakeCheck, from: Int, to: Int, bpm: (Int) -> Int
    ) -> SmartWakeWakeCheck.Outcome {
        var outcome = SmartWakeWakeCheck.Outcome.waiting
        for second in from...to {
            let t = tap.addingTimeInterval(Double(second))
            outcome = check.ingest(bpm: bpm(second), at: t, now: t)
            if outcome != .waiting { return outcome }
        }
        return outcome
    }

    func testSustainedRiseConfirmsAwake() {
        var check = makeCheck()
        let outcome = feed(&check, from: 0, to: 300) { _ in 70 } // baseline 55 + 15
        XCTAssertEqual(outcome, .confirmedAwake(at: tap.addingTimeInterval(150)))
    }

    func testShortSpikeDoesNotConfirm() {
        var check = makeCheck()
        // 60 s of rise inside otherwise baseline-level heart rate.
        let outcome = feed(&check, from: 0, to: 385) { (100...160).contains($0) ? 72 : 56 }
        XCTAssertEqual(outcome, .waiting)
    }

    func testGapOverThirtySecondsResetsSeries() {
        var check = makeCheck()
        feed(&check, from: 30, to: 100) { _ in 70 }
        // 40 s of silence, then 119 s more: the series restarted, so 120 s of continuity is not reached.
        XCTAssertEqual(feed(&check, from: 141, to: 259) { _ in 70 }, .waiting)
        XCTAssertEqual(feed(&check, from: 260, to: 262) { _ in 70 }, .confirmedAwake(at: tap.addingTimeInterval(261)))
    }

    func testNoSamplesPassesDeadline() {
        var check = makeCheck()
        XCTAssertEqual(check.evaluate(at: tap.addingTimeInterval(419)), .waiting)
        XCTAssertEqual(check.evaluate(at: tap.addingTimeInterval(420)), .deadlinePassed)
    }

    func testSamplesInFirstThirtySecondsAreIgnored() {
        var check = makeCheck()
        // High from the tap: the first 30 s do not count, so proof arrives at tap+30+120, not before.
        XCTAssertEqual(feed(&check, from: 0, to: 149) { _ in 70 }, .waiting)
        XCTAssertEqual(feed(&check, from: 150, to: 150) { _ in 70 }, .confirmedAwake(at: tap.addingTimeInterval(150)))
    }

    func testSamplesAfterLastUsefulSecondAreIgnored() {
        var check = makeCheck()
        // Elevated only from tap+300: its 120 s window would end after tap+N-30 = 390.
        XCTAssertEqual(feed(&check, from: 300, to: 419) { _ in 70 }, .waiting)
    }

    func testEightyPercentBoundary() {
        // The window at tap+150 holds 121 samples: 97 elevated = 80.2 %, 96 = 79.3 %.
        var pass = makeCheck()
        XCTAssertEqual(feed(&pass, from: 30, to: 150) { $0 >= 30 + 24 ? 70 : 56 },
                       .confirmedAwake(at: tap.addingTimeInterval(150)))
        var fail = makeCheck()
        XCTAssertEqual(feed(&fail, from: 30, to: 150) { $0 >= 30 + 25 ? 70 : 56 }, .waiting)
    }

    func testThresholdIsBaselinePlusTwelve() {
        var below = makeCheck()
        XCTAssertEqual(feed(&below, from: 30, to: 150) { _ in 66 }, .waiting) // +11
        var exact = makeCheck()
        XCTAssertEqual(feed(&exact, from: 30, to: 150) { _ in 67 }, .confirmedAwake(at: tap.addingTimeInterval(150)))
    }

    func testFewerThanHundredSamplesNeverConfirm() {
        var check = makeCheck()
        // One sample every 2 s: ~61 samples per window, continuous and fully elevated.
        var outcome = SmartWakeWakeCheck.Outcome.waiting
        for second in stride(from: 30, through: 380, by: 2) {
            let t = tap.addingTimeInterval(Double(second))
            outcome = check.ingest(bpm: 75, at: t, now: t)
        }
        XCTAssertEqual(outcome, .waiting)
    }

    func testNilBaselineNeverConfirms() {
        var check = makeCheck(baseline: nil)
        XCTAssertEqual(feed(&check, from: 0, to: 389) { _ in 120 }, .waiting)
        XCTAssertEqual(check.evaluate(at: tap.addingTimeInterval(420)), .deadlinePassed)
    }

    func testDuplicateAndOutOfOrderTimestampsAreDropped() {
        var check = makeCheck()
        feed(&check, from: 30, to: 100) { _ in 70 }
        for _ in 0..<200 { // replaying an old timestamp adds nothing
            let t = tap.addingTimeInterval(100)
            XCTAssertEqual(check.ingest(bpm: 70, at: t, now: t.addingTimeInterval(1)), .waiting)
        }
        XCTAssertEqual(feed(&check, from: 101, to: 150) { _ in 70 }, .confirmedAwake(at: tap.addingTimeInterval(150)))
    }

    func testOutcomeIsSticky() {
        var check = makeCheck()
        feed(&check, from: 30, to: 150) { _ in 70 }
        XCTAssertEqual(check.evaluate(at: tap.addingTimeInterval(500)), .confirmedAwake(at: tap.addingTimeInterval(150)))
    }

    private func plan(_ kind: SmartWakeWakeCheck.RunKind, max: TimeInterval, switchOn: Bool = true, dayOn: Bool = true)
        -> SmartWakeWakeCheck.Plan {
        SmartWakeWakeCheck.plan(runKind: kind, doubleTapAt: tap, maximumWakeTime: tap.addingTimeInterval(max),
                                switchOn: switchOn, dayEnabled: dayOn)
    }

    func testPlanAtMaximumTimeSchedulesSevenMinutesAfterTap() {
        XCTAssertEqual(plan(.maximumTime, max: -24), .schedule(at: tap.addingTimeInterval(7 * 60)))
    }

    func testPlanSkipsWhenSwitchOrDayIsOff() {
        XCTAssertEqual(plan(.maximumTime, max: -24, switchOn: false), .skip(.switchOff))
        XCTAssertEqual(plan(.maximumTime, max: -24, dayOn: false), .skip(.dayOff))
        XCTAssertEqual(plan(.early, max: 20 * 60, switchOn: false), .skip(.switchOff))
    }

    func testPlanEarlyKeepsTheMaximumGuard() {
        XCTAssertEqual(plan(.early, max: 20 * 60), .schedule(at: tap.addingTimeInterval(7 * 60)))
        XCTAssertEqual(plan(.early, max: 9 * 60 - 1), .skip(.tooCloseToMaximum))
        // An insistent early run can repeat past the maximum: a tap after it still never schedules.
        XCTAssertEqual(plan(.early, max: -60), .skip(.tooCloseToMaximum))
    }

    func testNoRingWithinTwoMinutesOfMaximum() {
        // tap + 7 min <= max - 2 min  <=>  max >= tap + 9 min.
        XCTAssertTrue(SmartWakeWakeCheck.shouldSchedule(doubleTapAt: tap, maximumWakeTime: tap.addingTimeInterval(9 * 60)))
        XCTAssertFalse(SmartWakeWakeCheck.shouldSchedule(doubleTapAt: tap, maximumWakeTime: tap.addingTimeInterval(9 * 60 - 1)))
        XCTAssertFalse(SmartWakeWakeCheck.shouldSchedule(doubleTapAt: tap, maximumWakeTime: tap.addingTimeInterval(-60)))
    }
}
