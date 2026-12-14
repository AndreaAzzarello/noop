import XCTest
import StrandAnalytics
@testable import Strand

final class SleepNeedPlanTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }

    private func plan(adaptive: Bool = true, stored: Int = 480, base: Double = 480, effort: Double? = nil,
                      debt: Double = 0, wake: Date? = nil) -> SleepNeedPlan {
        SleepNeedPlan.make(adaptive: adaptive, storedNeedMin: stored, personalBaseMin: base, effort: effort,
                           debtMin: debt, latestWake: wake, now: now)
    }

    // MARK: Off reproduces today

    func testOffIsTheStoredNeedWithNoExtrasAndNoMargin() {
        let p = plan(adaptive: false, base: 570, effort: 95, debt: 200, wake: at(10))
        XCTAssertEqual(p.baseMin, 480)
        XCTAssertEqual(p.effortExtraMin, 0)
        XCTAssertEqual(p.debtExtraMin, 0)
        XCTAssertEqual(p.totalMin, 480)
        XCTAssertEqual(p.latencyMin, 0)
        XCTAssertEqual(p.bedtime, at(2), "same as NightSummary.recommendedBedtime(latestWake - 480)")
        XCTAssertEqual(p.bedtime, NightSummary.recommendedBedtime(latestWake: at(10), sleepNeedMinutes: 480, now: now))
    }

    // MARK: Adaptive

    func testAdaptiveWithNothingExtraIsBasePlusMargin() {
        let p = plan(wake: at(10))
        XCTAssertEqual(p.totalMin, 480)
        XCTAssertEqual(p.latencyMin, 15)
        XCTAssertEqual(p.inBedMin, 495)
        XCTAssertEqual(p.bedtime, at(10).addingTimeInterval(-495 * 60))
    }

    func testEffortShareThresholdSlopeAndCap() {
        XCTAssertEqual(SleepNeedPlan.effortShare(nil), 0)
        XCTAssertEqual(SleepNeedPlan.effortShare(40), 0)
        XCTAssertEqual(SleepNeedPlan.effortShare(20), 0)
        XCTAssertEqual(SleepNeedPlan.effortShare(60), 15)   // 20 × 0.75
        XCTAssertEqual(SleepNeedPlan.effortShare(100), 45)  // 45 = 60 × 0.75 = cap
        XCTAssertEqual(SleepNeedPlan.effortShare(250), 45, "out-of-range Effort is bounded")
        XCTAssertEqual(SleepNeedPlan.effortShare(.nan), 0)
    }

    func testDebtShareIsCapped() {
        XCTAssertEqual(plan(debt: 25).debtExtraMin, 25)
        XCTAssertEqual(plan(debt: 400).debtExtraMin, 60)
        XCTAssertEqual(plan(debt: -30).debtExtraMin, 0)
        XCTAssertEqual(plan(debt: .infinity).debtExtraMin, 0)
    }

    func testComponentsSumToTheTotal() {
        let p = plan(base: 500, effort: 60, debt: 20)
        XCTAssertEqual(p.baseMin, 500)
        XCTAssertEqual(p.effortExtraMin, 15)
        XCTAssertEqual(p.debtExtraMin, 20)
        XCTAssertEqual(p.totalMin, 535)
    }

    func testTotalIsClamped() {
        XCTAssertEqual(plan(base: 570, effort: 100, debt: 100).totalMin, 660, "570 + 45 + 60 = 675 → 660")
        XCTAssertEqual(plan(base: 120).totalMin, 300)
        XCTAssertEqual(plan(adaptive: false, stored: 900).totalMin, 660)
        XCTAssertEqual(plan(adaptive: false, stored: 10).totalMin, 300)
    }

    func testMissingDataFallsBackToTheDefaultNeed() {
        let p = plan(base: .nan, effort: nil, debt: 0)
        XCTAssertEqual(p.totalMin, 480)
        XCTAssertEqual(p.effortExtraMin, 0)
    }

    // MARK: Bedtime

    func testBedtimeIsNilWithoutAWakeOrOncePast() {
        XCTAssertNil(plan(wake: nil).bedtime)
        XCTAssertNil(plan(wake: at(8)).bedtime, "wake − 495 min is in the past")
    }

    // MARK: Debt through the real ledger

    func testDebtDecaysAndSkippedNightsAreNotZeroFilled() {
        // Seven short nights, then recovery: the ledger carries 0.55 of the unmet need forward.
        let short = (1...7).map { (day: "d\($0)", totalSleepMin: Optional(360.0)) }
        let debtShort = SleepDebt.ledger(series: short, needHours: 8).magnitudeMin
        XCTAssertGreaterThan(debtShort, 0)

        let recovered = short + [(day: "d8", totalSleepMin: Optional(600.0))]
        let debtRecovered = SleepDebt.ledger(series: recovered, needHours: 8).magnitudeMin
        XCTAssertLessThan(debtRecovered, debtShort)

        let withGap = short + [(day: "d8", totalSleepMin: nil)]
        XCTAssertEqual(SleepDebt.ledger(series: withGap, needHours: 8).magnitudeMin, debtShort,
                       "a night with no data is skipped, not read as a full night of debt")
    }

    // MARK: Consistency between consumers

    @MainActor
    func testCardAndNudgeShareOneNeedForTheSameInput() {
        let adaptive = NightSummary.AdaptiveNeed(personalBaseMin: 500, effort: 70, debtMin: 20)
        let smart = NightSummary.NextAlarm(latest: at(12), windowStart: nil)
        var inputs = NightSummary.Inputs(totalSleepMin: 452, efficiency: 91, deepMin: 80, remMin: 105, lightMin: 267,
                                         bedTs: 100, wakeTs: 200, earlyWakeAt: nil, smartWake: smart, strapAlarm: nil,
                                         sleepNeedMinutes: 480, now: now)
        inputs.adaptive = adaptive
        let card = NightSummary.make(inputs)

        let direct = plan(base: 500, effort: 70, debt: 20, wake: at(12))
        XCTAssertEqual(card.plan, direct, "the card's plan is the plan the nudge sync builds from the same figures")
        XCTAssertEqual(card.sleepNeedMinutes, 500, "last night is compared with the base")
        XCTAssertEqual(direct.inBedMin, 558)
        XCTAssertEqual(TonightSleepNeed.steppedMinutes(direct.inBedMin), 560, "what the nudge stores and subtracts")
        XCTAssertEqual(card.bedtime, at(12).addingTimeInterval(-Double(TonightSleepNeed.steppedMinutes(direct.inBedMin)) * 60),
                       "the card's bedtime uses the nudge's 5-minute step")
    }

    func testOffKeepsTheExactStoredNeedWithoutStepping() {
        let p = plan(adaptive: false, stored: 487, wake: at(12))
        XCTAssertEqual(p.bedtime, at(12).addingTimeInterval(-487 * 60), "487 is not a multiple of 5 and stays exact")
        XCTAssertEqual(p.bedtime, NightSummary.recommendedBedtime(latestWake: at(12), sleepNeedMinutes: 487, now: now))
    }

    // MARK: Card load key

    @MainActor
    func testLoadKeyIgnoresDataAndEffortWithTheToggleOff() {
        let data = TonightSleepNeed.DataKey(days: 30, lastDay: "2026-12-10", lastTotal: 450, newestSessionEnd: 1)
        let other = TonightSleepNeed.DataKey(days: 31, lastDay: "2026-12-11", lastTotal: 500, newestSessionEnd: 2)
        XCTAssertEqual(TonightSleepNeed.loadKey(enabled: false, stored: 480, data: data, strain: 30),
                       TonightSleepNeed.loadKey(enabled: false, stored: 480, data: other, strain: 80),
                       "off: a new day or a new Effort never restarts the card's load")
        XCTAssertNotEqual(TonightSleepNeed.loadKey(enabled: false, stored: 480, data: nil, strain: nil),
                          TonightSleepNeed.loadKey(enabled: false, stored: 540, data: nil, strain: nil),
                          "the stored need still does")
    }

    @MainActor
    func testLoadKeyMovesWithTheEffortShareOnlyWithTheToggleOn() {
        func key(_ strain: Double) -> TonightSleepNeed.LoadKey {
            TonightSleepNeed.loadKey(enabled: true, stored: 480, data: nil, strain: strain)
        }
        XCTAssertEqual(key(10), key(39), "below the 40 threshold the share is 0 for both")
        XCTAssertNotEqual(key(39), key(80))
        XCTAssertEqual(key(60), key(60.4), "same share")
    }

    // MARK: Toggle race

    @MainActor
    func testOffDuringTheReadCancelsTheOnResume() async {
        let d = suite()
        var reschedules = 0
        var release: CheckedContinuation<Void, Never>?
        let on = Task { @MainActor in
            await TonightSleepNeed.setEnabled(true, defaults: d, reschedule: { reschedules += 1 }) {
                await withCheckedContinuation { release = $0 }
                return 540
            }
        }
        while release == nil { await Task.yield() }   // the ON request is now suspended in its read
        await TonightSleepNeed.setEnabled(false, defaults: d, reschedule: { reschedules += 1 }) { 0 }
        release?.resume()
        await on.value
        XCTAssertFalse(d.bool(forKey: TonightSleepNeed.enabledKey))
        XCTAssertNil(d.object(forKey: TonightSleepNeed.tonightKey), "the resumed ON writes nothing")
        XCTAssertEqual(reschedules, 1, "only the OFF flip re-armed the reminder")
    }

    @MainActor
    func testOnWithNoInterferenceWritesAndReschedulesOnce() async {
        let d = suite()
        var reschedules = 0
        await TonightSleepNeed.setEnabled(true, defaults: d, reschedule: { reschedules += 1 }) { 540 }
        XCTAssertTrue(d.bool(forKey: TonightSleepNeed.enabledKey))
        XCTAssertEqual(d.integer(forKey: TonightSleepNeed.tonightKey), 540)
        XCTAssertEqual(reschedules, 1)
    }

    // MARK: Night card lines

    func testNightCardShowsNoNeedLinesWithTheToggleOff() {
        let off = plan(adaptive: false, wake: at(12))
        XCTAssertNil(NightSummaryCard.needTonightLine(off))
        XCTAssertEqual(NightSummaryCard.needTonightParts(off), [])
    }

    func testNightCardListsOnlyThePartsAboveZero() {
        XCTAssertNotNil(NightSummaryCard.needTonightLine(plan()))
        XCTAssertEqual(NightSummaryCard.needTonightParts(plan()).count, 2, "base + falling asleep")
        XCTAssertEqual(NightSummaryCard.needTonightParts(plan(effort: 70, debt: 20)).count, 4, "base, Effort, debt, falling asleep")
    }

    // MARK: Nudge sync (rounded, reschedules only on a change)

    @MainActor
    private func suite() -> UserDefaults {
        let name = "SleepNeedPlanTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @MainActor
    func testSteppedMinutesRoundToFive() {
        XCTAssertEqual(TonightSleepNeed.steppedMinutes(510), 510)
        XCTAssertEqual(TonightSleepNeed.steppedMinutes(511), 510)
        XCTAssertEqual(TonightSleepNeed.steppedMinutes(513), 515)
    }

    @MainActor
    func testEffort60And61DoNotRescheduleTwice() {
        let d = suite()
        var reschedules = 0
        for effort in [60.0, 61.0] {
            let p = plan(effort: effort)
            TonightSleepNeed.store(inBedMin: p.inBedMin, defaults: d) { reschedules += 1 }
        }
        XCTAssertEqual(reschedules, 1, "510 and 511 both round to 510: only the first write re-arms the reminder")
        XCTAssertEqual(d.integer(forKey: TonightSleepNeed.tonightKey), 510)
    }

    @MainActor
    func testAFiveMinuteJumpReschedulesOnce() {
        let d = suite()
        var reschedules = 0
        let tick = { reschedules += 1 }
        TonightSleepNeed.store(inBedMin: plan(effort: 60).inBedMin, defaults: d, reschedule: tick)
        XCTAssertEqual(reschedules, 1)
        TonightSleepNeed.store(inBedMin: plan(effort: 70).inBedMin, defaults: d, reschedule: tick)   // 495 + 23 = 518 → 520
        XCTAssertEqual(reschedules, 2)
        TonightSleepNeed.store(inBedMin: plan(effort: 70).inBedMin, defaults: d, reschedule: tick)
        XCTAssertEqual(reschedules, 2, "same value again: nothing to re-arm")
        XCTAssertEqual(d.integer(forKey: TonightSleepNeed.tonightKey), 520)
    }

    // MARK: Toggle

    @MainActor
    func testTurningTheToggleOffDropsTonightAndReschedulesAtOnce() {
        let d = suite()
        var reschedules = 0
        TonightSleepNeed.setEnabled(true, tonightMin: 540, defaults: d) { reschedules += 1 }
        XCTAssertEqual(WindDownNudge.effectiveNeedMinutes(defaults: d), 540)
        TonightSleepNeed.setEnabled(false, tonightMin: nil, defaults: d) { reschedules += 1 }
        XCTAssertEqual(reschedules, 2, "on and off each re-arm the reminder immediately")
        XCTAssertNil(d.object(forKey: TonightSleepNeed.tonightKey))
        XCTAssertEqual(WindDownNudge.effectiveNeedMinutes(defaults: d), WindDownNudge.sleepNeedMinutes,
                       "back to the stored need, 480 unless the user set one")
    }

    func testPlanTakesTheLedgerDebtCapped() {
        let short = (1...10).map { (day: "d\($0)", totalSleepMin: Optional(300.0)) }
        let debt = SleepDebt.ledger(series: short, needHours: 8).magnitudeMin
        XCTAssertGreaterThan(debt, 60)
        XCTAssertEqual(plan(debt: debt).debtExtraMin, 60)
    }

    // MARK: Smart Alarm caption

    func testNudgeCaptionOffIsTheOldPairForEveryLead() {
        for stored in [480, 500, 545] {
            for lead in [0, 30, 60, 90, 120] {
                // The pre-G02 text was "\(stored / 60)h \(lead)m": the adaptive span never reaches it with the switch off.
                let pair = SleepNeedPlan.nudgeLeadCaption(adaptive: false, storedNeedMin: stored, effectiveNeedMin: 550, leadMin: lead)
                XCTAssertEqual(pair.h, stored / 60, "stored \(stored) lead \(lead)")
                XCTAssertEqual(pair.m, lead, "stored \(stored) lead \(lead)")
            }
        }
    }

    func testNudgeCaptionOnIsTheRealGapBetweenReminderAndWake() {
        // 550 in-bed minutes and a 30-minute lead: the reminder is 9h 40m before the wake time.
        let pair = SleepNeedPlan.nudgeLeadCaption(adaptive: true, storedNeedMin: 480, effectiveNeedMin: 550, leadMin: 30)
        XCTAssertEqual(pair.h, 9)
        XCTAssertEqual(pair.m, 40)
        let long = SleepNeedPlan.nudgeLeadCaption(adaptive: true, storedNeedMin: 480, effectiveNeedMin: 480, leadMin: 90)
        XCTAssertEqual(long.h, 9)
        XCTAssertEqual(long.m, 30)
    }
}
