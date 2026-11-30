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
