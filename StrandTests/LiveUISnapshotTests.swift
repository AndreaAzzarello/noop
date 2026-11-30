import XCTest
import Combine
@testable import Strand

// fork-perf: pairs with LiveUISnapshot.

@MainActor
final class LiveUISnapshotTests: XCTestCase {

    private var saved: LiveUIGate!
    private var gate: LiveUIGate!

    override func setUp() {
        saved = LiveUIGate.current
        gate = LiveUIGate()
        LiveUIGate.current = gate
    }

    override func tearDown() { LiveUIGate.current = saved }

    private func notices(of snapshot: LiveUISnapshot) -> (count: () -> Int, keep: AnyCancellable) {
        var n = 0
        let keep = snapshot.objectWillChange.sink { n += 1 }
        return ({ n }, keep)
    }

    func testItStartsFromTheCurrentValuesAndFollowsChanges() {
        let live = LiveState()
        live.connected = true
        live.heartRate = 71
        let snapshot = LiveUISnapshot(live: live)
        XCTAssertTrue(snapshot.connected)
        XCTAssertEqual(snapshot.heartRate, 71)
        live.backfilling = true
        live.lastSyncedAt = 123
        live.batteryPct = 64
        live.charging = true
        live.heartRate = 80
        XCTAssertTrue(snapshot.backfilling)
        XCTAssertEqual(snapshot.lastSyncedAt, 123)
        XCTAssertEqual(snapshot.batteryPct, 64)
        XCTAssertEqual(snapshot.charging, true)
        XCTAssertEqual(snapshot.heartRate, 80)
    }

    func testAnEqualValueWrittenAgainSendsNoNotice() {
        let live = LiveState()
        let snapshot = LiveUISnapshot(live: live)
        let (count, keep) = notices(of: snapshot)
        withExtendedLifetime(keep) {
            live.backfilling = true
            XCTAssertEqual(count(), 1)
            live.backfilling = true; live.backfilling = true
            XCTAssertEqual(count(), 1, "equal values do not redraw the rows")
            // Only whether a sync error is set is mirrored, not its text: set once, then reworded.
            live.lastSyncError = "x"
            XCTAssertEqual(count(), 2)
            live.lastSyncError = "y"
            XCTAssertEqual(count(), 2, "a reworded error does not redraw the rows")
        }
    }

    func testInTheBackgroundTheValueLandsButTheNoticeWaitsForTheForeground() {
        let live = LiveState()
        let snapshot = LiveUISnapshot(live: live)
        let (count, keep) = notices(of: snapshot)
        withExtendedLifetime(keep) {
            gate.setState(.background)
            live.backfilling = true
            live.connected = true
            XCTAssertEqual(count(), 0, "held while backgrounded")
            XCTAssertTrue(snapshot.backfilling && snapshot.connected, "the value is current anyway")
            gate.setState(.active)
            XCTAssertEqual(count(), 1, "one notice when the app is active again")
        }
    }

    func testTheBatteryEstimateIsTheOneLiveStateComputes() {
        let live = LiveState()
        let snapshot = LiveUISnapshot(live: live)
        XCTAssertNil(snapshot.batteryEstimate)
        let t0 = 1_800_000_000
        for (i, pct) in stride(from: 96.0, through: 60.0, by: -3.0).enumerated() {
            live.bankBatterySample(pct, now: t0 + i * 8 * 3600)
        }
        XCTAssertNotNil(live.batteryEstimate)
        XCTAssertEqual(snapshot.batteryEstimate, live.batteryEstimate)
        live.batteryRatedHours = 240
        XCTAssertEqual(snapshot.batteryEstimate, live.batteryEstimate, "the rated hours feed it too")
    }

    func testOneSnapshotPerLiveStateInstance() {
        let a = LiveState(), b = LiveState()
        let first = LiveUISnapshot.shared(for: a)
        XCTAssertTrue(first === LiveUISnapshot.shared(for: a))
        XCTAssertFalse(first === LiveUISnapshot.shared(for: b))
    }
}
