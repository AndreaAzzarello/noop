import XCTest
import Foundation
import WhoopStore
import WhoopProtocol
import StrandAnalytics
@testable import Strand

// fork-perf: the steps-calibration fold with and without the owner/gravity-key reuse must agree on every output.
final class StepsOwnerReuseTests: XCTestCase {
    private let midnight = 1_796_428_800          // 2026-12-05 00:00 UTC
    private let calDays = 5
    private var store: WhoopStore!
    private var registry: DeviceRegistryStore!
    private var dir: URL!

    private var reuse = StepsOwnerReuse()
    private var base: ScoringReuseSnapshot?
    private var cache: [String: (key: String, motion: Double)] = [:]

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("steps-reuse-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try await WhoopStore(path: dir.appendingPathComponent("w.sqlite").path)
        registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(PairedDevice(id: "other", brand: "WHOOP", model: "WHOOP 4.0", sourceKind: .liveBLE,
                                      capabilities: [.hr], status: .paired, addedAt: 5_000_000_000, lastSeenAt: 0))
        for off in 0..<calDays {                 // both devices wear a strap every day, with different motion
            try await bank("my-whoop", dayOffset: off, scale: 1.0)
            try await bank("other", dayOffset: off, scale: 3.0)
        }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func dayMid(_ off: Int) -> Int { midnight - off * 86_400 }

    private func bank(_ device: String, dayOffset off: Int, scale: Double, hourOffset: Int = 12) async throws {
        let t = dayMid(off) + hourOffset * 3600
        let grav = (0..<3).map { GravitySample(ts: t + $0 * 60, x: Double($0) * 0.2 * scale, y: 0.1, z: 0.9) }
        let hr = (0..<3).map { HRSample(ts: t + $0 * 60, bpm: 60 + $0) }
        try await store.insert(Streams(hr: hr, gravity: grav), deviceId: device)
    }

    /// One pass as the engine runs it, once with the memo and once from nothing; every output must match.
    @discardableResult
    private func pass(_ label: String, file: StaticString = #filePath, line: UInt = #line)
        async throws -> IntelligenceEngine.StepsMotionFold {
        let epoch = DeviceRegistryChangeCounter.ownerEpoch
        let devices = try registry.all()
        let active = (try? registry.activeDeviceId()) ?? "my-whoop"
        let witness = StepsOwnerReuse.Witness(ownerEpoch: epoch, activeId: active, fallbackId: "my-whoop")
        let snapshot = try? await store.scoringReuseSnapshot()
        let lowWater: Int? = (try? await store.scoringLowWater(since: base)) ?? nil
        func run(cache: [String: (key: String, motion: Double)], reuse: StepsOwnerReuse, lowWater: Int?) async
            -> IntelligenceEngine.StepsMotionFold {
            await IntelligenceEngine.foldStepsMotion(
                store: store, registry: registry, devices: devices, activeId: active, fallbackId: "my-whoop",
                nowLocalMidnight: midnight, tzOffset: 0, calOldest: "2000-01-01", newestDay: "2100-01-01",
                calDays: calDays, cache: cache, reuse: reuse, witness: witness, lowWater: lowWater)
        }
        let withReuse = await run(cache: cache, reuse: reuse, lowWater: lowWater)
        let fresh = await run(cache: [:], reuse: StepsOwnerReuse(), lowWater: nil)
        XCTAssertEqual(withReuse.motion, fresh.motion, label, file: file, line: line)
        XCTAssertEqual(withReuse.refSteps, fresh.refSteps, label, file: file, line: line)
        XCTAssertEqual(withReuse.cache.mapValues { "\($0.key)|\($0.motion)" },
                       fresh.cache.mapValues { "\($0.key)|\($0.motion)" }, label, file: file, line: line)
        // Calibration points and the estimates they produce, built the way the engine builds them.
        let points = withReuse.motion.sorted { $0.key < $1.key }.enumerated().map {
            StepsEstimateEngine.CalibrationPoint(motion: $1.value, steps: 1000 + Double($0) * 700)
        }
        let freshPoints = fresh.motion.sorted { $0.key < $1.key }.enumerated().map {
            StepsEstimateEngine.CalibrationPoint(motion: $1.value, steps: 1000 + Double($0) * 700)
        }
        XCTAssertEqual(points, freshPoints, label, file: file, line: line)
        let cal = StepsEstimateEngine.calibrate(points), freshCal = StepsEstimateEngine.calibrate(freshPoints)
        XCTAssertEqual(cal, freshCal, label, file: file, line: line)
        if let cal, let freshCal {
            XCTAssertEqual(withReuse.motion.mapValues { StepsEstimateEngine.estimate(motion: $0, calibration: cal) },
                           fresh.motion.mapValues { StepsEstimateEngine.estimate(motion: $0, calibration: freshCal) },
                           label, file: file, line: line)
        }
        reuse = withReuse.reuse; base = snapshot; cache = withReuse.cache
        return withReuse
    }

    private func expectHits(_ n: Int, _ label: String, line: UInt = #line) async throws {
        let fold = try await pass(label, line: line)
        XCTAssertEqual(fold.ownerHits, n, label, line: line)
    }

    func testQuietPassesReuseEveryDayAndMatchAFreshFold() async throws {
        let first = try await pass("first")
        XCTAssertEqual(first.ownerHits, 0)                       // nothing remembered yet
        XCTAssertEqual(first.ownerMisses, calDays)
        let second = try await pass("quiet")
        XCTAssertEqual(second.ownerHits, calDays)
        XCTAssertEqual(second.ownerMisses, 0)
        XCTAssertEqual(second.motion.count, calDays)
    }

    func testOwnerNeutralRegistryWritesKeepTheReuse() async throws {
        try await pass("first")
        try registry.touchLastSeen("my-whoop", at: 12_345)
        try registry.setPeripheralId("my-whoop", peripheralId: "uuid")
        try registry.rename("my-whoop", nickname: "Wrist")
        try registry.setModel("my-whoop", model: "WHOOP 4.0")
        let next = try await pass("after neutral writes")
        XCTAssertEqual(next.ownerHits, calDays)
    }

    func testSetDayOwnerInvalidatesAndTheNewOwnerShowsInTheMotion() async throws {
        let before = try await pass("first")
        try await pass("quiet")
        let day = AnalyticsEngine.dayString(dayMid(2), offsetSec: 0)
        try registry.setDayOwner(day: day, deviceId: "other", locked: true)
        let after = try await pass("after setDayOwner")
        XCTAssertEqual(after.ownerHits, 0)
        XCTAssertNotEqual(after.motion[day], before.motion[day])   // the override really changed that day
        try await expectHits(calDays, "quiet again")
    }

    func testActiveDeviceChangeArchiveAndRemoveInvalidate() async throws {
        try await pass("first")
        try await pass("quiet")
        try registry.setActive("other")
        try await expectHits(0, "after setActive(other)")
        try await expectHits(calDays, "quiet")
        try registry.setActive("my-whoop")
        try registry.archive("other")
        try await expectHits(0, "after archive")
        try await expectHits(calDays, "quiet")
        try registry.remove("other")
        try await expectHits(0, "after remove")
        try await expectHits(calDays, "quiet")
    }

    func testNewSamplesInvalidateOnlyDaysAtOrAfterTheirTimestamp() async throws {
        try await pass("first")
        try await pass("quiet")
        // New gravity on day 3 back: that day and every newer one must be read again; the older one may reuse.
        try await bank("my-whoop", dayOffset: 3, scale: 5.0, hourOffset: 18)
        let afterGravity = try await pass("after gravity insert")
        XCTAssertEqual(afterGravity.ownerHits, 1)                 // only day 4 closed below the new row
        try await expectHits(calDays, "quiet")
        // New HR from the other device on day 1 back changes who has data that day (a different probe answer).
        try await bank("other", dayOffset: 1, scale: 3.0, hourOffset: 20)
        try await expectHits(3, "after hr insert")
    }

    func testAnUpdateOnAScoredStreamDropsTheReuseEntirely() async throws {
        // A row far in the future does not touch any calibration day (it is an insert above every window end)...
        try await store.insert(Streams(rr: [RRInterval(ts: midnight + 900_000_000, rrMs: 800)]), deviceId: "my-whoop")
        try await pass("first")
        try await expectHits(calDays, "after a future insert")
        // ...but an UPDATE can change a night's input without adding a row, so it moves the store's mutation epoch and
        // the registry's owner epoch stays put: the reuse must still be dropped.
        let ownerEpoch = DeviceRegistryChangeCounter.ownerEpoch
        try await store.markFutureRrSuspectForTest(nowSeconds: midnight)
        XCTAssertEqual(DeviceRegistryChangeCounter.ownerEpoch, ownerEpoch)
        try await expectHits(0, "after update")
        try await expectHits(calDays, "quiet")
    }

    func testAnotherStoreInstanceNeverReuses() async throws {
        try await pass("first")
        let reopened = try await WhoopStore(path: dir.appendingPathComponent("w.sqlite").path)
        let low = try await reopened.scoringLowWater(since: base)
        XCTAssertNil(low)                                         // a snapshot from another instance proves nothing
    }
}
