import XCTest
@testable import Strand
import WhoopStore

/// `NightSummary.lastNightSpan` is the extracted body of `NightSummaryCard.resolve`: it must return what the two calls it
/// replaced returned, on every kind of input the card sees.
@MainActor
final class NightLastSpanTests: XCTestCase {

    private let base = 1_700_000_000
    private var now: Date { Date(timeIntervalSince1970: Double(base + 20 * 3600)) }

    private func session(_ start: Int, _ end: Int) -> CachedSleepSession {
        CachedSleepSession(startTs: start, endTs: end, efficiency: 0.9, restingHr: 50, avgHrv: 60, stagesJSON: nil)
    }

    private func oldWay(_ sessions: [CachedSleepSession], habitual: Int?) -> (start: Int, end: Int)? {
        SleepView.mainNightSpan(NightSummary.newestWakeDaySessions(sessions, now: now) {
            Repository.dayString(Date(timeIntervalSince1970: Double($0)))
        }, habitualMidsleepSec: habitual)
    }

    private func assertSame(_ sessions: [CachedSleepSession], habitual: Int? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let old = oldWay(sessions, habitual: habitual)
        let new = NightSummary.lastNightSpan(recent: sessions, habitualMidsleepSec: habitual, now: now)
        XCTAssertEqual(old?.start, new?.start, file: file, line: line)
        XCTAssertEqual(old?.end, new?.end, file: file, line: line)
    }

    func testNoSessionsIsNil() {
        XCTAssertNil(NightSummary.lastNightSpan(recent: [], habitualMidsleepSec: nil, now: now))
    }

    func testSingleNightMatches() {
        let s = [session(base - 4 * 3600, base + 3 * 3600)]
        assertSame(s)
        let span = NightSummary.lastNightSpan(recent: s, habitualMidsleepSec: nil, now: now)
        XCTAssertEqual(span?.end, base + 3 * 3600)
    }

    func testTwoWakeDaysAndANapMatchTheOldPath() {
        let older = session(base - 30 * 3600, base - 20 * 3600)
        let night = session(base - 4 * 3600, base + 3 * 3600)
        let nap = session(base + 8 * 3600, base + 9 * 3600)
        assertSame([older, night])
        assertSame([older, night, nap])
        assertSame([older, night, nap], habitual: 3 * 3600)
    }

    func testSessionsThatEndAfterNowAreIgnored() {
        let night = session(base - 4 * 3600, base + 3 * 3600)
        let future = session(base + 19 * 3600, base + 30 * 3600)
        assertSame([night, future])
        XCTAssertEqual(NightSummary.lastNightSpan(recent: [night, future], habitualMidsleepSec: nil, now: now)?.end, base + 3 * 3600)
    }
}
