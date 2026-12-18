import XCTest
@testable import Strand

/// The experimental switches moved to More > Experimental features without a migration: their storage keys
/// must stay exactly as they were, or every stored value silently resets.
final class ForkExperimentalKeysTests: XCTestCase {
    func testStorageKeysAreUnchanged() {
        XCTAssertEqual(WorkoutWindowMetrics.movementKey, "noop.fork.workoutMovement")
        XCTAssertEqual(TonightSleepNeed.enabledKey, "noop.fork.adaptiveSleepNeed")
        XCTAssertEqual(LiveSessionPrefs.betaKey, "noop.liveSessionsBeta")
        XCTAssertEqual(PuffinExperiment.spo2CandidateDisplayKey, "noopSpo2CandidateDisplay")
        XCTAssertEqual(AppModel.ouraAllDayLiveHRKey, "noopOuraAllDayLiveHR")
        XCTAssertEqual(PuffinExperiment.experimentalSleepV2Key, "noopExperimentalSleepV2")
        XCTAssertEqual(PuffinExperiment.motionAwareWakeKey, "noopMotionAwareWake")
        XCTAssertEqual(RhythmConsent.enabledKey, "noopRhythmScreening")
    }
}
