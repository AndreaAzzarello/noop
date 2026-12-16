import XCTest
@testable import Strand

/// fork: G02b. The evening reminder's wake base follows the Smart Wake maximum while the gate (adaptive on + Smart Wake
/// maxima present) is on, and is exactly today's with it off.
@MainActor
final class WindDownNudgeG02bTests: XCTestCase {

    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// Friday 2027-01-15 (weekday 6) and Saturday 2027-01-16 (weekday 7), UTC.
    private func at(day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
    }

    override func tearDown() {
        WindDownNudge.setSmartWakeMaxima(nil, adaptive: false) {}
        super.tearDown()
    }

    // MARK: Resolver

    func testGateOffReturnsTheFallbackForEveryDay() {
        for weekday in 1...7 {
            XCTAssertEqual(WindDownNudge.nudgeWakeMinutes(weekday: weekday, adaptive: false, maxima: [weekday: 600], fallback: 440), 440)
            XCTAssertEqual(WindDownNudge.nudgeWakeMinutes(weekday: weekday, adaptive: true, maxima: nil, fallback: 440), 440)
        }
    }

    func testGateOnUsesTheDaysMaximumAndTheFallbackForADayWithoutAlarm() {
        XCTAssertEqual(WindDownNudge.nudgeWakeMinutes(weekday: 6, adaptive: true, maxima: [6: 600], fallback: 440), 600)
        XCTAssertEqual(WindDownNudge.nudgeWakeMinutes(weekday: 5, adaptive: true, maxima: [6: 600], fallback: 440), 440)
    }

    // MARK: Next reminder

    func testNextNudgeCountsBackFromTheMaximum() {
        // 10:00 − 500 − 30 = 01:10 on the wake's own day.
        let next = WindDownNudge.nextNudge(after: at(day: 15, 8), calendar: cal, need: 500, lead: 30) { _ in 600 }
        XCTAssertEqual(next, WindDownNudge.NextNudge(fire: at(day: 16, 1, 10), wakeWeekday: 7, wakeMinute: 600))
    }

    func testAnEarlyMaximumPutsTheReminderOnTheEveningBefore() {
        // 03:30 − 530 = −320 → 18:40 the previous day (#1863 shift −1).
        let next = WindDownNudge.nextNudge(after: at(day: 15, 8), calendar: cal, need: 500, lead: 30) { _ in 210 }
        XCTAssertEqual(next, WindDownNudge.NextNudge(fire: at(day: 15, 18, 40), wakeWeekday: 7, wakeMinute: 210))
    }

    func testNextNudgeCrossesTheEndOfTheWeek() {
        // Saturday 20:00: every Saturday-evening slot has passed, so the next one is Sunday evening for Monday's wake.
        let next = WindDownNudge.nextNudge(after: at(day: 16, 20), calendar: cal, need: 500, lead: 30) { _ in 210 }
        XCTAssertEqual(next, WindDownNudge.NextNudge(fire: at(day: 17, 18, 40), wakeWeekday: 2, wakeMinute: 210))
    }

    // MARK: Readout

    func testReadoutWithTheGateOffIsToday() {
        // Sentinels no computed path can produce (440 − 530 wraps to 1350, never 1111): proves the off branch ran.
        let today = WindDownNudge.Readout(nudgeMinute: 1111, wakeMinute: 777, smartWake: false)
        for (adaptive, maxima) in [(false, [7: 600] as [Int: Int]?), (true, nil), (false, nil)] {
            XCTAssertEqual(WindDownNudge.nudgeReadout(now: at(day: 15, 8), calendar: cal, adaptive: adaptive, maxima: maxima,
                                                      need: 500, lead: 30, todayNudgeMinute: 1111, todayWake: 777,
                                                      wakeFor: { _ in 440 }), today)
        }
    }

    func testReadoutWithTheGateOnNamesTheSmartWakeMaximum() {
        let r = WindDownNudge.nudgeReadout(now: at(day: 15, 8), calendar: cal, adaptive: true, maxima: [7: 600],
                                           need: 500, lead: 30, todayNudgeMinute: 1111, todayWake: 777, wakeFor: { _ in 440 })
        XCTAssertEqual(r, WindDownNudge.Readout(nudgeMinute: 70, wakeMinute: 600, smartWake: true))
    }

    func testReadoutForADayWithoutAnAlarmKeepsTodaysBaseAndSaysSo() {
        // Only Tuesday has an alarm; Saturday's wake (440) puts the next reminder on Friday evening at 22:30.
        let r = WindDownNudge.nudgeReadout(now: at(day: 15, 8), calendar: cal, adaptive: true, maxima: [3: 600],
                                           need: 500, lead: 30, todayNudgeMinute: 1111, todayWake: 777, wakeFor: { _ in 440 })
        XCTAssertEqual(r, WindDownNudge.Readout(nudgeMinute: 1350, wakeMinute: 440, smartWake: false),
                       "computed from the day's own base (not the 1111/777 off values), and not marked Smart Wake")
    }

    func testChangingTheMaximaPostsAndTheSameMaximaDoNot() {
        var posts = 0
        let token = NotificationCenter.default.addObserver(forName: WindDownNudge.smartWakeMaximaChanged, object: nil, queue: nil) { _ in posts += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        WindDownNudge.setSmartWakeMaxima([2: 600], adaptive: false) {}
        WindDownNudge.setSmartWakeMaxima([2: 600], adaptive: false) {}
        XCTAssertEqual(posts, 1, "a screen re-reads only when something changed, even with the reminder logic off")
    }

    // MARK: Alarms screen (Smart Wake on)

    func testChangingTheDaysAlarmMovesTheStoredReadout() {
        // Saturday's alarm 07:20 → 07:40 through the stored maxima (what the list's debounced commit sets); the other days
        // fall back to 1000, so Friday evening is the first reminder. 440 − 530 wraps to 22:30, 460 − 530 to 22:50.
        func read() -> WindDownNudge.Readout {
            WindDownNudge.nudgeReadout(now: at(day: 15, 8), calendar: cal, adaptive: true,
                                       need: 500, lead: 30, wakeFor: { _ in 1000 })
        }
        WindDownNudge.setSmartWakeMaxima([7: 440], adaptive: true) {}
        XCTAssertEqual(read(), WindDownNudge.Readout(nudgeMinute: 1350, wakeMinute: 440, smartWake: true))
        var posts = 0
        let token = NotificationCenter.default.addObserver(forName: WindDownNudge.smartWakeMaximaChanged, object: nil, queue: nil) { _ in posts += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        WindDownNudge.setSmartWakeMaxima([7: 460], adaptive: true) {}
        XCTAssertEqual(posts, 1, "the open screen is told to read again")
        XCTAssertEqual(read(), WindDownNudge.Readout(nudgeMinute: 1370, wakeMinute: 460, smartWake: true),
                       "reminder moved by the same 20 minutes, label still the Smart Wake maximum")
    }

    /// The Alarms screen shown with Smart Wake on reads the same resolver and refreshes on the same notification.
    func testAlarmsScreenReadsTheSharedReadout() throws {
        var dir = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent()
        var source: String?
        for _ in 0..<4 where source == nil {
            let candidate = dir.appendingPathComponent("Strand/Screens/SmartWakeAlarmsScreen.swift")
            source = try? String(contentsOf: candidate, encoding: .utf8)
            dir = dir.deletingLastPathComponent()
        }
        let src = try XCTUnwrap(source, "SmartWakeAlarmsScreen.swift not reachable")   // not a skip: a skip would be green
        XCTAssertTrue(src.contains("WindDownNudge.nudgeReadout()"))
        XCTAssertTrue(src.contains("WindDownNudge.smartWakeMaximaChanged"))
        XCTAssertFalse(src.contains("WindDownNudge.nudgeMinuteOfDay()"), "the card must not state a second, Smart-Wake-blind time")
    }

    // MARK: Card and reminder agree

    func testReminderIsTheCardsBedtimeMinusTheLead() {
        let wake = at(day: 16, 10)
        let plan = SleepNeedPlan.make(adaptive: true, storedNeedMin: 480, personalBaseMin: 485, effort: nil, debtMin: 0,
                                      latestWake: wake, now: at(day: 15, 8))
        let next = WindDownNudge.nextNudge(after: at(day: 15, 8), calendar: cal,
                                           need: TonightSleepNeed.steppedMinutes(plan.inBedMin), lead: 30) { _ in 600 }
        XCTAssertEqual(next?.fire, plan.bedtime?.addingTimeInterval(-30 * 60))
    }

    // MARK: Rescheduling

    func testRescheduleOnlyWhenTheResolvedMaximaChange() {
        var count = 0
        let tick = { count += 1 }
        WindDownNudge.setSmartWakeMaxima([1: 600], adaptive: true, reschedule: tick)
        XCTAssertEqual(count, 1)
        WindDownNudge.setSmartWakeMaxima([1: 600], adaptive: true, reschedule: tick)
        XCTAssertEqual(count, 1, "the same schedule committed again re-arms nothing")
        WindDownNudge.setSmartWakeMaxima([1: 660], adaptive: false, reschedule: tick)
        XCTAssertEqual(count, 1, "adaptive off: the maxima do not matter")
        WindDownNudge.setSmartWakeMaxima(nil, adaptive: true, reschedule: tick)
        XCTAssertEqual(count, 2, "Smart Wake off returns the reminder to today's set")
    }
}
