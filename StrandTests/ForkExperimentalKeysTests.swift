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
        XCTAssertEqual(ForkGpsRoute.recordingKey, "noop.fork.gpsRouteRecording")
        XCTAssertEqual(MonthlyReportData.enabledKey, "noop.fork.monthlyReport")
        XCTAssertEqual(ForkAlertnessDay.enabledKey, "noop.fork.alertness")
        XCTAssertEqual(ForkOrthostatic.enabledKey, "noop.fork.orthostatic")
        XCTAssertEqual(ForkGhost.enabledKey, "noop.fork.ghostRun")
    }

    /// Absent means on: that is what upstream did before the switch existed.
    func testGpsRouteSwitchDefaultsOnAndGatesDistanceSportsOnly() {
        let suite = "ForkGpsRoute.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        XCTAssertTrue(ForkGpsRoute.recordingEnabled(d))
        XCTAssertTrue(ForkGpsRoute.shouldRecord(sport: "Running", defaults: d))
        XCTAssertFalse(ForkGpsRoute.shouldRecord(sport: "Yoga", defaults: d))
        d.set(false, forKey: ForkGpsRoute.recordingKey)
        XCTAssertFalse(ForkGpsRoute.recordingEnabled(d))
        XCTAssertFalse(ForkGpsRoute.shouldRecord(sport: "Running", defaults: d))
    }
}
