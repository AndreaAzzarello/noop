import XCTest
@testable import Strand
import StrandAnalytics

@MainActor
final class ForkAlertnessDayTests: XCTestCase {
    private func phase(_ c: CircadianEngine.PhaseConfidence, tempMin: Double = 5) -> CircadianEngine.PhaseEstimate {
        .init(tempMinHour: tempMin, acrophaseHours: 17, offsetVsScheduleMinutes: 0, confidence: c, note: "")
    }

    func testReadableFitIsUsedAndLabelledByConfidence() throws {
        let solid = try XCTUnwrap(ForkAlertnessDay.tempMin(phase: phase(.solid), habitualMidsleepSec: 3 * 3_600))
        XCTAssertEqual(solid.hour, 5); XCTAssertEqual(solid.source, .measured)
        let wide = try XCTUnwrap(ForkAlertnessDay.tempMin(phase: phase(.wide), habitualMidsleepSec: nil))
        XCTAssertEqual(wide.source, .approximate)
    }

    /// `.unreadable` still carries a tempMinHour; it must never be used silently.
    func testUnreadableOrMissingFitFallsBackToTheUsualMidsleepAndSaysSo() throws {
        for p in [phase(.unreadable, tempMin: 11), nil] {
            let r = try XCTUnwrap(ForkAlertnessDay.tempMin(phase: p, habitualMidsleepSec: 3 * 3_600))
            XCTAssertEqual(r.hour, 4.5, accuracy: 1e-9)       // 23:00-07:00 sleeper: midsleep 03:00 + 1.5 h
            XCTAssertEqual(r.source, .fromSleep)
        }
        // Wraps past midnight (midsleep 23:30 -> 01:00).
        XCTAssertEqual(try XCTUnwrap(ForkAlertnessDay.tempMin(phase: nil, habitualMidsleepSec: 23 * 3_600 + 1_800)).hour,
                       1, accuracy: 1e-9)
    }

    func testNothingToAnchorOnGivesNoEstimate() {
        XCTAssertNil(ForkAlertnessDay.tempMin(phase: nil, habitualMidsleepSec: nil))
        XCTAssertNil(ForkAlertnessDay.tempMin(phase: phase(.unreadable), habitualMidsleepSec: nil))
    }

    func testCurveEndsAtThePlannedBedtimeWhenAheadOfTheWake() {
        let wake = 1_000_000
        let bed = Date(timeIntervalSince1970: TimeInterval(wake + 16 * 3_600))
        let e = ForkAlertnessDay.curveEnd(wake: wake, bedtime: bed, needMin: 480)
        XCTAssertEqual(e.ts, wake + 16 * 3_600); XCTAssertTrue(e.isBedtime)
    }

    func testCurveFallsBackToTheDayNotSpentAsleepAndNeverExceedsADay() {
        let wake = 1_000_000
        let none = ForkAlertnessDay.curveEnd(wake: wake, bedtime: nil, needMin: 450)
        XCTAssertEqual(none.ts, wake + 86_400 - 450 * 60); XCTAssertFalse(none.isBedtime)
        // A bedtime before the wake is no bedtime for this curve.
        let past = ForkAlertnessDay.curveEnd(wake: wake, bedtime: Date(timeIntervalSince1970: TimeInterval(wake - 60)), needMin: 480)
        XCTAssertFalse(past.isBedtime)
        // A weekend wake with the next alarm on Monday: the bedtime is about 40 h away, so it is not this curve's bedtime
        // (and is never clamped and labelled as one).
        let far = ForkAlertnessDay.curveEnd(wake: wake, bedtime: Date(timeIntervalSince1970: TimeInterval(wake + 40 * 3_600)), needMin: 480)
        XCTAssertFalse(far.isBedtime)
        XCTAssertEqual(far.ts, wake + 86_400 - 480 * 60)
        // Exactly a day after the wake still counts.
        XCTAssertTrue(ForkAlertnessDay.curveEnd(wake: wake, bedtime: Date(timeIntervalSince1970: TimeInterval(wake + 86_400)),
                                                needMin: 480).isBedtime)
    }
}
