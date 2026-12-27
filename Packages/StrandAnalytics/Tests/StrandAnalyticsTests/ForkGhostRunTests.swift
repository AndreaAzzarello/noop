import XCTest
@testable import StrandAnalytics

final class ForkGhostRunTests: XCTestCase {

    /// 100 m every 30 s.
    private func run(times: [Int64] = [0, 30, 60, 90], pause: Double = 0) -> ForkGhostRun {
        ForkGhostRun(cumulativeMeters: [0, 100, 200, 300], timesMs: times.map { $0 * 1000 }, pauseSeconds: pause)!
    }

    func testInterpolatesBetweenFixesAndSignsTheDelta() {
        XCTAssertEqual(run().time(atMeters: 150)!, 45, accuracy: 1e-9)
        XCTAssertEqual(run().delta(liveSeconds: 57, atMeters: 150)!, 12, accuracy: 1e-9)    // behind
        XCTAssertEqual(run().delta(liveSeconds: 33, atMeters: 150)!, -12, accuracy: 1e-9)   // ahead
        XCTAssertEqual(run().time(atMeters: 0), 0)
        XCTAssertEqual(run().time(atMeters: 300), 90)
    }

    func testPastTheEndThereIsNoDelta() {
        XCTAssertNil(run().delta(liveSeconds: 100, atMeters: 301))
        XCTAssertEqual(run().totalMeters, 300)
    }

    func testPauseComesOutOfTheLongestGap() {
        let paused = run(times: [0, 30, 660, 690], pause: 600)
        XCTAssertEqual(paused.seconds, [0, 30, 60, 90])
        // Without a recorded pause the stop stays, as it does in the live clock.
        XCTAssertEqual(run(times: [0, 30, 660, 690]).seconds, [0, 30, 660, 690])
    }

    func testAPauseBeforeEndComesOutOfTheTailNotOutOfAStop() {
        // A 90 s wait at a light, then paused at the finish for 10 minutes before End.
        let run = ForkGhostRun(cumulativeMeters: [0, 100, 200, 300], timesMs: [0, 30_000, 120_000, 150_000],
                               pauseSeconds: 600, endMs: 750_000)!
        XCTAssertEqual(run.seconds, [0, 30, 120, 150])
    }

    func testAPauseWithNoGapToHoldItIsNotTakenFromRunningTime() {
        XCTAssertEqual(run(times: [0, 8, 16, 24], pause: 120).seconds, [0, 8, 16, 24])
    }

    func testTooShortOrMismatchedInputIsNoReference() {
        XCTAssertNil(ForkGhostRun(cumulativeMeters: [], timesMs: []))
        XCTAssertNil(ForkGhostRun(cumulativeMeters: [0], timesMs: [0]))
        XCTAssertNil(ForkGhostRun(cumulativeMeters: [0, 1], timesMs: [0]))
    }
}
