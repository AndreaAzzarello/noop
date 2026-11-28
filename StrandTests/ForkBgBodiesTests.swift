import XCTest
@testable import Strand

// fork-perf: TEMP — pairs with ForkBgBodies.

final class ForkBgBodiesTests: XCTestCase {

    func testLinesRankTheViewsOfTheDayAndSplitByHour() {
        let hours = ["2026-11-27 23": ["TodayView": 5],
                     "2026-11-28 03": ["TodayView": 10, "TestCentreView": 40],
                     "2026-11-28 04": ["TodayView": 7, "LiquidBatteryButton": 40]]
        let lines = ForkBgBodies.lines(day: "2026-11-28", hours: hours)
        XCTAssertEqual(lines, ["2026-11-28 bg bodies: total=97 | 1) LiquidBatteryButton=40 | 2) TestCentreView=40 | 3) TodayView=17",
                               "2026-11-28 bg bodies by hour: 03h=50 04h=47"])
        XCTAssertTrue(ForkBgBodies.lines(day: "2026-11-29", hours: hours).isEmpty)
    }

    func testOnlyTheTwentyMostEvaluatedViewsAreListed() {
        var counts: [String: Int] = [:]
        for i in 0..<30 { counts["V\(i)"] = i + 1 }
        let line = ForkBgBodies.lines(day: "2026-11-28", hours: ["2026-11-28 03": counts])[0]
        XCTAssertEqual(line.components(separatedBy: " | ").count, 21)   // header + 20
        XCTAssertTrue(line.contains("1) V29=30"))
        XCTAssertFalse(line.contains("V9="))
    }

    @MainActor
    func testNoteCountsOnlyWhileTheCachedStateIsBackground() {
        let saved = LiveUIGate.current
        defer { LiveUIGate.current = saved }
        let gate = LiveUIGate()
        LiveUIGate.current = gate
        let name = "ProbeTest-\(UUID().uuidString)"
        func count() -> Int {
            ForkBgBodies.store.snapshot().values.reduce(0) { $0 + ($1[name] ?? 0) }
        }
        XCTAssertTrue(ForkBgBodies.note(name))
        gate.setState(.inactive)
        ForkBgBodies.note(name)
        XCTAssertEqual(count(), 0)
        gate.setState(.background)
        ForkBgBodies.note(name); ForkBgBodies.note(name)
        XCTAssertEqual(count(), 2)
    }

    func testStorePersistsAndFoldsNamesPastTheCap() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bg-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ForkBgBodies.Store(fileURL: url)
        for i in 0..<(ForkBgBodies.namesPerHour + 5) { store.add("V\(i)", hour: "2026-11-28 03") }
        store.persist()
        let reload = ForkBgBodies.Store(fileURL: url).snapshot()["2026-11-28 03"] ?? [:]
        XCTAssertEqual(reload.count, ForkBgBodies.namesPerHour + 1)
        XCTAssertEqual(reload[ForkBgBodies.otherName], 5)
    }
}
