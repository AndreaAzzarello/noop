import XCTest
import WhoopProtocol
@testable import StrandAnalytics

final class EnergyBankTests: XCTestCase {
    /// 2026-01-02 00:00:00 UTC; fixtures read as local clock times with offset 0.
    private let t0 = 1_767_312_000
    private func at(_ h: Int, _ m: Int = 0) -> Int { t0 + h * 3_600 + m * 60 }

    /// One sample a minute from `from` (inclusive) to `to` (exclusive) at `bpm`.
    private func hr(_ from: Int, _ to: Int, _ bpm: Int) -> [HRSample] {
        stride(from: from, to: to, by: 60).map { HRSample(ts: $0, bpm: bpm) }
    }
    private func level(_ h: Int, _ l: Double?, tz: Int = 0) -> DaytimeStress.HourPoint {
        DaytimeStress.HourPoint(hour: h, startTs: at(h) - tz, level: l, meanHR: nil, rmssd: nil)
    }
    // Resting 60, max 180: 120 bpm = zone 1, 144 = zone 3.
    private func run(charge: Double? = 70, wake: Int, now: Int, hr: [HRSample],
                     naps: [(start: Int, end: Int)] = [], stress: [DaytimeStress.HourPoint] = [],
                     onset: Int? = nil, tz: Int = 0) -> EnergyBank.Result? {
        EnergyBank.compute(charge: charge, wake: wake, now: now, nightOnset: onset ?? wake - 8 * 3_600,
                           hr: hr, naps: naps, stress: stress, tzOffsetSeconds: tz,
                           restingHR: 60, hrMax: 180)
    }

    /// The plan's worked example (Charge 70, wake 07:00): final value and the five term totals.
    func testWorkedExample() {
        var s = hr(at(7), at(13), 70)
        s += hr(at(13, 20), at(17), 70)
        s += hr(at(17), at(17, 45), 150)        // zone 3 (75 %HRR) for 45 min: E = 135
        s += hr(at(17, 45), at(18), 70)
        s += hr(at(18), at(18, 10), 125)        // zone 1 for 10 min: E = 10
        s += hr(at(18, 10), at(23), 70)
        let stress = [level(7, 1.2), level(8, 1.2), level(9, 2.4), level(10, 2.4), level(11, 2.4),
                      level(12, 0.8), level(13, 1.0), level(14, 1.4), level(15, 1.4), level(16, 1.4),
                      level(17, nil), level(18, nil), level(19, 0.6), level(20, 0.6), level(21, 0.6)]
        let r = run(wake: at(7), now: at(23), hr: s, naps: [(at(13), at(13, 20))], stress: stress)!
        XCTAssertEqual(r.value, 30.5667, accuracy: 0.001)
        XCTAssertEqual(r.totals.nap, 6.6667, accuracy: 0.001)
        XCTAssertEqual(r.totals.rest, 5.6, accuracy: 0.001)
        XCTAssertEqual(r.totals.effort, 17.4, accuracy: 0.001)
        XCTAssertEqual(r.totals.stress, 10.8, accuracy: 0.001)
        XCTAssertEqual(r.totals.base, 23.5, accuracy: 0.001)
        let t = r.totals
        XCTAssertEqual(70 + t.nap + t.rest - t.effort - t.stress - t.base, r.value, accuracy: 0.001)
        XCTAssertTrue(r.stressUsed)
    }

    func testNoChargeGivesNothing() {
        XCTAssertNil(run(charge: nil, wake: at(7), now: at(9), hr: hr(at(7), at(9), 70)))
    }

    func testClampsAtZeroAndHundred() {
        let drained = run(charge: 1, wake: at(7), now: at(9), hr: hr(at(7), at(9), 70))!
        XCTAssertEqual(drained.value, 0)
        let napped = run(charge: 95, wake: at(7), now: at(9), hr: [], naps: [(at(7), at(9))])!
        XCTAssertEqual(napped.value, 100)
    }

    func testHourWithoutHeartRateIsFlatAndDashed() {
        let r = run(wake: at(7), now: at(9), hr: hr(at(7), at(8), 70))!
        XCTAssertEqual(r.points[1].value, 68.5, accuracy: 0.001)
        XCTAssertEqual(r.points[2].value, 68.5, accuracy: 0.001)
        XCTAssertFalse(r.points[1].dashed)
        XCTAssertTrue(r.points[2].dashed)
        XCTAssertEqual(r.wornSeconds, 3_600)
        XCTAssertEqual(r.spanSeconds, 7_200)
    }

    func testEffortAndStressTakeTheLargerNotTheSum() {
        // 60 min in zone 3 (E = 180 -> 21.6) with L = 2.5 (stress 4 -> 4.0): effort wins alone.
        let r = run(wake: at(10), now: at(11), hr: hr(at(10), at(11), 150), stress: [level(10, 2.5)])!
        XCTAssertEqual(r.totals.effort, 21.6, accuracy: 0.001)
        XCTAssertEqual(r.totals.stress, 0)
        XCTAssertEqual(r.value, 70 - 21.6 - 1.5, accuracy: 0.001)
    }

    func testTwoWorkoutsInOneDayEachCountOnce() {
        var s = hr(at(9), at(9, 20), 70)
        s += hr(at(9, 20), at(9, 30), 150)      // workout A: 10 min zone 3
        s += hr(at(9, 30), at(9, 50), 70)
        s += hr(at(9, 50), at(10), 150)         // workout B: 10 min zone 3
        let r = run(wake: at(9), now: at(10), hr: s)!
        XCTAssertEqual(r.totals.effort, 0.12 * 3 * 20, accuracy: 0.001)
    }

    func testNoBaselineDropsStressAndRest() {
        let r = run(wake: at(10), now: at(11), hr: hr(at(10), at(11), 70))!
        XCTAssertFalse(r.stressUsed)
        XCTAssertEqual(r.totals.rest, 0)
        XCTAssertEqual(r.totals.stress, 0)
        XCTAssertEqual(r.value, 68.5, accuracy: 0.001)
    }

    func testWakeMidHourCountsOnlyTheFraction() {
        let r = run(wake: at(7, 30), now: at(8), hr: hr(at(7, 30), at(8), 70))!
        XCTAssertEqual(r.totals.base, 0.75, accuracy: 0.001)
    }

    func testChargeChangeShiftsTheWholeCurve() {
        let s = hr(at(7), at(10), 70)
        let a = run(charge: 60, wake: at(7), now: at(10), hr: s)!
        let b = run(charge: 72, wake: at(7), now: at(10), hr: s)!
        for (x, y) in zip(a.points, b.points) { XCTAssertEqual(y.value - x.value, 12, accuracy: 0.001) }
    }

    /// Late data must not change what a complete hour already said.
    func testCompleteHoursAreStableWhenDataArrivesLater() {
        var s = hr(at(7), at(9), 70)
        s += hr(at(9), at(10), 150)
        s += hr(at(10), at(12), 70)
        let stress = [level(7, 1.2), level(8, 2.4), level(9, nil), level(10, 0.5), level(11, 0.5)]
        let live = run(wake: at(7), now: at(10), hr: s.filter { $0.ts < at(10) }, stress: stress)!
        let later = run(wake: at(7), now: at(12), hr: s, stress: stress)!
        XCTAssertEqual(live.points.map(\.value), Array(later.points.prefix(live.points.count)).map(\.value))
    }

    func testCurveContinuesPastMidnightAndPausesAfterFortyHours() {
        let onset = at(-1)                       // night began 23:00 the day before
        let s = hr(at(7), at(25, 30), 70)        // runs to 01:30 the next day
        let r = run(wake: at(7), now: at(25, 30), hr: s, onset: onset)!
        XCTAssertEqual(r.value, 70 - 1.5 * 18.5, accuracy: 0.001)
        XCTAssertNotNil(run(wake: at(7), now: onset + 40 * 3_600 - 1, hr: s, onset: onset))
        XCTAssertNil(run(wake: at(7), now: onset + 40 * 3_600, hr: s, onset: onset))
    }

    func testStressHoursAreMatchedOnTheLocalGrid() {
        // tz +1 h: the local 10:00 bucket starts at 09:00 UTC.
        let r = run(wake: at(9), now: at(10), hr: hr(at(9), at(10), 70),
                    stress: [level(10, 2.5, tz: 3_600)], tz: 3_600)!
        XCTAssertEqual(r.totals.stress, 4.0, accuracy: 0.001)
    }

    func testCauseNamesWhatMovedTheSegment() {
        var s = hr(at(8), at(9), 70)                       // calm L=0.5: +2 rest vs 1.5 base
        s += hr(at(9), at(10), 150)                        // effort 21.6
        s += hr(at(10), at(11), 70)                        // L=1.2: base only
        s += hr(at(11), at(12), 70)                        // L=2.5: stress 4.0
        let stress = [level(8, 0.5), level(10, 1.2), level(11, 2.5)]
        let r = run(wake: at(8), now: at(13), hr: s, stress: stress)!
        XCTAssertEqual(r.points.map(\.cause), [.none, .recharge, .effort, .base, .stress, .none])
    }

    func testRestRechargesWhenCalm() {
        let r = run(wake: at(10), now: at(11), hr: hr(at(10), at(11), 70), stress: [level(10, 0.5)])!
        XCTAssertEqual(r.totals.rest, 2.0, accuracy: 0.001)
        XCTAssertEqual(r.value, 70 + 2.0 - 1.5, accuracy: 0.001)
    }
}
