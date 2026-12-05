import XCTest
@testable import Strand

final class DexcomCardStateTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func reading(minutesAgo: Double, mgdl: Int = 120) -> GlucoseReading {
        GlucoseReading(date: now.addingTimeInterval(-minutesAgo * 60), mgdl: mgdl, trend: .flat)
    }

    // MARK: Status

    func testNotLinkedWins() {
        XCTAssertEqual(DexcomCardState.status(now: now, readings: [reading(minutesAgo: 1)], lastError: nil, linked: false),
                       .notLinked)
    }

    func testFreshUpToTenMinutesThenDelayed() {
        XCTAssertEqual(DexcomCardState.status(now: now, readings: [reading(minutesAgo: 10)], lastError: nil, linked: true),
                       .fresh)
        XCTAssertEqual(DexcomCardState.status(now: now, readings: [reading(minutesAgo: 10.1)], lastError: nil, linked: true),
                       .delayed)
    }

    func testNoReadingsWithoutErrorIsNoRecentData() {
        XCTAssertEqual(DexcomCardState.status(now: now, readings: [], lastError: nil, linked: true),
                       .unavailable(.noRecentData))
    }

    func testErrorsMapToReasons() {
        let cases: [(DexcomShareError, DexcomUnavailableReason)] = [
            (.invalidCredentials, .invalidCredentials), (.accountLocked, .accountLocked),
            (.offline, .offline), (.timeout, .offline), (.noReadings, .noRecentData),
            (.sessionExpired, .serviceError), (.server(code: "X"), .serviceError), (.malformed, .serviceError),
        ]
        for (error, reason) in cases {
            XCTAssertEqual(DexcomCardState.status(now: now, readings: [reading(minutesAgo: 1)], lastError: error, linked: true),
                           .unavailable(reason), "\(error)")
        }
    }

    func testPersistedBlockWithoutAKnownErrorIsSignInRefused() {
        XCTAssertEqual(DexcomCardState.status(now: now, readings: [], lastError: nil, linked: true, authBlocked: true),
                       .unavailable(.signInRefused))
        XCTAssertEqual(DexcomCardState.status(now: now, readings: [], lastError: .accountLocked, linked: true, authBlocked: true),
                       .unavailable(.accountLocked))
    }

    // MARK: Next fetch

    func testAfterSuccessWaitsForTheNextReadingPlusMargin() {
        let next = DexcomCardState.nextFetch(now: now, lastReading: now.addingTimeInterval(-120), failures: 0, lastError: nil)
        XCTAssertEqual(next, now.addingTimeInterval(-120 + 300 + 20))
    }

    func testNeverSoonerThanSixtySeconds() {
        let next = DexcomCardState.nextFetch(now: now, lastReading: now.addingTimeInterval(-310), failures: 0, lastError: nil)
        XCTAssertEqual(next, now.addingTimeInterval(60))
    }

    func testStaleOrMissingReadingPollsEveryFiveMinutes() {
        XCTAssertEqual(DexcomCardState.nextFetch(now: now, lastReading: now.addingTimeInterval(-601), failures: 0, lastError: nil),
                       now.addingTimeInterval(300))
        XCTAssertEqual(DexcomCardState.nextFetch(now: now, lastReading: nil, failures: 0, lastError: nil),
                       now.addingTimeInterval(300))
    }

    func testBackoffSteps() {
        let waits = (1...7).map {
            DexcomCardState.nextFetch(now: now, lastReading: now, failures: $0, lastError: .offline)!.timeIntervalSince(now)
        }
        XCTAssertEqual(waits, [60, 120, 300, 600, 1800, 1800, 1800])
        XCTAssertEqual(DexcomCardState.nextFetch(now: now, lastReading: nil, failures: 2, lastError: .server(code: "X"))?
                        .timeIntervalSince(now), 120)
    }

    func testAccountErrorsStop() {
        XCTAssertNil(DexcomCardState.nextFetch(now: now, lastReading: now, failures: 1, lastError: .invalidCredentials))
        XCTAssertNil(DexcomCardState.nextFetch(now: now, lastReading: now, failures: 1, lastError: .accountLocked))
    }

    // MARK: Login budget

    func testLoginBudgetAllowsThreeIn24Hours() {
        var budget = DexcomLoginBudget()
        for i in 0..<3 {
            XCTAssertTrue(budget.allows(now: now.addingTimeInterval(Double(i) * 60)))
            budget.record(now: now.addingTimeInterval(Double(i) * 60))
        }
        XCTAssertFalse(budget.allows(now: now.addingTimeInterval(3600)))
        XCTAssertFalse(budget.allows(now: now.addingTimeInterval(24 * 3600 - 1)))
        XCTAssertTrue(budget.allows(now: now.addingTimeInterval(24 * 3600)))
    }

    // MARK: Prefs

    func testShowsCardGate() {
        XCTAssertTrue(DexcomPrefs.showsCard(enabled: true, linked: true))
        XCTAssertFalse(DexcomPrefs.showsCard(enabled: true, linked: false))
        XCTAssertFalse(DexcomPrefs.showsCard(enabled: false, linked: true))
    }

    func testPrefsDefaultsAndClamping() {
        let d = UserDefaults(suiteName: "DexcomCardStateTests.\(UUID().uuidString)")!
        XCTAssertFalse(DexcomPrefs.enabled(d))
        XCTAssertFalse(DexcomPrefs.authBlocked(d))
        XCTAssertEqual(DexcomPrefs.unit(d), .mgdl)
        XCTAssertEqual(DexcomPrefs.chartHours(d), 6)
        XCTAssertEqual(DexcomPrefs.targets(d), 70...180)
        XCTAssertEqual(DexcomPrefs.region(d, locale: Locale(identifier: "it_IT")), .ous)
        d.set(7, forKey: DexcomPrefs.chartHoursKey)
        XCTAssertEqual(DexcomPrefs.chartHours(d), 6)
        d.set("jp", forKey: DexcomPrefs.regionKey)
        XCTAssertEqual(DexcomPrefs.region(d, locale: Locale(identifier: "it_IT")), .jp)
        XCTAssertEqual(DexcomPrefs.clampedTargets(low: 10, high: 900), 60...250)
    }

    func testUnitFormatting() {
        let it = Locale(identifier: "it_IT")
        XCTAssertEqual(GlucoseUnit.mgdl.format(142, locale: it), "142")
        XCTAssertEqual(GlucoseUnit.mmol.format(142, locale: it), "7,9")
        XCTAssertEqual(GlucoseUnit.mmol.format(90, locale: Locale(identifier: "en_US")), "5.0")
    }

    /// The `.noopbak` whitelist must never carry a Dexcom key: a backup restored elsewhere must not re-enable a link.
    func testNoDexcomKeyInBackupWhitelist() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Packages/WhoopStore/Sources/WhoopStore/BackupSettings.swift")
        guard let source = try? String(contentsOf: url) else { throw XCTSkip("BackupSettings.swift not found") }
        XCTAssertFalse(source.contains("dexcom."))
    }

    // MARK: Data Sources state

    func testSourceStateMapsEveryStatus() {
        XCTAssertEqual(DexcomCardState.sourceState(enabled: true, status: .notLinked), .notLinked)
        XCTAssertEqual(DexcomCardState.sourceState(enabled: true, status: .fresh), .linked)
        XCTAssertEqual(DexcomCardState.sourceState(enabled: true, status: .delayed), .delayed)
        XCTAssertEqual(DexcomCardState.sourceState(enabled: true, status: .unavailable(.offline)), .error(.offline))
        XCTAssertEqual(DexcomCardState.sourceState(enabled: true, status: .unavailable(.signInRefused)), .error(.signInRefused))
    }

    func testSourceStateIsNotLinkedWhenSwitchedOff() {
        let statuses: [DexcomCardStatus] = [.fresh, .delayed, .notLinked, .unavailable(.serviceError)]
        for status in statuses {
            XCTAssertEqual(DexcomCardState.sourceState(enabled: false, status: status), .notLinked)
        }
    }
}
