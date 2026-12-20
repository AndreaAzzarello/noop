import XCTest
@testable import Strand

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

    // MARK: Confirmation cycle (`SmartWakeRecheck`)

    private func chain(early: Bool, links: Int = 1, fromMaximum: Int = 0, moved: Bool = false) -> SmartWakeRecheckChain {
        var chain = SmartWakeRecheckChain(maximumWakeTime: maximum, isEarly: early)
        chain.links = links
        chain.linksFromMaximum = fromMaximum
        chain.maximumMoved = moved
        return chain
    }

    private func next(_ chain: SmartWakeRecheckChain, closedAfter seconds: Double, switchOn: Bool = true,
                      dayEnabled: Bool = true, strap: Bool = true) -> SmartWakeRecheck.Step {
        SmartWakeRecheck.nextLink(chain: chain, closedAt: tap.addingTimeInterval(seconds), switchOn: switchOn,
                                  dayEnabled: dayEnabled, strapUsable: strap)
    }

    func testMaximumDirectWithoutEarlyWakeRingsAtMaximumPlusN() {
        let step = SmartWakeRecheck.maximumStart(maximumWakeTime: maximum, now: maximum, switchOn: true, dayEnabled: true,
                                                 strapUsable: true)
        XCTAssertEqual(step, .schedule(at: maximum.addingTimeInterval(7 * 60), strap: true))
        // A first sample long after the maximum starts nothing.
        XCTAssertEqual(SmartWakeRecheck.maximumStart(maximumWakeTime: maximum, now: maximum.addingTimeInterval(7 * 60),
                                                     switchOn: true, dayEnabled: true, strapUsable: true), .end(.tooLate))
    }

    func testClosedConfirmationRestartsTheCycleAfterN() {
        // Early cycle, closed 18 min before the maximum: the next link rings N later, strap included.
        XCTAssertEqual(next(chain(early: true), closedAfter: 2 * 60), .schedule(at: tap.addingTimeInterval(9 * 60), strap: true))
    }

    func testLinkCollidingWithTheArmedMaximumMovesAfterIt() {
        // Closed at max - 5 min: tap + 7 min would land at max + 2 min, around the maximum alarm that is still armed.
        XCTAssertEqual(next(chain(early: true), closedAfter: 15 * 60),
                       .schedule(at: maximum.addingTimeInterval(7 * 60), strap: true))
        // Once an earlier stop moved the maximum alarm away, nothing rings there: no shift.
        XCTAssertEqual(next(chain(early: true, moved: true), closedAfter: 15 * 60),
                       .schedule(at: tap.addingTimeInterval(22 * 60), strap: true))
    }

    func testLinkCapCountsOnlyLinksFromTheMaximum() {
        let afterMax = maximum.timeIntervalSince(tap) + 60
        XCTAssertEqual(next(chain(early: false, links: 2, fromMaximum: 2), closedAfter: afterMax),
                       .schedule(at: tap.addingTimeInterval(afterMax + 7 * 60), strap: true))
        XCTAssertEqual(next(chain(early: false, links: 3, fromMaximum: 3), closedAfter: afterMax), .end(.linkCap))
        // Before the maximum the count never ends the cycle: an early cycle with many links still continues.
        XCTAssertEqual(next(chain(early: true, links: 4), closedAfter: 60), .schedule(at: tap.addingTimeInterval(8 * 60), strap: true))
    }

    func testTimeCapIsSixtyMinutesAfterTheMaximum() {
        let limit = maximum.timeIntervalSince(tap) + 60 * 60
        XCTAssertEqual(next(chain(early: false, links: 1, fromMaximum: 1), closedAfter: limit - 7 * 60),
                       .schedule(at: tap.addingTimeInterval(limit), strap: true))
        XCTAssertEqual(next(chain(early: false, links: 1, fromMaximum: 1), closedAfter: limit - 7 * 60 + 1), .end(.timeCap))
    }

    func testSwitchOffAndDayOffEndTheCycle() {
        XCTAssertEqual(next(chain(early: true), closedAfter: 60, switchOn: false), .end(.switchOff))
        XCTAssertEqual(next(chain(early: true), closedAfter: 60, dayEnabled: false), .end(.dayOff))
        XCTAssertEqual(SmartWakeRecheck.maximumStart(maximumWakeTime: maximum, now: maximum, switchOn: false, dayEnabled: true,
                                                     strapUsable: true), .end(.switchOff))
    }

    func testStrapNotConnectedFallsBackToPhoneOnly() {
        XCTAssertEqual(next(chain(early: true), closedAfter: 60, strap: false), .schedule(at: tap.addingTimeInterval(8 * 60), strap: false))
        // Too far ahead for the firmware override: phone only as well.
        XCTAssertFalse(SmartWakeRecheck.strapReaches(usable: true, at: tap.addingTimeInterval(15 * 60), closedAt: tap))
        XCTAssertLessThanOrEqual(SmartWakeRecheck.Limits.standard.strapReach, SmartWakeFirmwareWake.maximumAhead)
        XCTAssertLessThanOrEqual(SmartWakeRecheck.Limits.standard.delay, SmartWakeFirmwareWake.maximumAhead)
    }

    func testOnlyThePendingAlarmClosesTheChainAndOnlyOnce() {
        var chain = chain(early: true)
        chain.pendingID = "A"
        chain.pendingSkipsMaximum = true
        XCTAssertFalse(chain.close(id: "B"))          // some other alarm
        XCTAssertFalse(chain.maximumMoved)
        XCTAssertTrue(chain.close(id: "A"))           // the pending one: phone Stop or strap tap, whichever comes first
        XCTAssertTrue(chain.maximumMoved)             // its stop took today's maximum alarm away
        XCTAssertFalse(chain.close(id: "A"))          // the same closure reported again schedules nothing
    }

    func testProofOfWakefulnessEndsTheCycleForGood() {
        var chain = chain(early: true)
        chain.pendingID = "A"
        XCTAssertTrue(chain.end(.awake))
        XCTAssertEqual(chain.endReason, SmartWakeRecheck.End.awake.rawValue)
        XCTAssertNil(chain.pendingID)
        XCTAssertFalse(chain.close(id: "A"))          // a closure after the proof advances nothing
        XCTAssertFalse(chain.end(.linkCap))           // the first reason stays
        XCTAssertEqual(chain.endReason, SmartWakeRecheck.End.awake.rawValue)
    }

    func testMaximumRingAfterAnEarlyWakeStillStartsACycle() {
        // An early wake that left no link (only a stub, links == 0): the maximum-time start is the same rule.
        var stub = SmartWakeRecheckChain(maximumWakeTime: maximum, isEarly: true)
        stub.pendingID = "BACKUP"
        XCTAssertEqual(stub.links, 0)
        XCTAssertEqual(SmartWakeRecheck.maximumStart(maximumWakeTime: maximum, now: maximum.addingTimeInterval(120),
                                                     switchOn: true, dayEnabled: true, strapUsable: true),
                       .schedule(at: maximum.addingTimeInterval(7 * 60), strap: true))
    }

    // MARK: Pinned baseline

    func testFirstKnownBaselineSticksAcrossLinks() {
        var c = chain(early: true)
        XCTAssertNil(c.adoptBaseline(nil))            // link 1 after a relaunch: nothing known yet
        XCTAssertEqual(c.adoptBaseline(52), 52)       // first known value is pinned
        XCTAssertEqual(c.adoptBaseline(60), 52)       // a different later value never replaces it
        XCTAssertEqual(c.adoptBaseline(nil), 52)      // the controller lost its buffer: the pinned value is reused
    }

    func testChainWrittenBeforeTheBaselineFieldStillDecodes() throws {
        let original = chain(early: true, links: 2)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        json.removeValue(forKey: "sleepBaselineBPM")
        let old = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(SmartWakeRecheckChain.self, from: old)
        XCTAssertNil(decoded.sleepBaselineBPM)
        XCTAssertEqual(decoded, original)
        var pinned = original
        _ = pinned.adoptBaseline(55)
        XCTAssertEqual(try JSONDecoder().decode(SmartWakeRecheckChain.self, from: JSONEncoder().encode(pinned)).sleepBaselineBPM, 55)
    }

    // MARK: Withdrawal (switch or day turned off while a confirmation is pending)

    private func pending(links: Int = 1, id: String? = "P") -> SmartWakeRecheckChain {
        var c = chain(early: true, links: links)
        c.pendingID = id
        return c
    }

    func testWithdrawalOnSwitchOffAndDayOff() {
        XCTAssertEqual(SmartWakeRecheck.withdrawal(chain: pending(), switchOn: false, dayEnabled: true), .switchOff)
        XCTAssertEqual(SmartWakeRecheck.withdrawal(chain: pending(), switchOn: true, dayEnabled: false), .dayOff)
        XCTAssertEqual(SmartWakeRecheck.withdrawal(chain: pending(), switchOn: false, dayEnabled: false), .switchOff)
    }

    func testWithdrawalNeverTouchesStubClosedOrIdleChains() {
        XCTAssertNil(SmartWakeRecheck.withdrawal(chain: pending(links: 0), switchOn: false, dayEnabled: false))   // early-wake backup
        var closed = pending()
        XCTAssertTrue(closed.end(.awake))
        XCTAssertNil(SmartWakeRecheck.withdrawal(chain: closed, switchOn: false, dayEnabled: false))
        XCTAssertNil(SmartWakeRecheck.withdrawal(chain: pending(id: nil), switchOn: false, dayEnabled: false))
        XCTAssertNil(SmartWakeRecheck.withdrawal(chain: pending(), switchOn: true, dayEnabled: true))
    }

    func testChainSurvivesEncodingSoACapCannotBeResetByARelaunch() throws {
        var original = chain(early: true, links: 2, fromMaximum: 1, moved: true)
        original.pendingID = "ABC"
        let data = try JSONEncoder().encode(original)
        XCTAssertEqual(try JSONDecoder().decode(SmartWakeRecheckChain.self, from: data), original)
    }
}
