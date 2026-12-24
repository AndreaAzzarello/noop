import XCTest
@testable import Strand
import WhoopStore

@MainActor
final class ForkEnergyBankDayTests: XCTestCase {
    /// Local clock times on 2026-01-02, so the overnight band the selector uses reads the same on any machine.
    private func at(_ h: Int, _ m: Int = 0) -> Int {
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 2))!
        return Int(day.timeIntervalSince1970) + h * 3_600 + m * 60
    }
    private func session(_ start: Int, _ end: Int) -> CachedSleepSession {
        CachedSleepSession(startTs: start, endTs: end, efficiency: 0.9, restingHr: 50, avgHrv: 60, stagesJSON: nil)
    }

    /// A night broken by a short wake is ONE night: its wake is the end of the whole group, and neither
    /// fragment is a nap.
    func testSplitNightWakesAtTheEndOfTheGroupAndHasNoNaps() throws {
        let night = [session(at(-1), at(2, 10)), session(at(2, 40), at(7))]
        let r = try XCTUnwrap(ForkEnergyBankDay.nightAndNaps(night, habitualMidsleepSec: nil))
        XCTAssertEqual(r.wake, at(7))
        XCTAssertEqual(r.onset, at(-1))
        XCTAssertTrue(r.naps.isEmpty)
    }

    func testRealNapAfterTheNightIsTheOnlyNap() throws {
        let day = [session(at(-1), at(2, 10)), session(at(2, 40), at(7)), session(at(14), at(14, 30))]
        let r = try XCTUnwrap(ForkEnergyBankDay.nightAndNaps(day, habitualMidsleepSec: nil))
        XCTAssertEqual(r.wake, at(7))
        XCTAssertEqual(r.naps.count, 1)
        XCTAssertEqual(r.naps.first?.start, at(14))
        XCTAssertEqual(r.naps.first?.end, at(14, 30))
    }

    /// Editing a nap by hand must change the memo key, so the curve is recomputed.
    func testNapKeyChangesWhenANapIsEdited() {
        let before = ForkEnergyBankDay.napKey([(at(14), at(14, 30))])
        let after = ForkEnergyBankDay.napKey([(at(14), at(14, 45))])
        XCTAssertNotEqual(before, after)
    }

    /// Customize lists the card only while its Experimental switch is on.
    func testCustomizeListsTheCardOnlyWhileTheSwitchIsOn() {
        let key = ForkEnergyBankDay.enabledKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.set(false, forKey: key)
        XCTAssertFalse(HostedCard.canonicalOrder.contains(.energyBank))
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertTrue(HostedCard.canonicalOrder.contains(.energyBank))
    }

    func testNoSessionsGivesNoNight() {
        XCTAssertNil(ForkEnergyBankDay.nightAndNaps([], habitualMidsleepSec: nil))
    }
}
