import XCTest
import WhoopStore
@testable import StrandAnalytics

final class HabitualDropMeasureTests: XCTestCase {
    private func outputs(rest: Double? = 71.5, deepMin: Double = 90, endTs: Int = 1_700_030_000) -> PersistedDayOutputs {
        PersistedDayOutputs(
            daily: DailyMetric(day: "2026-12-05", totalSleepMin: 420, efficiency: 0.94, deepMin: deepMin, remMin: 110,
                               lightMin: 220, disturbances: 3, restingHr: 48, avgHrv: 61.2, recovery: 74, strain: 9.1,
                               exerciseCount: 1),
            cachedSleep: [CachedSleepSession(startTs: 1_700_000_000, endTs: endTs, efficiency: 0.94, restingHr: 48,
                                             avgHrv: 61.2, stagesJSON: "[]")],
            restScore: rest)
    }

    func testOnlyLearnedTraitsAreHabitual() {
        let h = HabitualDropMeasure.isHabitualOnly
        XCTAssertTrue(h("sleepConsistency+habitualMidsleep"))
        XCTAssertTrue(h("sleepNeedHours"))
        XCTAssertTrue(h("sleepNeedHours+sleepConsistency+habitualMidsleep"))
        XCTAssertFalse(h("sleepConsistency+hrvBaseline"))
        XCTAssertFalse(h("first"))
        XCTAssertFalse(h("none"))
        XCTAssertFalse(h("unknown"))
        XCTAssertFalse(h(""))
    }

    func testIdenticalKeyAndOutputsIsSame() {
        XCTAssertEqual(HabitualDropMeasure.verdict(priorKey: "k", priorOutputs: outputs(), freshKey: "k",
                                                   freshOutputs: outputs()), .same)
    }

    func testIdenticalKeyWithAnyDifferingStoredValueIsChanged() {
        let v = HabitualDropMeasure.verdict
        XCTAssertEqual(v("k", outputs(), "k", outputs(rest: 71.6)), .changed)
        XCTAssertEqual(v("k", outputs(), "k", outputs(deepMin: 91)), .changed)
        XCTAssertEqual(v("k", outputs(), "k", outputs(endTs: 1_700_030_060)), .changed)
        XCTAssertEqual(v("k", outputs(rest: nil), "k", outputs(rest: 0)), .changed)
    }

    func testDifferentOrMissingKeyIsUnattributableEvenWhenOutputsDiffer() {
        let v = HabitualDropMeasure.verdict
        XCTAssertEqual(v("k1", outputs(), "k2", outputs(rest: 1)), .unattributable)
        XCTAssertEqual(v("k1", outputs(), "k2", outputs()), .unattributable)
        XCTAssertEqual(v(nil, nil, "k", outputs()), .unattributable)
        XCTAssertEqual(v("k", outputs(), nil, outputs()), .unattributable)
    }

    func testLogLine() {
        XCTAssertNil(HabitualDropMeasure.logLine(same: 0, changed: 0, unattributable: 0, changedDays: []))
        XCTAssertEqual(HabitualDropMeasure.logLine(same: 19, changed: 2, unattributable: 0,
                                                   changedDays: ["2026-12-06", "2026-12-05"]),
                       "analyzeRecent habitualDrop same=19 changed=2 unattributable=0 changedDays=2026-12-06,2026-12-05")
        XCTAssertEqual(HabitualDropMeasure.logLine(same: 21, changed: 0, unattributable: 0, changedDays: []),
                       "analyzeRecent habitualDrop same=21 changed=0 unattributable=0")
    }
}
