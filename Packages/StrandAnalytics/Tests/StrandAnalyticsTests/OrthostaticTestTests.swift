import XCTest
@testable import StrandAnalytics

final class OrthostaticTestTests: XCTestCase {
    private typealias T = OrthostaticTest
    private typealias P = OrthostaticTest.Packet

    private func rr(_ base: Int, _ amp: Int, _ i: Int) -> Int { base + (i % 2 == 0 ? amp : -amp) }

    /// One beat per packet, beat-accurate: each packet arrives one interval after the previous one.
    /// `beat(t, i)` returns the interval for a beat that starts at `t` ms.
    private func test(_ beat: (Int, Int) -> Int) -> [P] {
        var out: [P] = []
        var t = 0, i = 0
        while t < T.totalMs {
            let v = beat(t, i)
            t += v
            out.append(P(elapsedMs: t, rr: [v]))
            i += 1
        }
        return out
    }

    /// Lying 1000 +/- 20 (60 bpm, RMSSD 40), standing 750 +/- 10 (80 bpm, RMSSD 20), junk in the transition.
    private func clean(junkTransition: Bool = true) -> [P] {
        test { t, i in
            if t < T.lyingEndMs { return rr(1000, 20, i) }
            if t < T.standingStartMs - 2_000 { return junkTransition ? (i % 2 == 0 ? 400 : 1800) : rr(900, 30, i) }
            return rr(750, 10, i)
        }
    }

    private func result(_ o: T.Outcome, file: StaticString = #filePath, line: UInt = #line) -> T.Result? {
        guard case .result(let r) = o else { XCTFail("\(o)", file: file, line: line); return nil }
        return r
    }

    func testRecoversTwoDifferentLevels() {
        guard let r = result(T.evaluate(clean())) else { return }
        XCTAssertEqual(r.hrLying, 60, accuracy: 0.5)
        XCTAssertEqual(r.hrStanding, 80, accuracy: 0.5)
        XCTAssertEqual(r.hrDelta, 20, accuracy: 1.0)
        XCTAssertEqual(r.rmssdLying, 40, accuracy: 0.5)
        XCTAssertEqual(r.rmssdStanding, 20, accuracy: 0.5)
    }

    /// Different input, different output (not one lucky match).
    func testTracksAVaryingInput() {
        let p = test { t, i in t < T.lyingEndMs ? self.rr(800, 15, i) : self.rr(600, 5, i) }
        guard let r = result(T.evaluate(p)) else { return }
        XCTAssertEqual(r.hrLying, 75, accuracy: 0.5)
        XCTAssertEqual(r.hrStanding, 100, accuracy: 0.5)
        XCTAssertEqual(r.rmssdLying, 30, accuracy: 0.5)
        XCTAssertEqual(r.rmssdStanding, 10, accuracy: 0.5)
    }

    func testTransitionNeverChangesTheResult() {
        XCTAssertEqual(result(T.evaluate(clean(junkTransition: true)))?.hrStanding ?? 0,
                       result(T.evaluate(clean(junkTransition: false)))?.hrStanding ?? -1, accuracy: 0.1)
        XCTAssertEqual(result(T.evaluate(clean(junkTransition: true)))?.hrLying ?? 0,
                       result(T.evaluate(clean(junkTransition: false)))?.hrLying ?? -1, accuracy: 0.1)
    }

    func testGapInStandingWindowRefuses() {
        let p = clean().filter { !($0.elapsedMs >= 220_000 && $0.elapsedMs < 230_000) }
        XCTAssertEqual(T.evaluate(p), .invalid(.standing, .signalGap))
    }

    func testStreamStoppingEarlyRefuses() {
        let p = clean().filter { $0.elapsedMs < 250_000 }
        XCTAssertEqual(T.evaluate(p), .invalid(.standing, .signalGap))
    }

    func testNoisyLyingWindowRefuses() {
        // Two beats in five out of range (200 ms): 40% rejected, above the 35% ceiling.
        let p = test { t, i in
            if t < T.lyingEndMs { return i % 5 < 2 ? 200 : 1000 }
            return self.rr(750, 10, i)
        }
        XCTAssertEqual(T.evaluate(p), .invalid(.lying, .tooNoisy))
    }

    func testTooFewBeatsRefuses() {
        // A packet every 3.2 s: no gap above 5 s, but under 20 beats in the window.
        let sparse = (1...200).map { P(elapsedMs: $0 * 3_200, rr: [1000]) }
        XCTAssertEqual(T.evaluate(sparse), .invalid(.lying, .tooFewBeats))
    }

    func testLowCoverageRefuses() {
        // 30 beats of 600 ms in a 60 s window: enough beats, but only 30% of the time is covered.
        let p = (1...150).map { P(elapsedMs: $0 * 2_000, rr: [600]) }
        XCTAssertEqual(T.evaluate(p), .invalid(.lying, .tooFewBeats))
    }

    func testDuplicatedBeatsRefuse() {
        let p = (1...300).map { P(elapsedMs: $0 * 1_000, rr: [1000, 1000]) }
        XCTAssertEqual(T.evaluate(p), .invalid(.lying, .overCounted))
    }

    func testEmptyRefuses() {
        XCTAssertEqual(T.evaluate([]), .invalid(.lying, .signalGap))
    }

    func testBaselineNeedsSevenTestsCountingToday() {
        XCTAssertNil(T.baseline(previous: [60, 61, 62, 63, 64]))              // 5 + today = 6
        XCTAssertEqual(T.baseline(previous: [60, 61, 62, 63, 64, 65]) ?? 0, 62.5, accuracy: 1e-9) // 6 + today = 7
        XCTAssertNil(T.baseline(previous: []))
    }
}
