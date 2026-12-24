import XCTest
@testable import StrandAnalytics

final class AlertnessForecastTests: XCTestCase {
    private typealias F = AlertnessForecast
    private let day0 = 20_000 * 86_400

    /// A block from `a` to `b`, in hours relative to local midnight of the wake day (tz 0).
    private func block(_ a: Double, _ b: Double) -> F.Block {
        F.Block(start: day0 + Int(a * 3_600), end: day0 + Int(b * 3_600))
    }

    private func run(_ sleeps: [F.Block], tempMin: Double = 4.5, wake: Double = 7, end: Double = 23, tz: Int = 0) -> F.Result? {
        F.forecast(sleeps: sleeps, wake: day0 + Int(wake * 3_600), end: day0 + Int(end * 3_600),
                   tempMinHour: tempMin, tzOffsetSeconds: tz)
    }

    private var typical: [F.Block] { [block(-49, -41), block(-25, -17), block(-1, 7)] }
    private var short: [F.Block] { [block(-49, -41), block(-25, -17), block(2, 7)] }

    /// Window start/end as hours after midnight of the wake day.
    private func hrs(_ w: F.Block) -> (Double, Double) {
        (Double(w.start - day0) / 3_600, Double(w.end - day0) / 3_600)
    }

    private func assertWindows(_ got: [F.Block], _ expected: [(Double, Double)], _ what: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(got.count, expected.count, "\(what): \(got.map(hrs))", file: file, line: line)
        for (g, e) in zip(got, expected) {
            let (s, t) = hrs(g)
            XCTAssertEqual(s, e.0, accuracy: 5.0 / 60, "\(what) start", file: file, line: line)
            XCTAssertEqual(t, e.1, accuracy: 5.0 / 60, "\(what) end", file: file, line: line)
        }
    }

    // MARK: constants (Ingre et al. 2014)

    func testConstantsArePinnedToThePaper() {
        XCTAssertEqual(F.higherAsymptote, 14.3)
        XCTAssertEqual(F.lowerAsymptote, 2.4)
        XCTAssertEqual(F.wakeDecay, -0.0353)
        XCTAssertEqual(F.sleepRate, -0.3813, accuracy: 0.0001)
        XCTAssertEqual(F.brakeLevel, 12.2)
        XCTAssertEqual(F.circadianAmplitude, 2.5)
        XCTAssertEqual(F.twelveHourAmplitude, 0.5)
        XCTAssertEqual(F.twelveHourMesor, -0.5)
        XCTAssertEqual(F.inertiaStart, -5.72)
        XCTAssertEqual(F.inertiaDecay, -1.51)
        XCTAssertEqual(F.lowBelow, 9.3333, accuracy: 0.001)   // KSS >= 5
    }

    func testSleepRecoveryIsLinearBelowTheBrakeAndExponentialAbove() {
        // Below the brake: +0.80 per hour (g * (bl - ha)).
        XCTAssertEqual(F.asleep(8.0, hours: 1) - 8.0, 0.8007, accuracy: 0.001)
        // Continuous at the brake and never above the asymptote.
        XCTAssertEqual(F.asleep(12.2 - 0.8007, hours: 1), 12.2, accuracy: 0.001)
        XCTAssertLessThanOrEqual(F.asleep(8.0, hours: 100), F.higherAsymptote)
        // From the brake up: pure exponential.
        XCTAssertEqual(F.asleep(12.5, hours: 2), 14.3 - 1.8 * exp(F.sleepRate * 2), accuracy: 1e-9)
    }

    func testInertiaFadesAfterAbout90Minutes() {
        // -5.72 * exp(-1.51 * 1.5) is about -0.59; at 1 h about -1.26 (the plan's figure).
        XCTAssertEqual(F.inertiaStart * exp(F.inertiaDecay * 1), -1.26, accuracy: 0.01)
        XCTAssertEqual(F.inertiaStart * exp(F.inertiaDecay * 1.5), -0.59, accuracy: 0.01)
    }

    // MARK: worked examples (tempMin 04:30, wake 07:00); expected values from an independent 1-minute script
    // of the same equations (not from this code), rounded to the minute.

    func testTypicalDay() throws {
        let r = try XCTUnwrap(run(typical))
        assertWindows(r.peaks, [(12.417, 18.9)], "A peak")
        assertWindows(r.lows, [(7, 7.583), (22.017, 23)], "A lows")
        XCTAssertFalse(r.recentSleepLow)
    }

    func testShortNightMovesBothLows() throws {
        let a = try XCTUnwrap(run(typical)), b = try XCTUnwrap(run(short))
        assertWindows(b.peaks, [(13.567, 19.067)], "B peak")
        assertWindows(b.lows, [(7, 8.217), (21.133, 23)], "B lows")
        XCTAssertGreaterThan(hrs(b.lows[0]).1, hrs(a.lows[0]).1)   // slower morning
        XCTAssertLessThan(hrs(b.lows[1]).0, hrs(a.lows[1]).0)      // earlier evening low
    }

    func testDebtMovesTheLowsAtTheSameLastNight() throws {
        let sevenHours = [block(-49, -41), block(-25, -17), block(0, 7)]
        let debt = [block(-70.5, -65), block(-46.5, -41), block(-22.5, -17), block(0, 7)]
        let c0 = try XCTUnwrap(run(sevenHours)), c = try XCTUnwrap(run(debt))
        assertWindows(c0.peaks, [(12.733, 18.933)], "C0 peak")
        assertWindows(c0.lows, [(7, 7.667), (21.867, 23)], "C0 lows")
        assertWindows(c.peaks, [(13.117, 18.983)], "C peak")
        assertWindows(c.lows, [(7, 7.833), (21.6, 23)], "C lows")
        XCTAssertGreaterThan(hrs(c.lows[0]).1, hrs(c0.lows[0]).1)
        XCTAssertLessThan(hrs(c.lows[1]).0, hrs(c0.lows[1]).0)
    }

    func testNapAddsInertiaAndDelaysTheEveningLow() throws {
        let b = try XCTUnwrap(run(short))
        let d = try XCTUnwrap(run(short + [block(13.5, 14)]))
        assertWindows(d.peaks, [(15.667, 19.117)], "D peak")
        assertWindows(d.lows, [(7, 8.217), (14, 14.617), (21.533, 23)], "D lows")
        XCTAssertGreaterThan(hrs(d.lows[2]).0, hrs(b.lows[1]).0)
        // The nap itself leaves a gap in the curve.
        XCTAssertNil(d.points.first { $0.ts >= day0 + Int(13.6 * 3_600) && $0.ts < day0 + 14 * 3_600 })
    }

    func testLaterBodyClockMovesThePeak() throws {
        let owl = try XCTUnwrap(run(typical, tempMin: 6.5))
        assertWindows(owl.peaks, [(15.117, 20.983)], "E peak")
        assertWindows(owl.lows, [(7, 7.9)], "E lows")
        let a = try XCTUnwrap(run(typical))
        XCTAssertGreaterThan(hrs(owl.peaks[0]).0, hrs(a.peaks[0]).0 + 2)
    }

    func testVeryShortNightFlagsRecentSleep() throws {
        XCTAssertEqual(try XCTUnwrap(run([block(-49, -41), block(-25, -17), block(4, 7)])).recentSleepLow, true)
    }

    // MARK: edges

    func testNilWhenThereIsNothingToSay() {
        XCTAssertNil(run([]))
        XCTAssertNil(run(typical, end: 7))                       // end not after wake
        XCTAssertNil(run(typical, end: 7 + 25))                  // more than a day
        XCTAssertNil(run([block(8, 9)], wake: 7))                // no sleep ending by the wake
        XCTAssertNil(run(typical, tempMin: .nan))
    }

    func testOverlappingDuplicatesAreMerged() throws {
        let doubled = typical + typical + [block(-3, 1)]
        XCTAssertEqual(try XCTUnwrap(run(doubled)), try XCTUnwrap(run(typical + [block(-3, 1)])))
    }

    func testDuplicateEndingAfterTheWakeStillCountsAsTheMainNight() throws {
        // The same night from another source ends 6 min after the wake: it merges into one block that ends after 07:00.
        let r = try XCTUnwrap(run(typical + [block(-0.8, 7.1)]))
        let plain = try XCTUnwrap(run(typical))
        XCTAssertEqual(r.recentSleepLow, plain.recentSleepLow)
        // Same curve once awake (the 6 minutes under the merged block are asleep, so the first points are missing).
        let later = plain.points.filter { $0.ts >= day0 + 7 * 3_600 + 360 }
        XCTAssertEqual(r.points.count, later.count)
        XCTAssertLessThan(r.points.first!.value, later.first!.value)   // the inertia clock restarts at 07:06
    }

    func testHistoryRestartsAfterAMissingNight() throws {
        // A 30 h gap before the last two nights: the older night must not change the answer.
        let old = block(-120, -112)
        let recent = [block(-49, -41), block(-25, -17), block(-1, 7)]
        XCTAssertEqual(try XCTUnwrap(run([old] + recent)), try XCTUnwrap(run(recent)))
        XCTAssertEqual(F.history([old] + recent), recent)
    }

    func testTimeZoneOffsetIsAClockShift() throws {
        // +1 h of local offset is the same as a temperature minimum one hour earlier on the clock.
        let a = try XCTUnwrap(run(typical, tempMin: 4.5, tz: 3_600))
        let b = try XCTUnwrap(run(typical, tempMin: 3.5, tz: 0))
        XCTAssertEqual(a.points.count, b.points.count)
        for (x, y) in zip(a.points, b.points) { XCTAssertEqual(x.value, y.value, accuracy: 1e-9) }
    }

    func testCurveCrossingMidnightKeepsTheClockContinuous() throws {
        // A night 17:00 to 01:00, a curve of 20 h running past midnight.
        let r = try XCTUnwrap(run([block(-31, -23), block(-7, 1)], tempMin: 14, wake: 1, end: 21))
        XCTAssertEqual(r.points.count, 20 * 12 + 1)
        XCTAssertEqual(F.timeOfDay(day0 - 1, 0), 23.9997, accuracy: 0.001)
        XCTAssertEqual(F.timeOfDay(day0 + 3_600, 3_600), 2, accuracy: 1e-9)
        XCTAssertEqual(F.timeOfDay(day0, -3_600), 23, accuracy: 1e-9)
    }

    func testDeterministic() throws {
        XCTAssertEqual(try XCTUnwrap(run(typical)), try XCTUnwrap(run(typical)))
    }
}
