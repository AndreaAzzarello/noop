import XCTest
import StrandAnalytics
import WhoopProtocol
@testable import Strand

/// Synthetic days only: every series below is generated here from plateaus and a fixed-seed noise, shaped like a
/// long day of several efforts with rests that stay above the detector's elevated floor (a tournament). No
/// recorded data is used or committed.
final class AutoWorkoutBlockSplitterTests: XCTestCase {

    // MARK: Fixtures

    /// A level held from minute `from` up to (not including) minute `to`.
    private struct Plateau { let from: Int; let to: Int; let bpm: Int }

    private let t0 = 1_800_000_000
    private let resting = 41   // detector floor = 71

    /// 1 Hz series over `[0, totalMin)` minutes: `base` everywhere, later plateaus overriding earlier ones, with
    /// deterministic noise of at most ±3 bpm (xorshift, fixed seed) so no run depends on a lucky constant series.
    private func series(totalMin: Int, base: Int, plateaus: [Plateau], seed: UInt64 = 0x9E3779B97F4A7C15)
        -> [(ts: Int, bpm: Int)] {
        var state = seed
        func noise() -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % 7) - 3
        }
        return (0..<(totalMin * 60)).map { sec in
            let minute = sec / 60
            let level = plateaus.last { minute >= $0.from && minute < $0.to }?.bpm ?? base
            return (ts: t0 + sec, bpm: level + noise())
        }
    }

    private func window(_ hr: [(ts: Int, bpm: Int)]) -> DetectedWorkout {
        DetectedWorkout(startSec: hr.first!.ts, endSec: hr.last!.ts, avgBpm: 0, peakBpm: 0,
                        durationMin: (hr.last!.ts - hr.first!.ts) / 60)
    }

    /// The tournament-shaped day: warm-up, a short bout, an approach plus bout, a bout pair with a 15-minute easy
    /// stretch between them, and a last short bout. Rests sit at 85 (above the floor of 71), recovery at 115.
    private var tournamentPlan: [Plateau] {
        [Plateau(from: 20, to: 40, bpm: 130),     // warm-up
         Plateau(from: 90, to: 95, bpm: 150),     // bout 1
         Plateau(from: 130, to: 150, bpm: 105),   // approach (below the block threshold)
         Plateau(from: 150, to: 156, bpm: 165),   // bout 2
         Plateau(from: 200, to: 212, bpm: 165),   // bout 3
         Plateau(from: 212, to: 227, bpm: 125),   // 15 minutes easy, still above the threshold
         Plateau(from: 227, to: 235, bpm: 175),   // bout 4
         Plateau(from: 235, to: 270, bpm: 115),   // recovery
         Plateau(from: 275, to: 279, bpm: 160)]   // last bout
    }

    private func minutes(_ w: DetectedWorkout) -> (start: Double, end: Double) {
        (Double(w.startSec - t0) / 60, Double(w.endSec - t0) / 60)
    }

    // MARK: The problem this layer exists for

    func testUpstreamDetectorSeesTheWholeDayAsOneSpan() {
        let hr = series(totalMin: 320, base: 85, plateaus: tournamentPlan)
        let detected = AutoWorkoutDetector.detect(hr: hr, restingBpm: resting)
        XCTAssertEqual(detected.count, 1, "the fixture must reproduce one all-day span, or the rest proves nothing")
        XCTAssertGreaterThan(detected[0].durationMin, 300)
    }

    func testTournamentDayIsSplitIntoItsBlocksInOrder() {
        let hr = series(totalMin: 320, base: 85, plateaus: tournamentPlan)
        let parent = AutoWorkoutDetector.detect(hr: hr, restingBpm: resting)[0]
        let blocks = AutoWorkoutBlockSplitter.split(parent, hr: hr, restingBpm: resting)

        let expected: [(Double, Double)] = [(20, 40), (90, 95), (150, 156), (200, 235), (275, 279)]
        XCTAssertEqual(blocks.count, expected.count)
        for (block, plan) in zip(blocks, expected) {
            let m = minutes(block)
            XCTAssertEqual(m.start, plan.0, accuracy: 3, "start of \(plan)")
            XCTAssertEqual(m.end, plan.1, accuracy: 3, "end of \(plan)")
        }
        XCTAssertEqual(blocks.map(\.startSec), blocks.map(\.startSec).sorted())
        // The 15-minute easy stretch between bouts 3 and 4 stays inside one block.
        XCTAssertTrue(blocks.contains { minutes($0).start < 205 && minutes($0).end > 230 })
        for block in blocks {
            XCTAssertEqual(block.durationMin, (block.endSec - block.startSec) / 60)
            XCTAssertGreaterThan(block.peakBpm, block.avgBpm)
        }
    }

    // MARK: Pause length

    func testOnlyAPauseOfTwentyMinutesOrMoreDivides() {
        // Two ten-minute efforts joined by a rest. Gaps well clear of the 20-minute boundary: smoothing moves each
        // block edge by up to a minute, so the measured gap is the plateau gap plus about two minutes.
        for (pause, divides) in [(8, false), (15, false), (25, true), (45, true), (54, true)] {
            let firstEnd = 30 + 10
            let plan = [Plateau(from: 30, to: firstEnd, bpm: 150),
                        Plateau(from: firstEnd + pause, to: firstEnd + pause + 10, bpm: 150)]
            let hr = series(totalMin: firstEnd + pause + 40, base: 90, plateaus: plan)
            let w = window(hr)
            let result = AutoWorkoutBlockSplitter.split(w, hr: hr, restingBpm: resting)
            XCTAssertEqual(result.count > 1, divides, "pause of \(pause) min")
            if !divides { XCTAssertEqual(result, [w], "no split must return the candidate untouched") }
        }
    }

    func testShortDipsInsideABlockNeverDivideIt() {
        // 90 minutes at 150 with a two-minute dip to 95 every ten minutes.
        let dips = (1..<9).map { Plateau(from: 10 * $0, to: 10 * $0 + 2, bpm: 95) }
        let hr = series(totalMin: 100, base: 150, plateaus: dips)
        let w = window(hr)
        XCTAssertEqual(AutoWorkoutBlockSplitter.split(w, hr: hr, restingBpm: resting), [w])
    }

    // MARK: Ordinary workouts stay as they are

    func testOrdinaryWorkoutComesBackIdenticalToTheDetectorOutput() {
        // Warm-up ramp, an hour at 145, cool-down; rest at 60 below the floor.
        let plan = [Plateau(from: 10, to: 15, bpm: 110), Plateau(from: 15, to: 75, bpm: 145),
                    Plateau(from: 75, to: 80, bpm: 100)]
        let hr = series(totalMin: 100, base: 60, plateaus: plan)
        let detected = AutoWorkoutDetector.detect(hr: hr, restingBpm: resting)
        XCTAssertEqual(detected.count, 1)
        for w in detected {
            XCTAssertEqual(AutoWorkoutBlockSplitter.split(w, hr: hr, restingBpm: resting), [w])
        }
        let expanded = AutoWorkoutBlocks.expand(detected, hr: hr, restingBpm: resting)
        XCTAssertEqual(expanded, detected.map { AutoDetectBlock(workout: $0, isDerived: false) })
    }

    func testAnyHighDayWithNoRestStaysWhole() {
        let hr = series(totalMin: 200, base: 150, plateaus: [])
        let w = window(hr)
        XCTAssertEqual(AutoWorkoutBlockSplitter.split(w, hr: hr, restingBpm: resting), [w])
    }

    func testTooFewSamplesReturnsTheCandidateUnchanged() {
        let w = DetectedWorkout(startSec: t0, endSec: t0 + 3_600, avgBpm: 120, peakBpm: 150, durationMin: 60)
        XCTAssertEqual(AutoWorkoutBlockSplitter.split(w, hr: [], restingBpm: resting), [w])
        XCTAssertEqual(AutoWorkoutBlockSplitter.split(w, hr: [(t0 + 5, 130)], restingBpm: resting), [w])
    }

    // MARK: Short blocks

    func testBlocksUnderThreeMinutesAreDroppedAndTheRestStillSplit() {
        let plan = [Plateau(from: 20, to: 32, bpm: 150),
                    Plateau(from: 80, to: 82, bpm: 150),     // two minutes: a spike, not an effort
                    Plateau(from: 140, to: 152, bpm: 150)]
        let hr = series(totalMin: 200, base: 90, plateaus: plan)
        let blocks = AutoWorkoutBlockSplitter.split(window(hr), hr: hr, restingBpm: resting)
        XCTAssertEqual(blocks.count, 2)
    }

    func testDroppingTheOnlyOtherBlockLeavesTheCandidateWhole() {
        let plan = [Plateau(from: 20, to: 40, bpm: 150), Plateau(from: 100, to: 102, bpm: 150)]
        let hr = series(totalMin: 160, base: 90, plateaus: plan)
        let w = window(hr)
        XCTAssertEqual(AutoWorkoutBlockSplitter.split(w, hr: hr, restingBpm: resting), [w])
    }

    // MARK: Second pass

    func testSecondPassSeparatesALongBlockJoinedByAnEasyStretch() {
        // Two hard efforts around a 35-minute stretch at 125: above the first threshold (about 120) so the first
        // pass keeps one 95-minute block, below the second (about 130) so the stricter pass cuts it in two.
        let plan = [Plateau(from: 30, to: 50, bpm: 170), Plateau(from: 50, to: 85, bpm: 125),
                    Plateau(from: 85, to: 105, bpm: 170)]
        let hr = series(totalMin: 140, base: 80, plateaus: plan)
        let blocks = AutoWorkoutBlockSplitter.split(window(hr), hr: hr, restingBpm: resting)
        XCTAssertEqual(blocks.count, 2)
        XCTAssertEqual(minutes(blocks[0]).end, 50, accuracy: 3)
        XCTAssertEqual(minutes(blocks[1]).start, 85, accuracy: 3)
    }

    func testSecondPassIsNotAdoptedWhenItDoesNotSplit() {
        let hr = series(totalMin: 120, base: 80, plateaus: [Plateau(from: 10, to: 100, bpm: 150)])
        let w = window(hr)
        XCTAssertEqual(AutoWorkoutBlockSplitter.split(w, hr: hr, restingBpm: resting), [w])
    }

    // MARK: Stability

    func testEdgesStayWithinTwoMinutesAcrossNoiseSeedsAndSmallParameterChanges() {
        var reference: [DetectedWorkout]?
        for seed in [0x9E3779B97F4A7C15, 0xD1B54A32D192ED03, 0x2545F4914F6CDD1D] as [UInt64] {
            for alpha in [0.47, 0.5, 0.53] {
                let hr = series(totalMin: 320, base: 85, plateaus: tournamentPlan, seed: seed)
                var params = AutoWorkoutBlockSplitter.Params.standard
                params.alpha = alpha
                let parent = window(hr)
                let blocks = AutoWorkoutBlockSplitter.split(parent, hr: hr, restingBpm: resting, params: params)
                if let reference {
                    XCTAssertEqual(blocks.count, reference.count, "seed \(seed) alpha \(alpha)")
                    for (a, b) in zip(blocks, reference) {
                        XCTAssertLessThanOrEqual(abs(a.startSec - b.startSec), 120)
                        XCTAssertLessThanOrEqual(abs(a.endSec - b.endSec), 120)
                    }
                } else {
                    reference = blocks
                }
            }
        }
        XCTAssertEqual(reference?.count, 5)
    }

    // MARK: Gate hook

    func testDerivedBlocksAskOnlyTheirOwnMinimumDuration() {
        let bout = DetectedWorkout(startSec: t0, endSec: t0 + 4 * 60, avgBpm: 150, peakBpm: 170, durationMin: 4)
        let tally = AutoWorkoutMotionGate.Tally(seconds: 241, covered: 0, moving: 0)
        var settings = AutoWorkoutMotionGate.Settings.standard
        settings.requireMotion = false
        XCTAssertEqual(AutoWorkoutMotionGate.evaluate(bout, restingBpm: resting, tally: tally,
                                                      settings: settings).verdict, .tooShort)
        settings.minMinutes = AutoWorkoutBlockSplitter.derivedMinMinutes
        XCTAssertEqual(AutoWorkoutMotionGate.evaluate(bout, restingBpm: resting, tally: tally,
                                                      settings: settings).verdict, .confirmed)
        // The intensity check still applies to a derived block.
        let easy = DetectedWorkout(startSec: t0, endSec: t0 + 4 * 60, avgBpm: 70, peakBpm: 80, durationMin: 4)
        XCTAssertEqual(AutoWorkoutMotionGate.evaluate(easy, restingBpm: resting, tally: tally,
                                                      settings: settings).verdict, .lowIntensity)
    }

    func testTraceLineCarriesCountsAndMinutesOnly() {
        let hr = series(totalMin: 320, base: 85, plateaus: tournamentPlan)
        let parent = AutoWorkoutDetector.detect(hr: hr, restingBpm: resting)[0]
        let blocks = AutoWorkoutBlockSplitter.split(parent, hr: hr, restingBpm: resting)
        let line = AutoWorkoutBlockSplitter.traceLine(parent: parent, blocks: blocks)
        XCTAssertTrue(line.hasPrefix("autoDetect split parentMin="))
        XCTAssertTrue(line.contains("blocks=5"))
        XCTAssertFalse(line.contains(String(t0)), "no timestamps in a Test Centre line")
    }
}
