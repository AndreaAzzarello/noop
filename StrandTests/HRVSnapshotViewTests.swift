import XCTest
import Foundation
import StrandAnalytics
@testable import Strand

/// #127 manual HRV snapshot — pins the pure view helpers that turn an `HRVResult` into the
/// read-out: the mean-HR derivation from the mean NN interval and the null-safe formatter. The
/// capture/analysis maths themselves live in (and are tested by) `HRVAnalyzer`; this only covers
/// the presentation logic the snapshot view adds on top.
final class HRVSnapshotViewTests: XCTestCase {

    // MARK: - meanHR (60000 / meanNN)

    func testMeanHRConvertsMeanNNToBPM() {
        // 1000 ms mean NN → exactly 60 bpm.
        XCTAssertEqual(HRVSnapshotView.meanHR(meanNN: 1000)!, 60, accuracy: 1e-9)
        // 800 ms → 75 bpm.
        XCTAssertEqual(HRVSnapshotView.meanHR(meanNN: 800)!, 75, accuracy: 1e-9)
    }

    func testMeanHRIsNilForMissingOrNonPositiveNN() {
        XCTAssertNil(HRVSnapshotView.meanHR(meanNN: nil))
        XCTAssertNil(HRVSnapshotView.meanHR(meanNN: 0))
        XCTAssertNil(HRVSnapshotView.meanHR(meanNN: -5))
    }

    // MARK: - format

    func testFormatRendersEmDashForNil() {
        XCTAssertEqual(HRVSnapshotView.format(nil, "%.0f"), "—")
    }

    func testFormatRoundsToTheGivenPrecision() {
        XCTAssertEqual(HRVSnapshotView.format(42.4, "%.0f"), "42")
        XCTAssertEqual(HRVSnapshotView.format(42.6, "%.0f"), "43")
    }

    // MARK: - Capture window (monotonic deadline)

    func testRemainingSecondsDerivesFromElapsedTime() {
        XCTAssertEqual(HRVSnapshotView.remainingSeconds(elapsedMs: 0), 60)
        XCTAssertEqual(HRVSnapshotView.remainingSeconds(elapsedMs: 1_000), 59)
        XCTAssertEqual(HRVSnapshotView.remainingSeconds(elapsedMs: 59_999), 1)
        XCTAssertEqual(HRVSnapshotView.remainingSeconds(elapsedMs: 60_000), 0)
    }

    func testACallbackDelayedPastTheDeadlineFinishesImmediately() {
        // A delayed callback at 75 s jumps to done — no decrementing a stale counter.
        XCTAssertEqual(HRVSnapshotView.remainingSeconds(elapsedMs: 75_000), 0)
    }

    func testIngestWindowClosesExactlyAtTheDeadline() {
        XCTAssertTrue(HRVSnapshotView.captureWindowOpen(elapsedMs: 0))
        XCTAssertTrue(HRVSnapshotView.captureWindowOpen(elapsedMs: 59_999))
        XCTAssertFalse(HRVSnapshotView.captureWindowOpen(elapsedMs: 60_000))
        XCTAssertFalse(HRVSnapshotView.captureWindowOpen(elapsedMs: 75_000))
    }

    // MARK: - Provisional figure (fork)

    func testProvisionalFigureRefusesTheReportedArtifactSequence() {
        XCTAssertNil(HRVSnapshotView.provisionalRMSSD([556, 1701, 556, 751, 751], elapsedMs: 10_000))
    }

    func testProvisionalFigureMatchesTheFinalReading() {
        let before = (0..<15).map { 850 + ($0 % 2 == 0 ? 5 : -5) }
        let after = (0..<15).map { 750 + ($0 % 2 == 0 ? 5 : -5) }
        let rr = before + [556, 1701, 556] + after
        let final = HRVAnalyzer.analyze(rawRR: rr.map(Double.init),
                                        maxRejectedFraction: HRVAnalyzer.defaultSpotMaxRejectedFraction)
        XCTAssertNotNil(final.rmssd)
        XCTAssertEqual(HRVSnapshotView.provisionalRMSSD(rr, elapsedMs: 30_000), final.rmssd)
    }

    func testProvisionalFigureRefusesNoisyOrOverCountedCaptures() {
        let clean = Array(repeating: [800, 810], count: 12).flatMap { $0 }
        XCTAssertNotNil(HRVSnapshotView.provisionalRMSSD(clean, elapsedMs: 30_000))
        XCTAssertNil(HRVSnapshotView.provisionalRMSSD(clean + Array(repeating: 2500, count: 14), elapsedMs: 60_000))
        XCTAssertNil(HRVSnapshotView.provisionalRMSSD(clean, elapsedMs: 10_000))
    }

    // MARK: - Snapshot constants match the Android twin

    func testSnapshotKeyAndSourceAreStable() {
        // These strings are the cross-platform contract for the saved metric series; if either
        // changes, the Android `HRV_SNAPSHOT_*` constants must change in lockstep.
        XCTAssertEqual(HRVSnapshot.metricKey, "hrv_snapshot")
        XCTAssertEqual(HRVSnapshot.sourceId, "manual-hrv")
    }
}
