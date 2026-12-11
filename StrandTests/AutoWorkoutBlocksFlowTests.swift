import XCTest
import StrandAnalytics
import WhoopProtocol
@testable import Strand

/// Selection and flow rules around the blocks: per-block exclusions, dismissal, order, and the queue that moves the
/// card to the next block. Synthetic windows only.
@MainActor
final class AutoWorkoutBlocksFlowTests: XCTestCase {

    private let t0 = 1_800_000_000

    private func w(_ startMin: Int, _ endMin: Int, avg: Int = 130) -> DetectedWorkout {
        DetectedWorkout(startSec: t0 + startMin * 60, endSec: t0 + endMin * 60, avgBpm: avg, peakBpm: avg + 25,
                        durationMin: endMin - startMin)
    }

    private func derived(_ ws: [DetectedWorkout]) -> [AutoDetectBlock] { ws.map { AutoDetectBlock(workout: $0, isDerived: true) } }

    private func saved(_ startMin: Int, _ endMin: Int) -> SavedWorkoutSpan {
        SavedWorkoutSpan(startSec: t0 + startMin * 60, endSec: t0 + endMin * 60)
    }

    // The five blocks of a long day, in minutes from the start.
    private var day: [DetectedWorkout] { [w(20, 40), w(90, 95), w(150, 156), w(200, 235), w(275, 279)] }

    // MARK: Per-block exclusion

    func testSavingOneBlockLeavesTheOthers() {
        let left = AutoWorkoutBlocks.excludingSaved(derived(day), saved: [saved(20, 40)])
        XCTAssertEqual(left.map(\.workout), Array(day.dropFirst()))
    }

    func testAnOldLongRowHidesOnlyTheBlocksItCovers() {
        // A row saved from an earlier all-day suggestion: it covers the first three blocks, not the afternoon.
        let left = AutoWorkoutBlocks.excludingSaved(derived(day), saved: [saved(0, 170)])
        XCTAssertEqual(left.map(\.workout), [day[3], day[4]])
    }

    func testExclusionMatchesTheUpstreamDetectorsOverlapRule() {
        // The same saved span must drop a window under the detector's own step 6 and under ours, touching
        // endpoints included. One ordinary window, built from a plateau, is the oracle.
        let hr: [(ts: Int, bpm: Int)] = (0..<(60 * 60)).map { (ts: t0 + $0, bpm: ($0 >= 600 && $0 < 2_400) ? 150 : 60) }
        let window = AutoWorkoutDetector.detect(hr: hr, restingBpm: 41)
        XCTAssertEqual(window.count, 1)
        let c = window[0]
        let spans = [
            SavedWorkoutSpan(startSec: c.endSec, endSec: c.endSec + 600),          // touches the end
            SavedWorkoutSpan(startSec: c.startSec - 600, endSec: c.startSec),      // touches the start
            SavedWorkoutSpan(startSec: c.startSec + 60, endSec: c.endSec - 60),    // inside
            SavedWorkoutSpan(startSec: c.startSec - 600, endSec: c.startSec - 1),  // one second before
            SavedWorkoutSpan(startSec: c.endSec + 1, endSec: c.endSec + 600),      // one second after
        ]
        for span in spans {
            let upstreamDrops = AutoWorkoutDetector.detect(hr: hr, restingBpm: 41, savedSpans: [span]).isEmpty
            let oursDrops = AutoWorkoutBlocks.excludingSaved([AutoDetectBlock(workout: c, isDerived: false)],
                                                             saved: [span]).isEmpty
            XCTAssertEqual(oursDrops, upstreamDrops, "\(span)")
        }
    }

    // MARK: Dismissal

    func testRemainingIsOldestFirst() {
        let shuffled = derived([day[3], day[0], day[4], day[2], day[1]])
        XCTAssertEqual(AutoWorkoutBlocks.remaining(shuffled, autoDismissedTokens: [], detectedDismissedTokens: []), day)
    }

    func testIgnoringOneBlockDoesNotHideTheOthers() {
        let ignored = [AutoWorkoutBlocks.token(day[1])]
        let left = AutoWorkoutBlocks.remaining(derived(day), autoDismissedTokens: ignored, detectedDismissedTokens: [])
        XCTAssertEqual(left, [day[0], day[2], day[3], day[4]])
    }

    func testADismissedBlockStaysDismissedWhenItsEdgesMoveByTwoMinutes() {
        let ignored = [AutoWorkoutBlocks.token(day[3])]
        let moved = w(198, 237)   // same block, edges two minutes off after the day's rate grew
        let left = AutoWorkoutBlocks.remaining(derived([day[2], moved, day[4]]), autoDismissedTokens: ignored,
                                               detectedDismissedTokens: [])
        XCTAssertEqual(left, [day[2], day[4]])
    }

    func testAnUnsplitWindowKeepsTheExactTokenRuleOfToday() {
        let window = w(10, 70)
        let token = AutoWorkoutBlocks.token(window)
        XCTAssertTrue(AutoWorkoutBlocks.remaining([AutoDetectBlock(workout: window, isDerived: false)],
                                                  autoDismissedTokens: [token], detectedDismissedTokens: []).isEmpty)
        // A different window overlapping the dismissed one is NOT hidden by an exact token, as before.
        let shifted = w(12, 70)
        XCTAssertEqual(AutoWorkoutBlocks.remaining([AutoDetectBlock(workout: shifted, isDerived: false)],
                                                   autoDismissedTokens: [token], detectedDismissedTokens: []),
                       [shifted])
    }

    func testOverlapMatchingOfWholeSpansIsOffByDefaultAndOnForNonDefaultLevels() {
        let window = w(10, 70)
        let token = AutoWorkoutBlocks.token(window)
        let shifted = [AutoDetectBlock(workout: w(12, 70), isDerived: false)]
        // Default (Medium): byte-identical to the exact-token rule above.
        XCTAssertEqual(AutoWorkoutBlocks.remaining(shifted, autoDismissedTokens: [token], detectedDismissedTokens: []).count, 1)
        // Low / High (G20): the shifted window overlaps the dismissed one by far more than half, so it stays hidden.
        XCTAssertTrue(AutoWorkoutBlocks.remaining(shifted, autoDismissedTokens: [token], detectedDismissedTokens: [],
                                                  matchWholeSpansByOverlap: true).isEmpty)
        // An unrelated window is unaffected.
        let other = [AutoDetectBlock(workout: w(200, 230), isDerived: false)]
        XCTAssertEqual(AutoWorkoutBlocks.remaining(other, autoDismissedTokens: [token], detectedDismissedTokens: [],
                                                   matchWholeSpansByOverlap: true).count, 1)
    }

    func testARejectedShortWindowDoesNotHideTheFullSessionAtNonDefaultLevels() {
        let rejected = AutoWorkoutBlocks.token(w(20, 30))                      // 10 min, rejected at High
        let full = [AutoDetectBlock(workout: w(10, 70), isDerived: false)]    // the whole 60 min session
        for matchByOverlap in [false, true] {
            XCTAssertEqual(AutoWorkoutBlocks.remaining(full, autoDismissedTokens: [rejected], detectedDismissedTokens: [],
                                                       matchWholeSpansByOverlap: matchByOverlap).count, 1)
        }
        // The long dismissed window still hides a shorter one it mostly covers.
        let longRejected = AutoWorkoutBlocks.token(w(10, 70))
        let inside = [AutoDetectBlock(workout: w(20, 60), isDerived: false)]
        XCTAssertTrue(AutoWorkoutBlocks.remaining(inside, autoDismissedTokens: [longRejected], detectedDismissedTokens: [],
                                                  matchWholeSpansByOverlap: true).isEmpty)
    }

    func testKnownLimitAWindowRejectedAtAnotherLevelCanReturnShiftedAtMedium() {
        let rejected = AutoWorkoutBlocks.token(w(10, 70))
        let shifted = [AutoDetectBlock(workout: w(12, 70), isDerived: false)]
        XCTAssertTrue(AutoWorkoutBlocks.remaining(shifted, autoDismissedTokens: [rejected], detectedDismissedTokens: [],
                                                  matchWholeSpansByOverlap: true).isEmpty)
        XCTAssertEqual(AutoWorkoutBlocks.remaining(shifted, autoDismissedTokens: [rejected],
                                                   detectedDismissedTokens: []).count, 1)   // Medium: exact token only
    }

    func testLegacyDismissedIntervalsApplyToBothKindsWithTheHalfOpenRule() {
        let legacy = ["\(t0 + 90 * 60):\(t0 + 95 * 60)"]
        let left = AutoWorkoutBlocks.remaining(derived(day), autoDismissedTokens: [], detectedDismissedTokens: legacy)
        XCTAssertEqual(left, [day[0], day[2], day[3], day[4]])
        // Touching the legacy interval's end does not count (half-open), like the original selector.
        let touching = w(95, 120)
        XCTAssertEqual(AutoWorkoutBlocks.remaining([AutoDetectBlock(workout: touching, isDerived: true)],
                                                   autoDismissedTokens: [], detectedDismissedTokens: legacy),
                       [touching])
    }

    func testTheOriginalSelectorIsUnchanged() {
        let older = w(10, 40), newer = w(100, 130)
        XCTAssertEqual(Repository.selectAutoDetectCandidate([older, newer], autoDismissedTokens: [],
                                                            detectedDismissedTokens: []), newer,
                       "selectAutoDetectCandidate still picks the newest; ordering oldest-first lives in remaining")
    }

    // MARK: The headline day

    func testAfterSavingTheFirstBlocksTheAfternoonIsStillOffered() {
        // The old behaviour: one saved row from the morning made the all-day window overlap it and vanish.
        // Now the blocks outside the saved span are still offered, in order.
        let blocks = derived(day)
        let unsaved = AutoWorkoutBlocks.excludingSaved(blocks, saved: [saved(20, 160)])
        let offered = AutoWorkoutBlocks.remaining(unsaved, autoDismissedTokens: [], detectedDismissedTokens: [])
        XCTAssertEqual(offered, [day[3], day[4]])
    }

    // MARK: Queue and card flow

    func testQueueAdvancesAfterSaveWithoutAScan() {
        let model = AutoWorkoutSuggestionModel()
        model.apply(day)
        XCTAssertEqual(model.candidate, day[0])
        XCTAssertFalse(model.handledThisSession)
        model.markHandled(day[0])                       // "Save it"
        XCTAssertEqual(model.candidate, day[1])
        XCTAssertFalse(model.handledThisSession, "the next block must show at once")
    }

    func testQueueAdvancesAfterIgnoreAndEndsEmpty() {
        let model = AutoWorkoutSuggestionModel()
        model.apply(Array(day.prefix(2)))
        model.markHandled(day[0])                       // "Not a workout"
        XCTAssertEqual(model.candidate, day[1])
        model.markHandled(day[1])
        XCTAssertNil(model.candidate)
        XCTAssertTrue(model.handledThisSession)
    }

    func testAScanThatLandsBeforeTheSaveWasWrittenDoesNotBringTheBlockBack() {
        let model = AutoWorkoutSuggestionModel()
        model.apply(day)
        model.markHandled(day[0])
        model.apply(day)                                 // a scan that still lists the block just saved
        XCTAssertEqual(model.candidate, day[1])
        model.apply(Array(day.dropFirst()))              // the scan after the write
        XCTAssertEqual(model.candidate, day[1])
    }

    func testAScanKeepsOldestFirstOrder() {
        let model = AutoWorkoutSuggestionModel()
        model.apply([day[2], day[3]])
        XCTAssertEqual(model.candidate, day[2])
        model.apply(day)                                 // an earlier block appears (new data): oldest wins
        XCTAssertEqual(model.candidate, day[0])
    }

    func testQueueValueSemantics() {
        var queue = AutoWorkoutSuggestionQueue()
        XCTAssertNil(queue.current)
        queue.replace(with: day)
        XCTAssertEqual(queue.items, day)
        queue.markHandled(day[0])
        XCTAssertEqual(queue.current, day[1])
        queue.replace(with: day)
        XCTAssertEqual(queue.items, Array(day.dropFirst()))
    }
}
