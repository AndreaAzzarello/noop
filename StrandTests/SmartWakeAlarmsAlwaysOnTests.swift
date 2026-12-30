import XCTest
@testable import Strand

/// The alarm list stays with Smart Wake off; the switch only governs the early wake.
final class SmartWakeAlarmsAlwaysOnTests: XCTestCase {

    private var rome: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }

    private func makeDefaults() -> UserDefaults {
        let name = "SmartWakeAlarmsAlwaysOnTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    private func alarm(_ minutes: Int, days: Set<Int>, enabled: Bool = true, window: Int = 30) -> SmartWakeAlarm {
        SmartWakeAlarm(isEnabled: enabled, wakeMinutes: minutes, weekdays: days, windowMinutes: window)
    }

    private func schedule(_ book: SmartWakeAlarmBook, earlyWake: Bool) -> SmartWakeSchedule? {
        SmartWakeSchedule.compiled(days: book.effectiveDays().mapValues {
            SmartWakeDaySpec(minutes: $0.minutes, windowMinutes: $0.windowMinutes, label: $0.label, insistent: $0.insistent)
        }, earlyWake: earlyWake)
    }

    // MARK: The one-time import

    private func classic(_ minutes: Int = 420, days: Set<Int> = [2, 3], on: Bool) -> SmartWakeAlarmBookMigrator.Upstream {
        .init(minutes: minutes, weekdays: days, overrides: [:], windowMinutes: 30, insistent: false, isEnabled: on)
    }

    /// Stores `book`, runs the import and returns what is left.
    private func imported(_ book: SmartWakeAlarmBook?, smartWake: Bool = false,
                          classic source: SmartWakeAlarmBookMigrator.Upstream) -> [SmartWakeAlarm] {
        let defaults = makeDefaults()
        if let book { SmartWakeAlarmBookStorage.save(book, defaults: defaults) }
        SmartWakeAlarmBookMigrator.importClassic(smartWakeEnabled: smartWake, upstream: { source }, defaults: defaults)
        return SmartWakeAlarmBookMigrator.loadOrMigrate(upstream: { source }, defaults: defaults).book.alarms
    }

    func testWithNoListTheClassicAlarmKeepsItsOnOffState() {
        XCTAssertEqual(imported(nil, classic: classic(on: true)).map(\.isEnabled), [true])
        let off = imported(nil, classic: classic(on: false))
        XCTAssertEqual(off.map(\.isEnabled), [false], "a switched-off classic alarm must not switch itself on")
        XCTAssertEqual(off.first?.wakeMinutes, 420)
    }

    func testSmartWakeOnLeavesTheListAlone() {
        let book = SmartWakeAlarmBook(alarms: [alarm(500, days: [6])])
        XCTAssertEqual(imported(book, smartWake: true, classic: classic(on: false)), book.alarms)
    }

    func testAListThatMatchesTheClassicAlarmIsKeptAndFollowsTheStrapSwitch() {
        let book = SmartWakeAlarmBook(alarms: [alarm(420, days: [2, 3])])
        XCTAssertEqual(imported(book, classic: classic(on: true)), book.alarms)
        XCTAssertEqual(imported(book, classic: classic(on: false)).map(\.isEnabled), [false])
    }

    func testAStaleListIsSwitchedOffAndTheClassicTimeAppended() {
        let book = SmartWakeAlarmBook(alarms: (0..<SmartWakeAlarmBook.maxAlarms).map { alarm(300 + $0, days: [$0 + 1]) })
        let result = imported(book, classic: classic(480, on: true))
        XCTAssertEqual(result.count, SmartWakeAlarmBook.maxAlarms + 1, "no stored time is dropped")
        XCTAssertEqual(result.filter(\.isEnabled).map(\.wakeMinutes), [480])
    }

    func testAnIdenticalAlarmIsReusedNotDuplicated() {
        let book = SmartWakeAlarmBook(alarms: [alarm(420, days: [2, 3], enabled: false)])
        XCTAssertEqual(imported(book, classic: classic(on: true)).map(\.isEnabled), [true])
    }

    func testTheImportRunsOnce() {
        let defaults = makeDefaults()
        SmartWakeAlarmBookStorage.save(SmartWakeAlarmBook(alarms: [alarm(300, days: [2])]), defaults: defaults)
        SmartWakeAlarmBookMigrator.importClassic(smartWakeEnabled: false, upstream: { self.classic(on: true) }, defaults: defaults)
        let first = defaults.data(forKey: SmartWakeAlarmBookStorage.key)
        SmartWakeAlarmBookMigrator.importClassic(smartWakeEnabled: false, upstream: { self.classic(600, on: true) }, defaults: defaults)
        XCTAssertEqual(defaults.data(forKey: SmartWakeAlarmBookStorage.key), first)
    }

    // MARK: Smart Wake off

    func testWithSmartWakeOffNoDayHasAnEarlyWindow() throws {
        let book = SmartWakeAlarmBook(alarms: [alarm(420, days: [2, 3], window: 45), alarm(540, days: [1, 7], window: 15)])
        let off = try XCTUnwrap(schedule(book, earlyWake: false))
        for day in 1...7 { XCTAssertEqual(off.windowDuration(onWeekday: day), 0) }
        XCTAssertEqual(off.alarmProjection, try XCTUnwrap(schedule(book, earlyWake: true)).alarmProjection)
    }

    func testTogglingSmartWakeNeverTouchesTheSystemAlarms() throws {
        let book = SmartWakeAlarmBook(alarms: [alarm(420, days: [2, 3]), alarm(540, days: [7])])
        let on = try XCTUnwrap(schedule(book, earlyWake: true))
        let off = try XCTUnwrap(schedule(book, earlyWake: false))
        XCTAssertEqual(SmartWakeSyncPlan.make(previous: on, next: off, osChanged: false), .metadataOnly)
        XCTAssertEqual(SmartWakeSyncPlan.make(previous: off, next: on, osChanged: false), .metadataOnly)
    }

    func testAZeroWindowNeverWakesEarlyAndStillReachesTheMaximumTime() throws {
        let off = try XCTUnwrap(schedule(SmartWakeAlarmBook(alarms: [alarm(420, days: Set(1...7))]), earlyWake: false))
        let controller = SmartWakeLiveController(schedule: off, calendar: rome, defaults: makeDefaults())
        let maximum = rome.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 7))!
        // A calm baseline, then a sharp sustained rise right up to the alarm time.
        for offset in stride(from: -3600.0, to: 0, by: 1) {
            let bpm = offset < -600 ? 50 : 90
            XCTAssertEqual(controller.ingest(bpm: bpm, at: maximum.addingTimeInterval(offset)), .waiting)
        }
        XCTAssertEqual(controller.ingest(bpm: 90, at: maximum), .wake(.maximumWakeTime))
    }

    func testAnEmptyOrSwitchedOffListArmsNothing() {
        for book in [SmartWakeAlarmBook(), SmartWakeAlarmBook(alarms: [alarm(420, days: [2], enabled: false)])] {
            XCTAssertNil(schedule(book, earlyWake: false))
            XCTAssertFalse(SmartWakeScheduleOwner.allowsStrapAlarm(smartWakeEnabled: true, book: book))
        }
    }
}
