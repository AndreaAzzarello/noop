import XCTest
@testable import Strand

/// The memo that lets Liquid Today skip an unchanged reload on tab re-entry. A load writes progressively, so
/// the memo must stop vouching for the screen the moment a new load starts, and must never vouch for a key
/// older than `maxAge`.
final class LiquidLoadMemoTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testNothingIsFreshBeforeAnyLoadFinished() {
        XCTAssertFalse(LiquidLoadMemo().isFresh(for: "1-0", now: t0))
    }

    func testFinishedKeyIsFreshOnlyForThatKey() {
        let memo = LiquidLoadMemo()
        memo.finish(key: "1-0", now: t0)
        XCTAssertTrue(memo.isFresh(for: "1-0", now: t0.addingTimeInterval(1)))
        XCTAssertFalse(memo.isFresh(for: "1-1", now: t0.addingTimeInterval(1)), "another day's key")
        XCTAssertFalse(memo.isFresh(for: "2-0", now: t0.addingTimeInterval(1)), "another refresh sequence")
    }

    func testKeyExpiresAfterMaxAge() {
        let memo = LiquidLoadMemo()
        memo.finish(key: "1-0", now: t0)
        XCTAssertTrue(memo.isFresh(for: "1-0", now: t0.addingTimeInterval(LiquidLoadMemo.maxAge - 0.5)))
        XCTAssertFalse(memo.isFresh(for: "1-0", now: t0.addingTimeInterval(LiquidLoadMemo.maxAge)))
        XCTAssertFalse(memo.isFresh(for: "1-0", now: t0.addingTimeInterval(LiquidLoadMemo.maxAge + 60)))
        XCTAssertEqual(LiquidLoadMemo.maxAge, 20)
    }

    func testInvalidateMakesTheKeyStaleAndFinishRestoresIt() {
        let memo = LiquidLoadMemo()
        memo.finish(key: "1-0", now: t0)
        memo.invalidate()
        XCTAssertFalse(memo.isFresh(for: "1-0", now: t0.addingTimeInterval(1)))
        memo.finish(key: "1-0", now: t0.addingTimeInterval(2))
        XCTAssertTrue(memo.isFresh(for: "1-0", now: t0.addingTimeInterval(3)))
    }

    /// 0 -> 1 -> 0: the load for day 1 starts (invalidate) and is abandoned before it finishes, so coming
    /// back to day 0 finds no fresh key and reloads instead of trusting a half-written screen.
    func testAbandonedLoadLeavesNoFreshKeyBehind() {
        let memo = LiquidLoadMemo()
        memo.finish(key: "1-0", now: t0)                       // day 0 loaded
        XCTAssertTrue(memo.isFresh(for: "1-0", now: t0.addingTimeInterval(1)))
        memo.invalidate()                                      // the load for day 1 starts, never finishes
        XCTAssertFalse(memo.isFresh(for: "1-1", now: t0.addingTimeInterval(2)))
        XCTAssertFalse(memo.isFresh(for: "1-0", now: t0.addingTimeInterval(3)), "back on day 0: must reload")
    }
}
