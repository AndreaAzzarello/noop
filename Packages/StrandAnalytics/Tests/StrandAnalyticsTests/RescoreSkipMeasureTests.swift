import XCTest
import WhoopProtocol
import WhoopStore
@testable import StrandAnalytics

final class RescoreSkipMeasureTests: XCTestCase {
    private func session(_ start: Int = 1_700_000_000, end: Int = 1_700_028_800, json: String? = "[{\"stage\":\"deep\"}]",
                         eff: Double? = 0.94, edited: Bool = false) -> CachedSleepSession {
        CachedSleepSession(startTs: start, endTs: end, efficiency: eff, restingHr: 48, avgHrv: 61.2, stagesJSON: json,
                           userEdited: edited)
    }
    private func sig(_ rows: [CachedSleepSession], kept: Set<Int> = [1_700_000_000], ids: [String] = ["a", "a-noop"],
                     open: Set<Int> = [], newest: String = "2026-12-06") -> HealInputsSignature {
        HealInputsSignature.make(deviceIds: ids, sessionsByDevice: ["a-noop": rows], keptStarts: kept, openStarts: open,
                                 oldestDay: "2026-11-16", newestDay: newest)
    }

    /// Characterisation (passes before the openStarts change too): the dedup sweep is idempotent. The same rows swept
    /// twice give the same result, and a sweep over the already cleaned rows (what the next pass reads) removes
    /// nothing and keeps the same set, so the signature repeats and the verdict is `.skippable`. This is why the hourly
    /// `.sessionsChanged` was never a sweep that re-removes rows: only the stored rows differ.
    func testSweepOnTheSameInputsTwiceRemovesNothingAndIsSkippable() {
        // The first two rows overlap by 18 800 s, so the first sweep does drop one of them.
        let rows = [session(), session(1_700_010_000, end: 1_700_030_000), session(1_700_100_000, end: 1_700_128_800)]
        let first = SleepSessionDedup.dedupe(rows, freshStarts: [1_700_000_000])
        let again = SleepSessionDedup.dedupe(rows, freshStarts: [1_700_000_000])
        XCTAssertEqual(first.dropped.count, 1)
        XCTAssertEqual(first.kept.map(\.startTs), again.kept.map(\.startTs))
        XCTAssertEqual(first.dropped.map(\.startTs), again.dropped.map(\.startTs))
        let second = SleepSessionDedup.dedupe(first.kept, freshStarts: [1_700_000_000])
        XCTAssertTrue(second.dropped.isEmpty)
        XCTAssertEqual(first.kept.map(\.startTs), second.kept.map(\.startTs))
        let s = sig(first.kept)
        XCTAssertEqual(HealSkipMeasure.verdict(previous: s, previousDroppedNothing: second.dropped.isEmpty,
                                               current: sig(second.kept), backfilledIsEmpty: true), .skippable)
    }

    /// A night still being written grows in place (same startTs, later end, more stages). Declared open, it must not
    /// read as `.sessionsChanged`; a closed row that changes still must.
    func testOnlyAClosedRowChangingCountsAsSessionsChanged() {
        let closed = session(1_700_100_000, end: 1_700_128_800)
        let open = 1_700_000_000
        let before = sig([session(open), closed], open: [open])
        let grown = session(open, end: 1_700_030_000, json: "[{\"stage\":\"deep\"},{\"stage\":\"rem\"}]")
        let after = sig([grown, closed], open: [open])
        XCTAssertEqual(before.sessions, after.sessions)
        XCTAssertEqual(HealSkipMeasure.verdict(previous: before, previousDroppedNothing: true, current: after,
                                               backfilledIsEmpty: true), .skippable)
        let closedChanged = sig([session(open), session(1_700_100_000, end: 1_700_129_000)], open: [open])
        XCTAssertEqual(HealSkipMeasure.verdict(previous: before, previousDroppedNothing: true, current: closedChanged,
                                               backfilledIsEmpty: true), .sessionsChanged)
        // The same grown row, NOT declared open, is still a sessions change.
        XCTAssertNotEqual(sig([session(open), closed]).sessions, sig([grown, closed]).sessions)
        // An open row appearing or closing stays visible through the witness.
        XCTAssertNotEqual(sig([session(open), closed], open: [open]).witness, sig([session(open), closed]).witness)
    }

    func testSessionSignatureIgnoresRowOrderButSeesEveryField() {
        let a = session(), b = session(1_700_100_000, end: 1_700_128_800)
        XCTAssertEqual(sig([a, b]), sig([b, a]))
        let base = sig([a, b])
        XCTAssertNotEqual(base.sessions, sig([session(json: "[{\"stage\":\"rem\"}]"), b]).sessions)
        XCTAssertNotEqual(base.sessions, sig([session(end: 1_700_028_801), b]).sessions)
        XCTAssertNotEqual(base.sessions, sig([session(eff: 0.95), b]).sessions)
        XCTAssertNotEqual(base.sessions, sig([session(edited: true), b]).sessions)
        XCTAssertNotEqual(base.sessions, sig([session(json: nil), b]).sessions)
        XCTAssertNotEqual(base.sessions, sig([a]).sessions)
    }

    func testWitnessSignatureSeesKeptStartsWindowAndDevices() {
        let rows = [session()]
        let base = sig(rows)
        XCTAssertEqual(base.sessions, sig(rows, kept: [1]).sessions)
        XCTAssertNotEqual(base.witness, sig(rows, kept: [1_700_000_001]).witness)
        XCTAssertNotEqual(base.witness, sig(rows, newest: "2026-12-07").witness)
        XCTAssertNotEqual(base.witness, sig(rows, ids: ["a-noop"]).witness)
    }

    func testHealVerdictOrder() {
        let rows = [session()]
        let s = sig(rows)
        func v(_ prev: HealInputsSignature?, dropped: Bool = true, _ cur: HealInputsSignature, bf: Bool = true)
            -> HealSkipMeasure.Verdict {
            HealSkipMeasure.verdict(previous: prev, previousDroppedNothing: dropped, current: cur, backfilledIsEmpty: bf)
        }
        XCTAssertEqual(v(nil, s), .first)
        XCTAssertEqual(v(s, dropped: false, s), .priorDropped)
        XCTAssertEqual(v(s, sig([session(end: 5)])), .sessionsChanged)
        XCTAssertEqual(v(s, sig(rows, kept: [9])), .witnessChanged)
        XCTAssertEqual(v(s, s, bf: false), .backfilled)
        XCTAssertEqual(v(s, s), .skippable)
        // A changed session set outranks a changed witness.
        XCTAssertEqual(v(s, sig([session(end: 5)], kept: [9])), .sessionsChanged)
    }

    private func samples(_ n: Int, bpm: Int = 120) -> [HRSample] { (0..<n).map { HRSample(ts: 1_700_000_000 + $0, bpm: bpm) } }
    private func wsig(_ s: [HRSample], kcal: Double? = 2, strain: Double? = nil, rhr: Double? = 48,
                      method: String = "edwards", profile: String = "p1") -> UInt64 {
        ManualRescoreRepeatTracker.signature(samples: s, startTs: 1_700_000_000, endTs: 1_700_003_600, energyKcal: kcal,
                                             strain: strain, restingHR: rhr, hrMax: 190, effortMethod: method,
                                             profileKey: profile)
    }

    func testManualSignatureSeesEveryInput() {
        let base = wsig(samples(100))
        XCTAssertEqual(base, wsig(samples(100)))
        XCTAssertNotEqual(base, wsig(samples(101)))
        XCTAssertNotEqual(base, wsig(samples(100, bpm: 121)))
        XCTAssertNotEqual(base, wsig(samples(100), kcal: 3))
        XCTAssertNotEqual(base, wsig(samples(100), strain: 5))
        XCTAssertNotEqual(base, wsig(samples(100), rhr: nil))
        XCTAssertNotEqual(base, wsig(samples(100), method: "banister"))
        XCTAssertNotEqual(base, wsig(samples(100), profile: "p2"))
    }

    func testTrackerFlagsOnlyAnIdenticalNonImprovingRepeat() {
        var t = ManualRescoreRepeatTracker()
        let key = ManualRescoreRepeatTracker.rowKey(owner: "a", startTs: 1, sport: "run")
        let s1 = wsig(samples(100)), s2 = wsig(samples(150))
        XCTAssertEqual(t.attempt(rowKey: key, signature: s1, improved: false), .freshAttempt)
        XCTAssertEqual(t.attempt(rowKey: key, signature: s1, improved: false), .repeatAttempt)
        // New heart rate: fresh again, then a repeat of the new one.
        XCTAssertEqual(t.attempt(rowKey: key, signature: s2, improved: false), .freshAttempt)
        XCTAssertEqual(t.attempt(rowKey: key, signature: s2, improved: false), .repeatAttempt)
        // An improving attempt is never a repeat and clears the memory.
        XCTAssertEqual(t.attempt(rowKey: key, signature: s2, improved: true), .freshAttempt)
        XCTAssertEqual(t.trackedCount, 0)
        XCTAssertEqual(t.attempt(rowKey: key, signature: s2, improved: false), .freshAttempt)
    }

    func testTrackerKeepsRowsApartAndPrunes() {
        var t = ManualRescoreRepeatTracker()
        let k1 = ManualRescoreRepeatTracker.rowKey(owner: "a", startTs: 1, sport: "run")
        let k2 = ManualRescoreRepeatTracker.rowKey(owner: "b", startTs: 1, sport: "run")
        let s = wsig(samples(10))
        _ = t.attempt(rowKey: k1, signature: s, improved: false)
        XCTAssertEqual(t.attempt(rowKey: k2, signature: s, improved: false), .freshAttempt)
        t.prune(keeping: [k1])
        XCTAssertEqual(t.trackedCount, 1)
        XCTAssertEqual(t.attempt(rowKey: k2, signature: s, improved: false), .freshAttempt)
        XCTAssertEqual(t.attempt(rowKey: k1, signature: s, improved: false), .repeatAttempt)
    }
}
