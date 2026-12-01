import XCTest
import StrandImport
@testable import Strand

/// The write-back ledger: unchanged keys are skipped, changed or new ones are rewritten, and every failure or
/// expiry falls back to rewriting the whole section.
final class HealthWriteBackLedgerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let build = "2.0.9+1"
    private let scope = "strap-A"

    private func desired(_ pairs: [(String, UInt64)]) -> [String: UInt64] {
        Dictionary(uniqueKeysWithValues: pairs)
    }

    private func store(_ url: URL? = nil, build: String? = nil) -> HealthWriteBackLedgerStore {
        HealthWriteBackLedgerStore(fileURL: url, build: build ?? self.build)
    }

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString).json")
    }

    // MARK: plan

    func testEmptyLedgerRewritesEverything() {
        let s = store()
        let plan = s.plan(.vitals, desired: desired([("a", 1), ("b", 2)]), scope: scope, now: t0, enabled: true)
        XCTAssertTrue(plan.fullRewrite)
        XCTAssertEqual(plan.dirty, ["a", "b"])
    }

    func testUnchangedSkipsEverything() {
        let s = store()
        let d = desired([("a", 1), ("b", 2)])
        s.commit(s.plan(.vitals, desired: d, scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        let again = s.plan(.vitals, desired: d, scope: scope, now: t0.addingTimeInterval(900), enabled: true)
        XCTAssertFalse(again.fullRewrite)
        XCTAssertTrue(again.dirty.isEmpty)
        XCTAssertEqual(again.unchangedCount, 2)
    }

    func testChangedKeyOnlyIsRewritten() {
        let s = store()
        s.commit(s.plan(.vitals, desired: desired([("a", 1), ("b", 2)]), scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        let p = s.plan(.vitals, desired: desired([("a", 1), ("b", 99)]), scope: scope, now: t0.addingTimeInterval(60), enabled: true)
        XCTAssertEqual(p.dirty, ["b"])
        XCTAssertEqual(p.unchangedCount, 1)
    }

    func testNewKeyIsRewritten() {
        let s = store()
        s.commit(s.plan(.sleep, desired: desired([("a", 1)]), scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        let p = s.plan(.sleep, desired: desired([("a", 1), ("c", 3)]), scope: scope, now: t0.addingTimeInterval(60), enabled: true)
        XCTAssertEqual(p.dirty, ["c"])
    }

    func testRemovedKeyIsReportedAndDroppedOnCommit() {
        let s = store()
        s.commit(s.plan(.workouts, desired: desired([("a", 1), ("b", 2)]), scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        let p = s.plan(.workouts, desired: desired([("a", 1)]), scope: scope, now: t0.addingTimeInterval(60), enabled: true)
        XCTAssertEqual(p.removed, ["b"])
        XCTAssertTrue(p.dirty.isEmpty)
        s.commit(p, now: t0.addingTimeInterval(60), enabled: true)
        let after = s.plan(.workouts, desired: desired([("a", 1)]), scope: scope, now: t0.addingTimeInterval(120), enabled: true)
        XCTAssertTrue(after.removed.isEmpty, "committing drops the key the pass no longer produces")
    }

    func testTTLForcesFullRewrite() {
        let s = store()
        let d = desired([("a", 1)])
        s.commit(s.plan(.vitals, desired: d, scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        let justUnder = s.plan(.vitals, desired: d, scope: scope, now: t0.addingTimeInterval(24 * 3600 - 1), enabled: true)
        XCTAssertFalse(justUnder.fullRewrite)
        let atTTL = s.plan(.vitals, desired: d, scope: scope, now: t0.addingTimeInterval(24 * 3600), enabled: true)
        XCTAssertTrue(atTTL.fullRewrite)
        XCTAssertEqual(atTTL.dirty, ["a"])
    }

    func testIncrementalCommitDoesNotExtendTheTTL() {
        let s = store()
        s.commit(s.plan(.vitals, desired: desired([("a", 1)]), scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        let later = t0.addingTimeInterval(20 * 3600)
        let inc = s.plan(.vitals, desired: desired([("a", 2)]), scope: scope, now: later, enabled: true)
        XCTAssertFalse(inc.fullRewrite)
        s.commit(inc, now: later, enabled: true)
        let after = s.plan(.vitals, desired: desired([("a", 2)]), scope: scope, now: t0.addingTimeInterval(25 * 3600), enabled: true)
        XCTAssertTrue(after.fullRewrite, "the full-rewrite clock runs from the last FULL rewrite")
    }

    func testClockMovingBackwardsFallsBackToFullRewrite() {
        let s = store()
        let d = desired([("a", 1)])
        s.commit(s.plan(.vitals, desired: d, scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        XCTAssertTrue(s.plan(.vitals, desired: d, scope: scope, now: t0.addingTimeInterval(-60), enabled: true).fullRewrite)
    }

    func testBuildChangeForcesFullRewrite() throws {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let a = store(url, build: "2.0.9+1")
        let d = desired([("a", 1)])
        a.commit(a.plan(.heartRate, desired: d, scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        let b = store(url, build: "2.0.9+2")
        XCTAssertTrue(b.plan(.heartRate, desired: d, scope: scope, now: t0.addingTimeInterval(60), enabled: true).fullRewrite)
        let same = store(url, build: "2.0.9+1")
        XCTAssertFalse(same.plan(.heartRate, desired: d, scope: scope, now: t0.addingTimeInterval(60), enabled: true).fullRewrite)
    }

    func testScopeChangeForcesFullRewrite() {
        let s = store()
        let d = desired([("a", 1)])
        s.commit(s.plan(.heartRate, desired: d, scope: "strap-A", now: t0, enabled: true), now: t0, enabled: true)
        XCTAssertTrue(s.plan(.heartRate, desired: d, scope: "strap-B", now: t0.addingTimeInterval(60), enabled: true).fullRewrite)
    }

    // MARK: failure and switch

    func testPlanAloneNeverMovesTheLedger() {
        let s = store()
        _ = s.plan(.vitals, desired: desired([("a", 1)]), scope: scope, now: t0, enabled: true)
        XCTAssertTrue(s.plan(.vitals, desired: desired([("a", 1)]), scope: scope, now: t0, enabled: true).fullRewrite,
                      "only commit, after a successful save, may move it")
    }

    func testFailureInvalidatesTheSectionOnly() {
        let s = store()
        let d = desired([("a", 1)])
        for section in [HealthWriteBackLedger.Section.vitals, .sleep] {
            s.commit(s.plan(section, desired: d, scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        }
        s.recordFailure(.vitals)
        XCTAssertTrue(s.plan(.vitals, desired: d, scope: scope, now: t0.addingTimeInterval(60), enabled: true).fullRewrite)
        XCTAssertFalse(s.plan(.sleep, desired: d, scope: scope, now: t0.addingTimeInterval(60), enabled: true).fullRewrite)
    }

    func testFailureIsSurfacedOnlyFromTheThirdInARow() {
        let s = store()
        XCTAssertFalse(s.recordFailure(.heartRate))
        XCTAssertFalse(s.recordFailure(.heartRate))
        XCTAssertTrue(s.recordFailure(.heartRate))
        s.commit(s.plan(.heartRate, desired: desired([("a", 1)]), scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        XCTAssertFalse(s.recordFailure(.heartRate), "a success resets the run")
    }

    func testSettleOrFailThrowsOnTheThirdFailedDeleteInARow() throws {
        let s = store()
        let d = desired([("a", 1)])
        func attempt(_ at: Double) throws {
            let plan = s.plan(.heartRate, desired: d, scope: scope, now: t0.addingTimeInterval(at), enabled: true)
            try s.settleOrFail(plan, deleteFailed: true, now: t0, enabled: true)
        }
        try attempt(0)
        try attempt(60)
        XCTAssertThrowsError(try attempt(120)) { XCTAssertTrue($0 is HealthWriteBackDeleteError) }
        // Every failed pass invalidated the section, so the next one is a full rewrite.
        XCTAssertTrue(s.plan(.heartRate, desired: d, scope: scope, now: t0.addingTimeInterval(180), enabled: true).fullRewrite)
    }

    func testSettleOrFailCommitsOnSuccessAndResetsTheRun() throws {
        let s = store()
        let d = desired([("a", 1)])
        let first = s.plan(.sleep, desired: d, scope: scope, now: t0, enabled: true)
        try s.settleOrFail(first, deleteFailed: true, now: t0, enabled: true)
        try s.settleOrFail(first, deleteFailed: true, now: t0, enabled: true)
        try s.settleOrFail(first, deleteFailed: false, now: t0, enabled: true)
        XCTAssertFalse(s.plan(.sleep, desired: d, scope: scope, now: t0.addingTimeInterval(60), enabled: true).fullRewrite)
        try s.settleOrFail(first, deleteFailed: true, now: t0, enabled: true)   // run restarted: 1st failure is quiet
    }

    func testCommitResetsTheFailureRun() {
        let s = store()
        s.recordFailure(.sleep); s.recordFailure(.sleep)
        s.commit(s.plan(.sleep, desired: desired([("a", 1)]), scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        XCTAssertFalse(s.recordFailure(.sleep))
    }

    func testSwitchOffRewritesEverythingAndClearsTheLedger() {
        let s = store()
        let d = desired([("a", 1)])
        s.commit(s.plan(.vitals, desired: d, scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        let off = s.plan(.vitals, desired: d, scope: scope, now: t0.addingTimeInterval(60), enabled: false)
        XCTAssertTrue(off.fullRewrite)
        XCTAssertEqual(off.dirty, ["a"])
        s.commit(off, now: t0.addingTimeInterval(60), enabled: false)
        // Switching back on must not trust anything from before.
        XCTAssertTrue(s.plan(.vitals, desired: d, scope: scope, now: t0.addingTimeInterval(120), enabled: true).fullRewrite)
    }

    // MARK: persistence

    func testLedgerSurvivesARelaunch() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let big: UInt64 = 0xffff_ffff_ffff_fff1   // would not survive a JSON number
        let a = store(url)
        a.commit(a.plan(.vitals, desired: ["k": big], scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        let b = store(url)
        let p = b.plan(.vitals, desired: ["k": big], scope: scope, now: t0.addingTimeInterval(60), enabled: true)
        XCTAssertFalse(p.fullRewrite)
        XCTAssertTrue(p.dirty.isEmpty)
    }

    // MARK: no duplicates

    /// Replays passes the way the bridge does (delete the dirty keys, save them) against a model of Health, and
    /// checks that a key never holds more than one sample and that nothing but changed keys is touched.
    func testSimulatedHealthNeverHoldsADuplicate() {
        let s = store()
        var health: [String: [UInt64]] = [:]   // key → samples present
        var touched: [[String]] = []
        func pass(_ d: [String: UInt64], at now: Date, failDelete: Set<String> = []) {
            let plan = s.plan(.vitals, desired: d, scope: scope, now: now, enabled: true)
            var failed = false
            var touchedNow: [String] = []
            for key in plan.dirty.sorted() {
                if failDelete.contains(key) { failed = true; continue }   // delete threw: skip the save too
                health[key] = []                                            // delete
                health[key, default: []].append(d[key]!)                    // save
                touchedNow.append(key)
            }
            touched.append(touchedNow)
            if failed { s.recordFailure(.vitals) } else { s.commit(plan, now: now, enabled: true) }
        }
        pass(["a": 1, "b": 2], at: t0)
        pass(["a": 1, "b": 2], at: t0.addingTimeInterval(900))
        pass(["a": 1, "b": 3], at: t0.addingTimeInterval(1800))
        pass(["a": 5, "b": 3, "c": 7], at: t0.addingTimeInterval(2700), failDelete: ["a"])
        pass(["a": 5, "b": 3, "c": 7], at: t0.addingTimeInterval(3600))   // the failed section is rewritten whole
        pass(["a": 5, "b": 3, "c": 7], at: t0.addingTimeInterval(4500))
        XCTAssertEqual(touched[0], ["a", "b"])
        XCTAssertEqual(touched[1], [])
        XCTAssertEqual(touched[2], ["b"])
        XCTAssertEqual(touched[3], ["c"], "a's delete failed: no save for a, the others proceed")
        XCTAssertEqual(touched[4], ["a", "b", "c"], "after a failure the whole section is rewritten")
        XCTAssertEqual(touched[5], [])
        for (key, samples) in health { XCTAssertEqual(samples.count, 1, "\(key) holds exactly one sample") }
        XCTAssertEqual(health["a"], [5])
    }

    // MARK: heart rate: extend the open hour instead of rewriting it

    private let hour0 = 500   // an arbitrary hour index; minute m of hour h starts at h * 3600 + m * 60

    private func minutes(_ hour: Int, _ range: Range<Int>, bpm: (Int) -> Double = { 60 + Double($0 % 7) }) -> [(ts: Int, bpm: Double)] {
        range.map { (ts: hour * 3600 + $0 * 60, bpm: bpm($0)) }
    }

    func testDesiredCarriesAHourFingerprintAndALastMinuteKey() {
        let d = HealthWriteBackLedgerKeys.heartRateDesired(minutes(hour0, 0..<10) + minutes(hour0 + 1, 0..<3))
        XCTAssertEqual(Set(d.keys), ["500", "t500", "501", "t501"])
        XCTAssertEqual(d["t500"], UInt64(hour0 * 3600 + 9 * 60))
        XCTAssertEqual(d["t501"], UInt64((hour0 + 1) * 3600 + 2 * 60))
        // The companion keys do not parse as an hour index, so the delete-range code never reads them.
        XCTAssertEqual(Set(d.keys.compactMap(Int.init)), [500, 501])
    }

    /// Replays heart-rate passes the way the bridge does against a model of Health (a count per minute), and checks that
    /// a minute never exists twice, that Health ends up holding exactly the minutes it should, and how much is deleted.
    // MARK: settled frontier

    func testFrontierTrailsTheNewestRowByTenMinutes() {
        XCTAssertEqual(HealthWriteBackLedgerKeys.settleMargin, 600)
        XCTAssertEqual(HealthWriteBackLedgerKeys.settledFrontier(nowTs: 10_000, newestBankedTs: 9_990), 9_990 - 600)
        XCTAssertEqual(HealthWriteBackLedgerKeys.settledFrontier(nowTs: 10_000, newestBankedTs: 9_401), 9_401 - 600)
    }

    func testFrontierKeepsTheMarginOnceTheStreamHasStopped() {
        XCTAssertEqual(HealthWriteBackLedgerKeys.settledFrontier(nowTs: 10_000, newestBankedTs: 9_000), 9_000 - 600)
        XCTAssertEqual(HealthWriteBackLedgerKeys.settledFrontier(nowTs: 10_000, newestBankedTs: 1_000), 1_000 - 600)
    }

    func testFrontierWithoutDataOrWithAFutureRowNeverRunsAhead() {
        XCTAssertEqual(HealthWriteBackLedgerKeys.settledFrontier(nowTs: 10_000, newestBankedTs: nil), 10_000)
        XCTAssertEqual(HealthWriteBackLedgerKeys.settledFrontier(nowTs: 10_000, newestBankedTs: 0), 10_000)
        XCTAssertEqual(HealthWriteBackLedgerKeys.settledFrontier(nowTs: 10_000, newestBankedTs: 10_500), 10_000 - 600)
    }

    func testUnchangedLedgerIsNotWrittenAgain() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = HealthWriteBackLedgerStore(fileURL: url, build: "t")
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let first = store.plan(.heartRate, desired: ["1": 1], scope: "s", now: now, enabled: true)
        store.commit(first, now: now, enabled: true)
        let written = try Data(contentsOf: url)
        try FileManager.default.removeItem(at: url)   // a rewrite would bring the file back
        let second = store.plan(.heartRate, desired: ["1": 1], scope: "s", now: now, enabled: true)
        XCTAssertFalse(second.fullRewrite)
        store.commit(second, now: now, enabled: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "an unchanged ledger must not be written again")
        let third = store.plan(.heartRate, desired: ["1": 2], scope: "s", now: now, enabled: true)
        store.commit(third, now: now, enabled: true)
        XCTAssertNotEqual(try Data(contentsOf: url), written)
    }

    private final class HeartRateHealth {
        let ledger: HealthWriteBackLedgerStore
        let scope: String
        var health: [Int: Int] = [:]
        var deletedLast = 0, savedLast = 0
        init(_ ledger: HealthWriteBackLedgerStore, scope: String) { self.ledger = ledger; self.scope = scope }

        func pass(_ complete: [(ts: Int, bpm: Double)], at now: Date, windowStart: Int = 0, commit: Bool = true) {
            let plan = ledger.plan(.heartRate, desired: HealthWriteBackLedgerKeys.heartRateDesired(complete),
                                   scope: scope, now: now, enabled: true)
            let hp = HealthWriteBackLedgerKeys.heartRatePass(plan: plan, complete: complete,
                                                             stored: plan.fullRewrite ? [:] : ledger.storedFingerprints(.heartRate))
            var deleted = 0
            func drop(_ range: ClosedRange<Int>) { for ts in health.keys where range.contains(ts) { deleted += health[ts] ?? 0; health[ts] = nil } }
            if plan.fullRewrite {
                drop(Int.min...Int.max)
            } else {
                let removed = Set(plan.removed.compactMap(Int.init).filter { $0 >= windowStart / 3600 })
                for run in HealthWriteBackLedgerKeys.runs(of: Array(hp.rewrite.union(removed))) {
                    let r = HealthWriteBackLedgerKeys.deleteRange(for: run); drop(r.start...r.end)
                }
                for (hour, last) in hp.append { drop((last + 60)...HealthWriteBackLedgerKeys.deleteRange(for: hour...hour).end) }
            }
            var saved = 0
            for b in complete where plan.fullRewrite || hp.writes(b.ts) { health[b.ts, default: 0] += 1; saved += 1 }
            deletedLast = deleted; savedLast = saved
            if commit { ledger.commit(plan, now: now, enabled: true) }
        }
    }

    func testTheOpenHourIsExtendedNotRewritten() {
        let sim = HeartRateHealth(store(), scope: scope)
        sim.pass(minutes(hour0 - 1, 0..<60) + minutes(hour0, 0..<20), at: t0)
        XCTAssertEqual(sim.savedLast, 80, "the first pass writes everything")
        sim.pass(minutes(hour0 - 1, 0..<60) + minutes(hour0, 0..<35), at: t0.addingTimeInterval(900))
        XCTAssertEqual(sim.savedLast, 15, "only the new minutes")
        XCTAssertEqual(sim.deletedLast, 0, "nothing deleted: that was the churn")
        sim.pass(minutes(hour0 - 1, 0..<60) + minutes(hour0, 0..<35), at: t0.addingTimeInterval(1000))
        XCTAssertEqual(sim.savedLast, 0)
        XCTAssertEqual(sim.deletedLast, 0)
        sim.pass(minutes(hour0 - 1, 0..<60) + minutes(hour0, 0..<60) + minutes(hour0 + 1, 0..<4), at: t0.addingTimeInterval(1800))
        XCTAssertEqual(sim.savedLast, 25 + 4, "the hour that closes is extended, the new one starts")
        XCTAssertEqual(sim.deletedLast, 0)
        for (ts, n) in sim.health { XCTAssertEqual(n, 1, "minute \(ts) exists once") }
        XCTAssertEqual(sim.health.count, 60 + 60 + 4)
    }

    func testAnEarlierMinuteThatChangedRewritesTheWholeHour() {
        let sim = HeartRateHealth(store(), scope: scope)
        sim.pass(minutes(hour0, 0..<30), at: t0)
        // A late offload fills in the mean of minute 10.
        sim.pass(minutes(hour0, 0..<40) .map { $0.ts == hour0 * 3600 + 600 ? (ts: $0.ts, bpm: 99) : $0 }, at: t0.addingTimeInterval(900))
        XCTAssertEqual(sim.deletedLast, 30, "the hour is deleted whole")
        XCTAssertEqual(sim.savedLast, 40)
        for (ts, n) in sim.health { XCTAssertEqual(n, 1, "minute \(ts) exists once") }
        XCTAssertEqual(sim.health.count, 40)
    }

    func testAPassCutShortAfterItsSaveDoesNotDuplicateTheNewMinutes() {
        let sim = HeartRateHealth(store(), scope: scope)
        sim.pass(minutes(hour0, 0..<20), at: t0)
        sim.pass(minutes(hour0, 0..<30), at: t0.addingTimeInterval(900), commit: false)   // saved, then the process died
        XCTAssertEqual(sim.health.count, 30)
        sim.pass(minutes(hour0, 0..<45), at: t0.addingTimeInterval(1800))
        XCTAssertEqual(sim.deletedLast, 10, "the minutes the lost pass saved are removed before they are saved again")
        for (ts, n) in sim.health { XCTAssertEqual(n, 1, "minute \(ts) exists once") }
        XCTAssertEqual(sim.health.count, 45)
    }

    func testWithoutCompanionKeysTheHourIsRewrittenAsBefore() {
        // A ledger written by an earlier build holds the hour fingerprint only.
        let s = store()
        let old = minutes(hour0, 0..<20)
        let oldDesired = ["500": HealthWriteBackLedgerKeys.hourBlocks(old)[hour0]!]
        s.commit(s.plan(.heartRate, desired: oldDesired, scope: scope, now: t0, enabled: true), now: t0, enabled: true)
        let next = minutes(hour0, 0..<30)
        let plan = s.plan(.heartRate, desired: HealthWriteBackLedgerKeys.heartRateDesired(next), scope: scope,
                          now: t0.addingTimeInterval(900), enabled: true)
        XCTAssertFalse(plan.fullRewrite)
        let hp = HealthWriteBackLedgerKeys.heartRatePass(plan: plan, complete: next, stored: s.storedFingerprints(.heartRate))
        XCTAssertEqual(hp.rewrite, [hour0])
        XCTAssertTrue(hp.append.isEmpty)
    }

    // MARK: fingerprints and keys

    func testFingerprintIsDeterministicAndSensitive() {
        let a = HealthWriteBackLedgerKeys.vital(value: 52.5, at: t0)
        XCTAssertEqual(a, HealthWriteBackLedgerKeys.vital(value: 52.5, at: t0))
        XCTAssertNotEqual(a, HealthWriteBackLedgerKeys.vital(value: 52.6, at: t0))
        XCTAssertNotEqual(a, HealthWriteBackLedgerKeys.vital(value: 52.5, at: t0.addingTimeInterval(1)))
        XCTAssertNotEqual(a, HealthWriteBackLedgerKeys.retracted)
    }

    func testFnvKnownVector() {
        // FNV-1a 64 of "a" is af63dc4c8601ec8c; the builder appends a 0x1f separator, so hash the raw bytes here.
        var h: UInt64 = 0xcbf29ce484222325
        h = (h ^ 0x61) &* 0x100000001b3
        XCTAssertEqual(h, 0xaf63dc4c8601ec8c)
    }

    func testSleepFingerprintTracksSpanAndStages() {
        func entry(end: Int, kind: HealthWriteback.StageKind = .deep) -> HealthWriteback.MergedSleepEntry {
            .init(keyStartTs: 100, spanStart: 100, spanEnd: end,
                  intervals: [.init(start: 100, end: end, kind: kind)], allKeyStartTs: [100])
        }
        let base = HealthWriteBackLedgerKeys.sleep(entry(end: 200))
        XCTAssertEqual(base, HealthWriteBackLedgerKeys.sleep(entry(end: 200)))
        XCTAssertNotEqual(base, HealthWriteBackLedgerKeys.sleep(entry(end: 201)))
        XCTAssertNotEqual(base, HealthWriteBackLedgerKeys.sleep(entry(end: 200, kind: .rem)))
        let merged = HealthWriteback.MergedSleepEntry(keyStartTs: 100, spanStart: 100, spanEnd: 200,
            intervals: [.init(start: 100, end: 200, kind: .deep)], allKeyStartTs: [100, 150])
        XCTAssertNotEqual(base, HealthWriteBackLedgerKeys.sleep(merged), "absorbing a fragment must rewrite the night")
    }

    func testHourBlocksOnlyTheTouchedHourChanges() {
        let h = 3600
        let base = 500 * h
        var buckets: [(ts: Int, bpm: Double)] = (0..<120).map { (ts: base + $0 * 60, bpm: 60 + Double($0 % 5)) }
        let before = HealthWriteBackLedgerKeys.hourBlocks(buckets)
        XCTAssertEqual(Set(before.keys), [500, 501])
        buckets.append((ts: base + 120 * 60, bpm: 70))   // a new minute lands in hour 502
        let after = HealthWriteBackLedgerKeys.hourBlocks(buckets)
        XCTAssertEqual(after[500], before[500])
        XCTAssertEqual(after[501], before[501])
        XCTAssertNotNil(after[502])
        buckets[70] = (ts: buckets[70].ts, bpm: 99)   // a value inside hour 501 (indexes 60...119) changes
        let edited = HealthWriteBackLedgerKeys.hourBlocks(buckets)
        XCTAssertEqual(edited[500], before[500])
        XCTAssertNotEqual(edited[501], before[501])
    }

    func testFingerprintAndSavedValueAreWholeBpm() {
        XCTAssertEqual(HealthWriteBackLedgerKeys.wholeBpm(61.4), 61)
        XCTAssertEqual(HealthWriteBackLedgerKeys.wholeBpm(61.5), 62)
        // A late second that moves a minute's mean within the same whole bpm leaves the hour untouched.
        let a: [(ts: Int, bpm: Double)] = [(3600, 61.2), (3660, 70.0)]
        let b: [(ts: Int, bpm: Double)] = [(3600, 60.8), (3660, 70.3)]
        XCTAssertEqual(HealthWriteBackLedgerKeys.hourBlocks(a), HealthWriteBackLedgerKeys.hourBlocks(b))
        let c: [(ts: Int, bpm: Double)] = [(3600, 62.2), (3660, 70.0)]
        XCTAssertNotEqual(HealthWriteBackLedgerKeys.hourBlocks(a), HealthWriteBackLedgerKeys.hourBlocks(c))
    }

    func testHourBlockFingerprintIsOrderIndependent() {
        let a: [(ts: Int, bpm: Double)] = [(3600, 60), (3660, 61)]
        let b: [(ts: Int, bpm: Double)] = [(3660, 61), (3600, 60)]
        XCTAssertEqual(HealthWriteBackLedgerKeys.hourBlocks(a), HealthWriteBackLedgerKeys.hourBlocks(b))
    }

    func testRunsFoldConsecutiveHours() {
        XCTAssertEqual(HealthWriteBackLedgerKeys.runs(of: [5, 3, 4, 9, 11, 10, 3]), [3...5, 9...11])
        XCTAssertEqual(HealthWriteBackLedgerKeys.runs(of: []), [])
    }

    func testDeleteRangeEndsBeforeTheNextHour() {
        let r = HealthWriteBackLedgerKeys.deleteRange(for: 10...11)
        XCTAssertEqual(r.start, 36_000)
        XCTAssertEqual(r.end, 12 * 3600 - 1)
    }

    func testWorkoutFingerprintTracksWrittenFieldsAndRoute() {
        func fp(kcal: Double? = 300, route: Int = 0, end: Int = 2000) -> UInt64 {
            HealthWriteBackLedgerKeys.workout(startTs: 1000, endTs: end, sport: "Run", energyKcal: kcal,
                                              distanceM: 5000, routeToken: route)
        }
        XCTAssertEqual(fp(), fp())
        XCTAssertNotEqual(fp(), fp(kcal: 301))
        XCTAssertNotEqual(fp(), fp(kcal: nil))
        XCTAssertNotEqual(fp(), fp(route: 1), "a route that appears after the first write must trigger a rewrite")
        XCTAssertNotEqual(fp(), fp(end: 2100))
    }
}

// MARK: own-write gate (fork-perf)

final class HealthOwnWriteGateTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testAWakeRightAfterOurWriteToTheSameTypeIsSkipped() {
        var g = HealthOwnWriteGate()
        g.note("hr", at: t0)
        XCTAssertTrue(g.isSelfWake("hr", at: t0.addingTimeInterval(2)))
        XCTAssertTrue(g.isSelfWake("hr", at: t0.addingTimeInterval(14.9)))
    }

    func testALaterWakeAnotherTypeOrNoWriteIsNotSkipped() {
        var g = HealthOwnWriteGate()
        XCTAssertFalse(g.isSelfWake("hr", at: t0))
        g.note("hr", at: t0)
        XCTAssertFalse(g.isSelfWake("hr", at: t0.addingTimeInterval(15)))
        XCTAssertFalse(g.isSelfWake("sleep", at: t0.addingTimeInterval(1)))
    }

    func testAClockMovedBackwardsNeverSkips() {
        var g = HealthOwnWriteGate()
        g.note("hr", at: t0)
        XCTAssertFalse(g.isSelfWake("hr", at: t0.addingTimeInterval(-5)))
    }
}
