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

    func testPlanTakesTheLedgerDebtCapped() {
        let short = (1...10).map { (day: "d\($0)", totalSleepMin: Optional(300.0)) }
        let debt = SleepDebt.ledger(series: short, needHours: 8).magnitudeMin
        XCTAssertGreaterThan(debt, 60)
        XCTAssertEqual(plan(debt: debt).debtExtraMin, 60)
    }
}
