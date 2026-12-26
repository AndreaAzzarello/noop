import XCTest
import StrandDesign
@testable import Strand

final class ForkSleepStretchTests: XCTestCase {

    private func iv(_ stage: SleepStage, _ from: Double, _ to: Double) -> SleepInterval {
        SleepInterval(stage: stage, start: from * 60, end: to * 60)
    }

    func testAnyAwakeIntervalEndsTheStretch() {
        let night = [iv(.light, 0, 60), iv(.deep, 60, 90), iv(.awake, 90, 90.5),
                     iv(.rem, 90.5, 130), iv(.light, 130, 200)]
        XCTAssertEqual(ForkSleepStretch.longestMinutes(night), 109.5)
    }

    func testNoSleepGivesNothing() {
        XCTAssertNil(ForkSleepStretch.longestMinutes([iv(.awake, 0, 30)]))
        XCTAssertNil(ForkSleepStretch.longestMinutes([]))
    }
}
