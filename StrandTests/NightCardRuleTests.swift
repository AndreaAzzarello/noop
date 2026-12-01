import XCTest
import WhoopStore
@testable import Strand

/// fork: when the Today Night card carries a sleep block. "Now" is Saturday 28 Nov 2026, 14:35 in Rome, the moment the card
/// failed to show.
@MainActor
final class NightCardRuleTests: XCTestCase {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }

    private func ts(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Int {
        Int(calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!.timeIntervalSince1970)
    }

    private var now: Date { Date(timeIntervalSince1970: TimeInterval(ts(28, 14, 35))) }

    private func session(_ start: Int, _ end: Int) -> CachedSleepSession {
        CachedSleepSession(startTs: start, endTs: end, efficiency: 0.9, restingHr: 50, avgHrv: 60, stagesJSON: nil)
    }

    private func wakeDayKey(_ endTs: Int) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(endTs)))
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// The card's summary for sessions `sessions` and a figures row on `figuresDay`, through the same two steps the card takes.
    private func summary(_ sessions: [CachedSleepSession], figuresDay: String? = "2026-11-28", total: Double? = 513) -> NightSummary {
        let span = SleepView.mainNightSpan(NightSummary.newestWakeDaySessions(sessions, now: now, wakeDay: wakeDayKey), habitualMidsleepSec: nil)
        let wakeDay = span.map { Repository.dayString(Date(timeIntervalSince1970: Double($0.end))) }
        var inputs = NightSummary.Inputs(totalSleepMin: total, efficiency: 0.96, deepMin: 90, remMin: 110, lightMin: 313,
                                         bedTs: span?.start, wakeTs: span?.end, earlyWakeAt: nil, smartWake: nil, strapAlarm: nil,
                                         sleepNeedMinutes: 480, now: now)
        inputs.sleepIsToday = NightSummary.sleepCountsToday(wakeTs: span?.end, wakeDay: wakeDay, figuresDay: figuresDay,
                                                            now: now, calendar: calendar)
        return NightSummary.make(inputs)
    }

    func testEndedTodayIsFromLocalMidnightUpToNow() {
        XCTAssertTrue(NightSummary.endedToday(wakeTs: ts(28, 0, 0), now: now, calendar: calendar))
        XCTAssertFalse(NightSummary.endedToday(wakeTs: ts(27, 23, 59), now: now, calendar: calendar))
        XCTAssertTrue(NightSummary.endedToday(wakeTs: ts(28, 14, 35), now: now, calendar: calendar))
        XCTAssertFalse(NightSummary.endedToday(wakeTs: ts(28, 14, 36), now: now, calendar: calendar), "not in the future")
    }

    func testAWakeUpAt0630Shows() {
        XCTAssertEqual(summary([session(ts(27, 22, 40), ts(28, 6, 30))]).sleepMinutes, 513)
    }

    func testAWakeUpAt1152Shows() {
        // The night that went missing: asleep 02:58, awake 11:52.
        XCTAssertEqual(summary([session(ts(28, 2, 58), ts(28, 11, 52))]).sleepMinutes, 513)
    }

    func testAWakeUpAt1400Shows() {
        XCTAssertEqual(summary([session(ts(28, 5, 30), ts(28, 14, 0))]).sleepMinutes, 513)
    }

    func testASleepAcrossMidnightShows() {
        let s = summary([session(ts(27, 23, 10), ts(28, 7, 5))])
        XCTAssertEqual(s.sleepMinutes, 513)
        XCTAssertEqual(s.wakeTs, ts(28, 7, 5))
    }

    func testASleepThatEndedBeforeMidnightHasNoBlock() {
        let s = summary([session(ts(27, 16), ts(27, 23, 50))], figuresDay: "2026-11-27")
        XCTAssertNil(s.sleepMinutes)
        XCTAssertNil(s.bedTs)
    }

    func testNoSleepHasNoBlock() {
        XCTAssertNil(summary([], total: nil).sleepMinutes)
        XCTAssertNil(summary([], figuresDay: nil, total: nil).sleepMinutes)
    }

    func testOnlyANapIsTheMainSleepTheSleepScreenPicks() {
        // One block, so Sleep calls it the main one, and so does the card.
        let nap = [session(ts(28, 13), ts(28, 14))]
        XCTAssertNotNil(SleepView.mainNightSpan(nap, habitualMidsleepSec: nil))
        XCTAssertEqual(summary(nap, total: 60).sleepMinutes, 60)
    }

    func testANightAndANapKeepTheNight() {
        let s = summary([session(ts(28, 2, 58), ts(28, 11, 52)), session(ts(28, 13), ts(28, 13, 40))])
        XCTAssertEqual(s.wakeTs, ts(28, 11, 52))
        XCTAssertEqual(s.sleepMinutes, 513)
    }

    func testFiguresOfAnotherDayAreNotShownAsTonight() {
        // The row `repo.today` holds is still yesterday's (the new night has not been scored): no block until it is.
        XCTAssertNil(summary([session(ts(28, 2, 58), ts(28, 11, 52))], figuresDay: "2026-11-27").sleepMinutes)
    }

    func testWithoutAKnownSpanTheFiguresStand() {
        XCTAssertTrue(NightSummary.sleepCountsToday(wakeTs: nil, wakeDay: nil, figuresDay: "2026-11-28", now: now, calendar: calendar))
    }

    func testTheNextAlarmAndBedtimeSurviveAMissingNight() {
        var inputs = NightSummary.Inputs(totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                                         bedTs: nil, wakeTs: nil, earlyWakeAt: nil,
                                         smartWake: nil, strapAlarm: now.addingTimeInterval(17 * 3600),
                                         sleepNeedMinutes: 480, now: now)
        inputs.sleepIsToday = false
        let s = NightSummary.make(inputs)
        XCTAssertNil(s.sleepMinutes)
        XCTAssertNotNil(s.nextAlarm)
        XCTAssertNotNil(s.bedtime)
    }

    func testALongerNightOfAnEarlierDayDoesNotOutscoreTheLatestOne() {
        // The older night (10 h, woke on the 27th) is longer than the latest (6 h, woke on the 28th): the latest wins.
        let older = session(ts(26, 22, 0), ts(27, 8, 0))
        let newer = session(ts(28, 0, 30), ts(28, 6, 30))
        let s = summary([older, newer], total: 360)
        XCTAssertEqual(s.wakeTs, ts(28, 6, 30))
        XCTAssertEqual(s.sleepMinutes, 360)
    }

    func testOnlyANapTodayKeepsTheNapAsTheMainSleep() {
        let older = session(ts(27, 0, 0), ts(27, 8, 0))
        let nap = session(ts(28, 13, 0), ts(28, 13, 40))
        let kept = NightSummary.newestWakeDaySessions([older, nap], now: now, wakeDay: wakeDayKey)
        XCTAssertEqual(kept, [nap])
    }

    func testNoSessionTodayKeepsTheNewestEarlierDayAndNothingAfterNow() {
        let a = session(ts(26, 0, 0), ts(26, 8, 0))
        let b = session(ts(27, 0, 0), ts(27, 8, 0))
        let future = session(ts(28, 20, 0), ts(29, 4, 0))
        XCTAssertEqual(NightSummary.newestWakeDaySessions([a, b, future], now: now, wakeDay: wakeDayKey), [b])
        XCTAssertTrue(NightSummary.newestWakeDaySessions([future], now: now, wakeDay: wakeDayKey).isEmpty)
        XCTAssertTrue(NightSummary.newestWakeDaySessions([], now: now, wakeDay: wakeDayKey).isEmpty)
    }
}
