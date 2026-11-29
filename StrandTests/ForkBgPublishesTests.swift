import XCTest
@testable import Strand

// fork-perf: TEMP — pairs with ForkBgPublishes.

final class ForkBgPublishesTests: XCTestCase {

    func testReportLinesUseTheirOwnLabel() {
        let hours = ["2026-11-29 03": ["lastSyncError": 4, "connected": 1], "2026-11-29 04": ["lastSyncError": 2]]
        let lines = ForkBgBodies.lines(day: "2026-11-29", hours: hours, label: ForkBgPublishes.label)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("2026-11-29 bg publishes: total=7 | 1) lastSyncError=6 | 2) connected=1"), lines[0])
        XCTAssertTrue(lines[1].hasPrefix("2026-11-29 bg publishes by hour: 03h=5 04h=2"), lines[1])
    }

    @MainActor
    func testAnEmissionIsCountedInTheBackgroundOnlyAndEvenWhenTheValueIsEqual() {
        let saved = LiveUIGate.current
        defer { LiveUIGate.current = saved }
        let gate = LiveUIGate()
        LiveUIGate.current = gate
        let live = LiveState()
        let subscriptions = ForkBgPublishes.observe(live)
        func total() -> Int {
            ForkBgPublishes.store.snapshot().values.reduce(0) { $0 + ($1["lastSyncError"] ?? 0) }
        }
        let before = total()
        live.lastSyncError = "a"
        XCTAssertEqual(total(), before, "foreground: not counted")
        gate.setState(.background)
        live.lastSyncError = "a"; live.lastSyncError = "a"
        XCTAssertEqual(total(), before + 2, "background: every assignment counts, equal or not")
        withExtendedLifetime(subscriptions) {}
    }
}
