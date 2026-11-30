import XCTest
@testable import Strand

final class RepositorySleepCacheTests: XCTestCase {
    func testStaleWhenStoreIsNewerThanCache() {
        XCTAssertTrue(Repository.sleepCacheIsStale(storeNewestEnd: 2_000, cacheNewestEnd: 1_000))
    }

    func testNotStaleWhenEqualOrOlder() {
        XCTAssertFalse(Repository.sleepCacheIsStale(storeNewestEnd: 1_000, cacheNewestEnd: 1_000))
        XCTAssertFalse(Repository.sleepCacheIsStale(storeNewestEnd: 500, cacheNewestEnd: 1_000))
    }

    func testEmptyCacheWithStoredSleepIsStale() {
        XCTAssertTrue(Repository.sleepCacheIsStale(storeNewestEnd: 1_000, cacheNewestEnd: nil))
    }

    func testEmptyStoreIsNeverStale() {
        XCTAssertFalse(Repository.sleepCacheIsStale(storeNewestEnd: nil, cacheNewestEnd: 1_000))
        XCTAssertFalse(Repository.sleepCacheIsStale(storeNewestEnd: nil, cacheNewestEnd: nil))
    }
}

/// Decision table for the automatic v5-signals recompute (kept beside the other foreground-refresh tests).
final class V5SignalsDecisionTests: XCTestCase {
    func testBackgroundSkipsAndOwes() {
        let d = AppModel.v5SignalsDecision(isActive: false, sinceLast: 10_000)
        XCTAssertFalse(d.run); XCTAssertTrue(d.owe)
    }
    func testForegroundWithinIntervalSkipsWithoutDebt() {
        let d = AppModel.v5SignalsDecision(isActive: true, sinceLast: 60)
        XCTAssertFalse(d.run); XCTAssertFalse(d.owe)
    }
    func testForegroundAfterIntervalRuns() {
        let d = AppModel.v5SignalsDecision(isActive: true, sinceLast: AppModel.v5SignalsMinInterval)
        XCTAssertTrue(d.run); XCTAssertFalse(d.owe)
    }
}
