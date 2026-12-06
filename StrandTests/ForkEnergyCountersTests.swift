import XCTest
import WhoopStore
@testable import Strand

// fork-perf: TEMP — tests for the energy audit counters.
final class ForkEnergyCountersTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("fork-energy-\(UUID().uuidString).json")
    }

    /// The hour files of the store whose single (legacy) file would be `url`.
    private func hourFiles(_ url: URL) -> [String: [String: Int]] {
        let dir = url.deletingPathExtension()
        var out: [String: [String: Int]] = [:]
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() where name.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)),
                  let counts = try? JSONDecoder().decode([String: Int].self, from: data) else { continue }
            let base = String(name.dropLast(5))
            out[String(base.prefix(10)) + " " + String(base.suffix(2))] = counts
        }
        return out
    }

    private func cleanup(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: url.deletingPathExtension())
    }

    private func date(_ s: String) -> Date {
        let f = ISO8601DateFormatter()
        return f.date(from: s)!
    }

    func testBucketIsHourInGivenTimeZone() {
        XCTAssertEqual(ForkEnergyCounters.bucket(for: date("2026-11-20T10:59:59Z"), timeZone: utc), "2026-11-20 10")
        XCTAssertEqual(ForkEnergyCounters.bucket(for: date("2026-11-20T11:00:00Z"), timeZone: utc), "2026-11-20 11")
        let rome = TimeZone(identifier: "Europe/Rome")!
        XCTAssertEqual(ForkEnergyCounters.bucket(for: date("2026-11-20T10:00:00Z"), timeZone: rome), "2026-11-20 11")
    }

    func testCountsAccumulatePerHour() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        c.note(.hkObserverWake, at: date("2026-11-20T10:05:00Z"))
        c.note(.hkObserverWake, at: date("2026-11-20T10:50:00Z"))
        c.note(.hkObserverWake, at: date("2026-11-20T11:01:00Z"))
        let snap = c.snapshot()
        XCTAssertEqual(snap["2026-11-20 10"]?["hkObserverWake"], 2)
        XCTAssertEqual(snap["2026-11-20 11"]?["hkObserverWake"], 1)
    }

    func testDurationHelperAddsEventAndMillis() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        let end = date("2026-11-20T10:00:10Z")
        c.note(.writeBack, millis: .writeBackMs, since: end.addingTimeInterval(-2.5), at: end)
        let hour = c.snapshot()["2026-11-20 10"]
        XCTAssertEqual(hour?["writeBack"], 1)
        XCTAssertEqual(hour?["writeBackMs"], 2500)
    }

    func testZeroAmountIsNotRecorded() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        c.note(.hkSaveFailed, by: 0)
        XCTAssertTrue(c.snapshot().isEmpty)
    }

    func testFlushPersistsAndNewInstanceReloadsAndMerges() {
        let url = tempURL()
        defer { cleanup(url) }
        let now = date("2026-11-20T10:00:00Z")
        let a = ForkEnergyCounters(fileURL: url, timeZone: utc)
        a.note(.offloadCompleted, by: 3, at: now)
        a.flush(now: now)
        let b = ForkEnergyCounters(fileURL: url, timeZone: utc)
        b.note(.offloadCompleted, at: now)   // noted before the first load, must merge with the file
        XCTAssertEqual(b.snapshot()["2026-11-20 10"]?["offloadCompleted"], 4)
    }

    func testWritesAreThrottled() {
        let url = tempURL()
        defer { cleanup(url) }
        let t0 = date("2026-11-20T10:00:00Z")
        let c = ForkEnergyCounters(fileURL: url, timeZone: utc)
        c.note(.bgRescore, at: t0)                                  // first note flushes (distantPast)
        c.note(.bgRescore, at: t0.addingTimeInterval(10))           // inside the interval: memory only
        let onDisk = hourFiles(url)
        XCTAssertEqual(onDisk["2026-11-20 10"]?["bgRescore"], 1)
        c.flush(now: t0.addingTimeInterval(11))
        let after = hourFiles(url)
        XCTAssertEqual(after["2026-11-20 10"]?["bgRescore"], 2)
    }

    func testOldHoursArePruned() {
        let url = tempURL()
        defer { cleanup(url) }
        let c = ForkEnergyCounters(fileURL: url, timeZone: utc)
        let start = date("2026-01-01T00:00:00Z")
        for h in 0..<(ForkEnergyCounters.keptHours + 5) {
            c.note(.widgetReload, at: start.addingTimeInterval(Double(h) * 3600))
        }
        c.flush(now: start.addingTimeInterval(1_000_000))
        let onDisk = hourFiles(url)
        XCTAssertEqual(onDisk.count, ForkEnergyCounters.keptHours)
        XCTAssertNil(onDisk["2026-01-01 00"])
    }

    func testReportHasDayTotalsAndNoUnknownNames() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        c.note(.hkVitalsWritten, by: 56, at: date("2026-11-20T10:00:00Z"))
        c.note(.hkVitalsWritten, by: 4, at: date("2026-11-20T11:00:00Z"))
        let text = c.report()
        XCTAssertTrue(text.contains("2026-11-20 total: hkVitalsWritten=60"))
        XCTAssertTrue(text.contains("2026-11-20 10h: hkVitalsWritten=56"))
    }

    func testEmptyReport() {
        XCTAssertTrue(ForkEnergyCounters(fileURL: nil, timeZone: utc).report().contains("nothing recorded"))
    }

    // MARK: MetricKit days

    func testMetricKitDayMergeReplacesSameDayAndBounds() {
        var days: [ForkMetricKitDay] = []
        for i in 1...20 {
            days = ForkMetricKitDays.merged(days, with: ForkMetricKitDay(day: String(format: "2026-11-%02d", i), appVersion: nil))
        }
        XCTAssertEqual(days.count, ForkMetricKitDays.keptDays)
        XCTAssertEqual(days.first?.day, "2026-11-07")
        var updated = ForkMetricKitDay(day: "2026-11-20", appVersion: "1")
        updated.cpuSec = 12
        days = ForkMetricKitDays.merged(days, with: updated)
        XCTAssertEqual(days.count, ForkMetricKitDays.keptDays)
        XCTAssertEqual(days.last?.cpuSec, 12)
    }

    func testMetricKitDayRoundTripAndLine() throws {
        var d = ForkMetricKitDay(day: "2026-11-19", appVersion: "2.0.9")
        d.backgroundSec = 12_540; d.cpuSec = 300; d.exits = ["cpuLimit": 1]
        let back = try JSONDecoder().decode(ForkMetricKitDay.self, from: JSONEncoder().encode(d))
        XCTAssertEqual(back, d)
        let line = d.line()
        XCTAssertTrue(line.contains("bg=12540s"))
        XCTAssertTrue(line.contains("exits[cpuLimit=1]"))
        XCTAssertTrue(line.contains("fg=?s"))
    }

    func testCPUHelperIsMonotonicAndBooksToThePhaseCounter() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        let start = ForkEnergyCounters.cpuNowMillis()
        var x = 0.0
        for i in 0..<2_000_000 { x += Double(i).squareRoot() }
        XCTAssertGreaterThan(x, 0)
        XCTAssertGreaterThanOrEqual(ForkEnergyCounters.cpuNowMillis(), start)
        let now = date("2026-11-21T09:00:00Z")
        c.noteCPU(.cpuRescoreMs, since: start, at: now)
        c.note(.nightCardTask, at: now)
        let hour = c.snapshot()["2026-11-21 09"]
        XCTAssertNotNil(hour?["nightCardTask"])
        XCTAssertTrue(ForkEnergyCounters.Counter.allCases.contains(.cpuProcessMs))
    }

    // MARK: Per-source counters (round 3)

    func testRescoreTriggersMapToTheirOwnCounters() {
        typealias C = ForkEnergyCounters
        XCTAssertEqual(C.rescoreCounters(trigger: "idle").runs, .rescoreIdle)
        XCTAssertEqual(C.rescoreCounters(trigger: "post-offload").ms, .rescorePostOffloadMs)
        XCTAssertEqual(C.rescoreCounters(trigger: "resume-gated").runs, .rescoreResume)
        XCTAssertEqual(C.rescoreCounters(trigger: "resume-forced").ms, .rescoreResumeMs)
        XCTAssertEqual(C.rescoreCounters(trigger: "forced").runs, .rescoreForced)
        XCTAssertEqual(C.rescoreCounters(trigger: "sleep-wear-history-repair").runs, .rescoreForced)
    }

    func testBLEFrameCountsAllAndDataFrames() {
        let c = ForkEnergyCounters.shared
        c.reset()
        c.noteBLEFrame(isData: false)
        c.noteBLEFrame(isData: true)
        c.noteBLEFrame(isData: true)
        let total = c.snapshot().values.reduce(into: [String: Int]()) { acc, hour in
            for (k, v) in hour { acc[k, default: 0] += v }
        }
        XCTAssertEqual(total["bleFrames"], 3)
        XCTAssertEqual(total["bleRawFrames"], 2)
        c.reset()
    }

    func testLogLineCountsEveryLineAndCarriesSubMillisecondTime() {
        let c = ForkEnergyCounters.shared
        c.reset()
        for _ in 0..<3 { c.noteLogLine(sinceNanos: DispatchTime.now().uptimeNanoseconds) }
        let total = c.snapshot().values.reduce(into: [String: Int]()) { acc, hour in
            for (k, v) in hour { acc[k, default: 0] += v }
        }
        XCTAssertEqual(total["logLines"], 3)
        XCTAssertLessThan(total["logAppendMs", default: 0], 5, "instant lines must not book whole milliseconds")
        c.reset()
    }

    func testNewCountersAppearInTheReportAndTheWorkersBucketIsRenamed() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        let at = date("2026-11-21T09:00:00Z")
        for counter in [ForkEnergyCounters.Counter.widgetReloadLive, .widgetReloadFork, .widgetReloadCoach,
                        .widgetPublishPostOffload, .rescoreDaysCached, .hrSamples, .liveWillChange, .uiBodyBg] {
            c.note(counter, at: at)
        }
        let report = c.report()
        for name in ["widgetReloadLive", "widgetReloadFork", "widgetReloadCoach", "widgetPublishPostOffload",
                     "rescoreDaysCached", "hrSamples", "liveWillChange", "uiBodyBg"] {
            XCTAssertTrue(report.contains("\(name)=1"), name)
        }
        XCTAssertEqual(ForkEnergyCounters.bucket(threadName: "x.cooperative", isMain: false), .cpuThrWorkersMs)
        XCTAssertNil(ForkEnergyCounters.Counter(rawValue: "cpuThrCoopMs"))
    }

    // MARK: Re-score phases

    func testRescorePhasesBookEachBucketOnceAndThreadMicrosecondsAsMillis() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        var tally = ForkEnergyCounters.RescorePhaseTally()
        tally.keyMs = 40; tally.prepMs = 900; tally.scoreMs = 300; tally.scoreThreadUs = 250_900
        tally.restMs = 60; tally.paceMs = 1_200
        let now = date("2026-11-24T09:00:00Z")
        c.noteRescorePhases(preMs: 75, tally, at: now)
        let hour = c.snapshot()["2026-11-24 09"]
        XCTAssertEqual(hour?["rescorePreMs"], 75)
        XCTAssertEqual(hour?["rescoreKeyMs"], 40)
        XCTAssertEqual(hour?["rescorePrepMs"], 900)
        XCTAssertEqual(hour?["rescoreScoreMs"], 300)
        XCTAssertEqual(hour?["rescoreScoreThrMs"], 250)
        XCTAssertEqual(hour?["rescoreLoopRestMs"], 60)
        XCTAssertEqual(hour?["rescorePaceMs"], 1_200)
    }

    func testRescorePhasesBookTheMainThreadShareOfKeyAndPrep() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        var tally = ForkEnergyCounters.RescorePhaseTally()
        tally.keyMainUs = 12_900; tally.prepMainUs = 4_100
        let now = date("2026-11-24T09:00:00Z")
        c.noteRescorePhases(preMs: 0, tally, at: now)
        let hour = c.snapshot()["2026-11-24 09"]
        XCTAssertEqual(hour?["rescoreKeyMainMs"], 12)
        XCTAssertEqual(hour?["rescorePrepMainMs"], 4)
    }

    func testRescoreLapReportsTheMainShareWithoutGoingNegative() {
        var tally = ForkEnergyCounters.RescorePhaseTally()
        _ = tally.lap()
        XCTAssertGreaterThanOrEqual(tally.lastMainUs, 0)
        XCTAssertGreaterThanOrEqual(ForkEnergyCounters.mainThreadCPUMicros(), 0)
    }

    func testRescoreLapsAreNonNegativeAndThreadClockAdvances() {
        var tally = ForkEnergyCounters.RescorePhaseTally()
        XCTAssertGreaterThanOrEqual(tally.lap(), 0)
        let t0 = ForkEnergyCounters.threadCPUNanos()
        var x = 0.0
        for i in 0..<2_000_000 { x += Double(i).squareRoot() }
        XCTAssertGreaterThan(x, 0)
        XCTAssertGreaterThan(ForkEnergyCounters.threadCPUNanos(), t0)
        XCTAssertGreaterThanOrEqual(tally.lap(), 0)
    }

    // MARK: Main-thread call sites

    private func ms(_ n: UInt64) -> UInt64 { n * 1_000_000 }

    private func drained(_ meter: inout ForkMainCPU.Meter) -> [ForkMainCPU.Point: Int] {
        Dictionary(uniqueKeysWithValues: meter.drainMillis().map { ($0.point, $0.ms) })
    }

    func testNestedPointsBookExclusiveTimeSoTheyAddUp() {
        var m = ForkMainCPU.Meter()
        let notify = m.begin(.bleNotify, at: 0)
        let router = m.begin(.bleRouter, at: ms(2))          // 2 ms of the handler's own work first
        let log = m.begin(.log, at: ms(3))
        m.end(log, at: ms(4))                                  // log: 1 ms
        m.end(router, at: ms(10))                              // router: 8 ms inclusive, 7 exclusive
        m.end(notify, at: ms(12))                              // notify: 12 inclusive, 12 - 8 = 4 exclusive
        let out = drained(&m)
        XCTAssertEqual(out[.log], 1)
        XCTAssertEqual(out[.bleRouter], 7)
        XCTAssertEqual(out[.bleNotify], 4)
        XCTAssertEqual(out.values.reduce(0, +), 12)            // = the outermost point's elapsed time
        XCTAssertTrue(m.isIdle)
    }

    func testAnEndIsIdempotentAndALateTokenNeverClosesAnotherPoint() {
        var m = ForkMainCPU.Meter()
        let first = m.begin(.offload, at: 0)
        m.end(first, at: ms(5))
        let second = m.begin(.sinks, at: ms(6))               // opened after the first one closed
        m.end(first, at: ms(9))                                // a late `end` of the first (after an await): no effect
        XCTAssertFalse(m.isIdle)
        m.end(second, at: ms(11))
        let out = drained(&m)
        XCTAssertEqual(out[.offload], 5)
        XCTAssertEqual(out[.sinks], 5)
    }

    func testAnOuterEndClosesAnInnerPointThatWasLeftOpen() {
        var m = ForkMainCPU.Meter()
        let outer = m.begin(.bleNotify, at: 0)
        _ = m.begin(.bleCollector, at: ms(1))                  // never ended
        m.end(outer, at: ms(6))
        XCTAssertTrue(m.isIdle)
        let out = drained(&m)
        XCTAssertEqual(out[.bleCollector], 5)
        XCTAssertEqual(out[.bleNotify], 1)
    }

    func testSubMillisecondRemaindersCarryToTheNextDrain() {
        var m = ForkMainCPU.Meter()
        for _ in 0..<4 {
            let t = m.begin(.ingestHR, at: 0)
            m.end(t, at: 400_000)                              // 0.4 ms each
        }
        XCTAssertEqual(drained(&m)[.ingestHR], 1)              // 1.6 ms booked as 1 ms, 0.6 ms kept
        let t = m.begin(.ingestHR, at: 0)
        m.end(t, at: 500_000)
        XCTAssertEqual(drained(&m)[.ingestHR], 1)              // 0.6 + 0.5 = 1.1 ms
    }

    func testNothingBookedBeforeAMillisecondAccumulates() {
        var m = ForkMainCPU.Meter()
        let t = m.begin(.log, at: 0)
        m.end(t, at: 900_000)
        XCTAssertTrue(m.drainMillis().isEmpty)
    }

    func testFramesAreClassifiedByTheTypeByteOfTheirFamily() {
        func frame(type: UInt8, at index: Int, count: Int = 12) -> [UInt8] {
            var f = [UInt8](repeating: 0, count: count); f[index] = type; return f
        }
        typealias C = ForkMainCPU.FrameClass
        XCTAssertEqual(C.classify(frame: frame(type: 43, at: 4), family: .whoop4), .raw43)
        XCTAssertEqual(C.classify(frame: frame(type: 40, at: 4), family: .whoop4), .realtime40)
        for offload: UInt8 in [47, 48, 49, 50, 56] {
            XCTAssertEqual(C.classify(frame: frame(type: offload, at: 4), family: .whoop4), .offload)
            XCTAssertEqual(C.classify(frame: frame(type: offload, at: 8), family: .whoop5), .offload)
        }
        XCTAssertEqual(C.classify(frame: frame(type: 43, at: 8), family: .whoop5), .raw43)
        // The 4.0 offset is not read on a 5/MG, and vice versa.
        XCTAssertEqual(C.classify(frame: frame(type: 43, at: 4), family: .whoop5), .other)
        XCTAssertEqual(C.classify(frame: frame(type: 43, at: 8), family: .whoop4), .other)
        XCTAssertEqual(C.classify(frame: [1, 2, 3], family: .whoop5), .other)
        XCTAssertEqual(Set(C.allCases.map { $0.counters.count }).count, C.allCases.count)
        XCTAssertEqual(Set(C.allCases.map { $0.counters.bytes }).count, C.allCases.count)
    }

    func testEveryPointHasItsOwnCounter() {
        let counters = ForkMainCPU.Point.allCases.map(\.counter)
        XCTAssertEqual(Set(counters).count, counters.count)
    }

    func testMeterCountsCallsPerPointAndOnlyOffersCallCountersForTheNewOnes() {
        var meter = ForkMainCPU.Meter()
        let a = meter.begin(.chunkAck, at: 0); meter.end(a, at: 1_000_000)
        let b = meter.begin(.chunkAck, at: 2_000_000); meter.end(b, at: 3_000_000)
        let c = meter.begin(.bleNotify, at: 4_000_000); meter.end(c, at: 5_000_000)
        let calls = meter.drainCalls()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.counter, .chunkAckCalls)
        XCTAssertEqual(calls.first?.calls, 2)
        XCTAssertTrue(meter.drainCalls().isEmpty)
        let counters = ForkMainCPU.Point.allCases.compactMap(\.callsCounter)
        XCTAssertEqual(Set(counters).count, counters.count)
    }

    func testOnlyTheLiveActivityPointsAreNotBLE() {
        XCTAssertEqual(ForkMainCPU.Point.allCases.filter { !$0.isBLE }, [.liveActivity, .liveActivityList])
        XCTAssertEqual(Set(ForkMainCPU.Point.allCases.map(\.label)).count, ForkMainCPU.Point.allCases.count)
    }

    func testMainSplitLineNamesWhatIsAttributedAndWhatIsNot() {
        var counts: [String: Int] = [ForkEnergyCounters.Counter.cpuThrMainMs.rawValue: 1_000]
        XCTAssertNil(ForkEnergyCounters.mainSplitLine(counts))                    // nothing booked by a call site
        counts[ForkEnergyCounters.Counter.mainBleNotifyMs.rawValue] = 300
        counts[ForkEnergyCounters.Counter.mainBleRouterMs.rawValue] = 100
        counts[ForkEnergyCounters.Counter.mainLogMs.rawValue] = 50
        XCTAssertEqual(ForkEnergyCounters.mainSplitLine(counts),
                       "main split: main=1000ms attributed=450ms (notify=300 router=100 log=50) unattributed=550ms (55%)")
        counts[ForkEnergyCounters.Counter.mainSinksMs.rawValue] = 900             // more than the sampled main: floors at 0
        XCTAssertTrue(ForkEnergyCounters.mainSplitLine(counts)?.hasSuffix("unattributed=0ms (0%)") == true)
        XCTAssertNil(ForkEnergyCounters.mainSplitLine([ForkEnergyCounters.Counter.mainLogMs.rawValue: 5]))  // no main sample
    }

    func testReportCarriesTheSplitLineBesideTheHour() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        let now = date("2026-11-24T09:00:00Z")
        c.note(.cpuThrMainMs, by: 500, at: now)
        c.note(.mainBleNotifyMs, by: 200, at: now)
        XCTAssertTrue(c.report().contains("main split: main=500ms attributed=200ms (notify=200) unattributed=300ms (60%)"))
    }

    // MARK: - Real main thread against "the first listed thread"

    func testAttributeBooksTheCapturedMainThreadEvenWhenItIsNotListedFirst() {
        typealias C = ForkEnergyCounters
        let slices = [
            C.ThreadSlice(id: 1, name: "", cpuMs: 900, isMain: true),                    // listed first, not the real main
            C.ThreadSlice(id: 2, name: "", cpuMs: 100, isMain: false, isRealMain: true)]
        let split = C.attribute(slices: slices, previous: [:], processDelta: 1_000)
        XCTAssertEqual(split.byBucket[.cpuThrMainMs], 900)
        XCTAssertEqual(split.byBucket[.cpuThrMainRealMs], 100)
    }

    func testMainCheckSaysUnknownMismatchOrNothing() {
        typealias C = ForkEnergyCounters
        let agree = [C.ThreadSlice(id: 1, name: "", cpuMs: 1, isMain: true, isRealMain: true)]
        let differ = [C.ThreadSlice(id: 1, name: "", cpuMs: 1, isMain: true),
                      C.ThreadSlice(id: 2, name: "", cpuMs: 1, isMain: false, isRealMain: true)]
        XCTAssertEqual(C.mainCheck(slices: agree, captured: false), .mainThreadUnknown)
        XCTAssertNil(C.mainCheck(slices: agree, captured: true))
        XCTAssertEqual(C.mainCheck(slices: differ, captured: true), .mainThreadMismatch)
    }

    func testMainCheckLineComparesTheTwoFigures() {
        var counts: [String: Int] = [:]
        XCTAssertNil(ForkEnergyCounters.mainCheckLine(counts))
        counts[ForkEnergyCounters.Counter.cpuThrMainMs.rawValue] = 6_900
        counts[ForkEnergyCounters.Counter.cpuThrMainRealMs.rawValue] = 120
        counts[ForkEnergyCounters.Counter.mainThreadMismatch.rawValue] = 288
        XCTAssertEqual(ForkEnergyCounters.mainCheckLine(counts),
                       "main check: first=6900ms real=120ms mismatch=288 unknown=0")
    }

    func testTheRealMainThreadIsCapturedOnTheMainThreadAndFoundInTheLiveList() {
        let done = expectation(description: "main")
        DispatchQueue.main.async {
            ForkEnergyCounters.captureMainThreadIfNeeded()
            let slices = ForkEnergyCounters.threadSlices()
            XCTAssertEqual(slices.filter(\.isRealMain).count, 1)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    // MARK: Unattributed writes (fork-perf: TEMP)

    func testWalPagesBookTheDeltaAfterABaselineAndRestartOnAReopen() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        let now = date("2026-12-03T10:00:00Z")
        c.bookWalPages(source: "strap", total: 100, at: now)               // not registered: ignored
        c.registerWalPagesSource("strap") { 0 }
        c.bookWalPages(source: "strap", total: 100, at: now)               // baseline
        c.bookWalPages(source: "strap", total: 140, at: now)
        c.bookWalPages(source: "strap", total: 30, at: now)                // reopened: new baseline, nothing booked
        c.bookWalPages(source: "strap", total: 35, at: now)
        c.bookWalPages(source: "strap", total: 0, at: now)                 // nothing to read
        XCTAssertEqual(c.snapshot()["2026-12-03 10"]?["diskWSqliteWalPagesTotal"], 45)
        c.registerWalPagesSource("strap") { 0 }                            // a rebuilt store: baseline again
        c.bookWalPages(source: "strap", total: 500, at: now)
        XCTAssertEqual(c.snapshot()["2026-12-03 10"]?["diskWSqliteWalPagesTotal"], 45)
    }

    func testLedgerFullRewriteReasonFollowsThePlanOrderAndAgreesWithIt() {
        typealias L = HealthWriteBackLedger
        let now = Date(timeIntervalSince1970: 1_000_000)
        var ledger = L()
        let desired: [String: UInt64] = ["a": 1]
        func reason(scope: String = "s", build: String = "b", at: Date = now, enabled: Bool = true) -> ForkEnergyCounters.Counter? {
            let r = ledger.fullRewriteReason(.vitals, scope: scope, build: build, now: at, enabled: enabled)
            XCTAssertEqual(r != nil, ledger.plan(.vitals, desired: desired, scope: scope, build: build, now: at, enabled: enabled).fullRewrite)
            return r
        }
        XCTAssertEqual(reason(enabled: false), .ledgerFullDisabled)
        XCTAssertEqual(reason(), .ledgerFullNoEntry)
        ledger.commit(ledger.plan(.vitals, desired: desired, scope: "s", build: "b", now: now, enabled: true), now: now)
        XCTAssertNil(reason())
        XCTAssertEqual(reason(build: "c"), .ledgerFullBuild)
        XCTAssertEqual(reason(scope: "t"), .ledgerFullScope)
        XCTAssertEqual(reason(at: now.addingTimeInterval(L.ttl)), .ledgerFullTtl)
        XCTAssertEqual(reason(at: now.addingTimeInterval(-1)), .ledgerFullTtl)
    }

    func testEveryPostLoopPhaseHasItsOwnCounterAndUnknownNamesAreStillCounted() {
        let names = ["dayReplay", "baselines", "score2", "watchFold", "persist", "weekly", "steps", "sleepWrite",
                     "sleepHeal", "workouts", "tail"]
        let counters = names.map(ForkEnergyCounters.postLoopPhaseCounter)
        XCTAssertEqual(Set(counters).count, names.count)
        XCTAssertFalse(counters.contains(.rescorePostOtherMs))
        XCTAssertEqual(ForkEnergyCounters.postLoopPhaseCounter("later"), .rescorePostOtherMs)
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        let now = date("2026-12-04T09:00:00Z")
        c.notePostLoopPhase("persist", cpuSince: ForkEnergyCounters.cpuNowMillis() - 25, at: now)
        XCTAssertGreaterThanOrEqual(c.snapshot()["2026-12-04 09"]?["rescorePostPersistMs"] ?? 0, 25)
    }

    // MARK: Per-hour files

    func testAFlushWritesOnlyTheHoursThatChanged() throws {
        let url = tempURL()
        defer { cleanup(url) }
        let t0 = date("2026-11-20T10:00:00Z")
        let c = ForkEnergyCounters(fileURL: url, timeZone: utc)
        c.note(.bgRescore, at: t0)
        c.note(.bgRescore, at: t0.addingTimeInterval(3600))        // 11h, inside the interval: memory only
        c.flush(now: t0.addingTimeInterval(3601))
        let file10 = url.deletingPathExtension().appendingPathComponent("2026-11-20-10.json")
        let before = try FileManager.default.attributesOfItem(atPath: file10.path)[.modificationDate] as? Date
        Thread.sleep(forTimeInterval: 0.02)
        c.note(.bgRescore, at: t0.addingTimeInterval(7300))        // 12h
        c.flush(now: t0.addingTimeInterval(7301))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file10.path)[.modificationDate] as? Date, before,
                       "the 10h file was not rewritten")
        XCTAssertEqual(hourFiles(url).keys.sorted(), ["2026-11-20 10", "2026-11-20 11", "2026-11-20 12"])
    }

    func testAFlushWithNothingChangedWritesNothing() {
        let url = tempURL()
        defer { cleanup(url) }
        let t0 = date("2026-11-20T10:00:00Z")
        let c = ForkEnergyCounters(fileURL: url, timeZone: utc)
        c.note(.bgRescore, at: t0)
        c.flush(now: t0.addingTimeInterval(1))
        let first = c.snapshot()["2026-11-20 10"]?["countersFlushBytes"] ?? 0
        c.flush(now: t0.addingTimeInterval(2))
        c.flush(now: t0.addingTimeInterval(3))
        XCTAssertEqual(c.snapshot()["2026-11-20 10"]?["countersFlushBytes"] ?? 0, first)
        XCTAssertEqual(ForkEnergyCounters.flushInterval, 300)
    }

    func testBytesWrittenPerFlushStayFarBelowTheOldWholeFileRewrite() {
        let url = tempURL()
        defer { cleanup(url) }
        let c = ForkEnergyCounters(fileURL: url, timeZone: utc)
        let start = date("2026-11-14T00:00:00Z")
        for h in 0..<(7 * 24) { for k in ForkEnergyCounters.Counter.allCases.prefix(80) { c.note(k, at: start.addingTimeInterval(Double(h) * 3600)) } }
        c.flush(now: start.addingTimeInterval(8 * 24 * 3600))
        c.note(.bgRescore, at: start.addingTimeInterval(8 * 24 * 3600 + 400))
        c.flush(now: start.addingTimeInterval(8 * 24 * 3600 + 401))
        let one = (c.snapshot()["2026-11-22 00"]?["countersFlushBytes"] ?? 0)
        XCTAssertLessThan(one, 20_000, "one hour file, not 168 hours of JSON")
    }

    func testLegacyFileIsMigratedAndDeletedOnlyAfterEveryHourIsWritten() throws {
        let url = tempURL()
        defer { cleanup(url) }
        let legacy: [String: [String: Int]] = ["2026-11-20 10": ["bgRescore": 4], "2026-11-20 11": ["bgRescore": 2]]
        try JSONEncoder().encode(legacy).write(to: url)
        let c = ForkEnergyCounters(fileURL: url, timeZone: utc)
        XCTAssertEqual(c.snapshot()["2026-11-20 10"]?["bgRescore"], 4)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "still there until the hours are written")
        c.flush(now: date("2026-11-20T12:00:00Z"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(hourFiles(url)["2026-11-20 10"]?["bgRescore"], 4)
        XCTAssertEqual(hourFiles(url)["2026-11-20 11"]?["bgRescore"], 2)
        let again = ForkEnergyCounters(fileURL: url, timeZone: utc)
        XCTAssertEqual(again.snapshot()["2026-11-20 10"]?["bgRescore"], 4)
    }

    func testFailedWriteLeavesTheLegacyFileIntact() throws {
        let url = tempURL()
        defer { cleanup(url) }
        let legacy: [String: [String: Int]] = ["2026-11-20 10": ["bgRescore": 4]]
        let raw = try JSONEncoder().encode(legacy)
        try raw.write(to: url)
        let c = ForkEnergyCounters(fileURL: url, timeZone: utc)
        XCTAssertEqual(c.snapshot()["2026-11-20 10"]?["bgRescore"], 4)
        // A directory where the hour file must go makes the write fail.
        let dir = url.deletingPathExtension()
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("2026-11-20-10.json"), withIntermediateDirectories: true)
        c.flush(now: date("2026-11-20T12:00:00Z"))
        XCTAssertEqual(try Data(contentsOf: url), raw, "the old file is untouched")
    }

    func testAnHourThatAlreadyHasAFileIsNotCountedTwiceFromTheLegacyFile() throws {
        let url = tempURL()
        defer { cleanup(url) }
        let t = date("2026-11-20T10:00:00Z")
        let first = ForkEnergyCounters(fileURL: url, timeZone: utc)
        first.note(.bgRescore, by: 3, at: t)
        first.flush(now: t)
        try JSONEncoder().encode(["2026-11-20 10": ["bgRescore": 3]]).write(to: url)   // a leftover from a failed delete
        let second = ForkEnergyCounters(fileURL: url, timeZone: utc)
        XCTAssertEqual(second.snapshot()["2026-11-20 10"]?["bgRescore"], 3)
    }

    // MARK: WAL checkpoint probe (fork-perf: TEMP)

    private func reading(seq: UInt32, backfill: UInt32, maxFrame: UInt32, wal: Int = 0, db: Int = 0) -> ForkWalProbe.Reading {
        ForkWalProbe.Reading(sequence: seq, backfill: backfill, maxFrame: maxFrame, walBytes: wal, dbBytes: db)
    }

    func testWalProbeDeltaSameCycleCountsBackfillProgressOnly() {
        let d = ForkWalProbe.delta(previous: reading(seq: 3, backfill: 100, maxFrame: 900, db: 1000),
                                   current: reading(seq: 3, backfill: 400, maxFrame: 950, db: 1500))
        XCTAssertEqual(d, ForkWalProbe.Delta(resets: 0, backfillPages: 300, dbGrowthBytes: 500))
        let rebuilt = ForkWalProbe.delta(previous: reading(seq: 3, backfill: 400, maxFrame: 950),
                                         current: reading(seq: 3, backfill: 0, maxFrame: 10))
        XCTAssertEqual(rebuilt, ForkWalProbe.Delta())                    // index rebuilt: a new baseline, nothing booked
    }

    func testWalProbeDeltaResetClosesThePreviousCycleAndOpensANewOne() {
        let d = ForkWalProbe.delta(previous: reading(seq: 3, backfill: 3000, maxFrame: 4000, db: 2000),
                                   current: reading(seq: 4, backfill: 250, maxFrame: 600, db: 1000))
        XCTAssertEqual(d, ForkWalProbe.Delta(resets: 1, backfillPages: 1000 + 250, dbGrowthBytes: 0))
        let wrapped = ForkWalProbe.delta(previous: reading(seq: .max, backfill: 10, maxFrame: 10),
                                         current: reading(seq: 1, backfill: 0, maxFrame: 5))
        XCTAssertEqual(wrapped.resets, 2)
    }

    func testWalProbeDeltaSequenceGoingBackwardsBooksOneReset() {
        // 5 Dec: a connection with a stale checkpoint sequence rewrote a lower number, and the unsigned subtraction booked 4294967295.
        let back = ForkWalProbe.delta(previous: reading(seq: 5, backfill: 10, maxFrame: 10),
                                      current: reading(seq: 4, backfill: 0, maxFrame: 5))
        XCTAssertEqual(back.resets, 1)
        let far = ForkWalProbe.delta(previous: reading(seq: 3, backfill: 10, maxFrame: 10),
                                     current: reading(seq: 3 + 5000, backfill: 0, maxFrame: 5))
        XCTAssertEqual(far.resets, 1)
        let forward = ForkWalProbe.delta(previous: reading(seq: 3, backfill: 10, maxFrame: 10),
                                         current: reading(seq: 6, backfill: 0, maxFrame: 5))
        XCTAssertEqual(forward.resets, 3)
    }

    func testReportDayTotalTakesTheMaxOfWalFileMaxBytes() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        c.bookWalProbe(path: "/db", reading: reading(seq: 1, backfill: 0, maxFrame: 1, wal: 2_000_000), at: date("2026-12-05T10:00:00Z"))
        c.bookWalProbe(path: "/db", reading: reading(seq: 1, backfill: 0, maxFrame: 1, wal: 5_000_000), at: date("2026-12-05T11:00:00Z"))
        c.note(.hkObserverWake, by: 2, at: date("2026-12-05T10:00:00Z"))
        c.note(.hkObserverWake, by: 3, at: date("2026-12-05T11:00:00Z"))
        let text = c.report()
        let total = text.split(separator: "\n").first { $0.hasPrefix("2026-12-05 total:") }.map(String.init) ?? ""
        XCTAssertTrue(total.contains("hkObserverWake=5"), total)               // a count is summed
        XCTAssertTrue(total.contains("walFileMaxBytes=5000000"), total)        // a size is the largest hour, not 7 MB
    }

    func testLoadMergeKeepsTheMaxOfWalFileMaxBytes() {
        let url = tempURL(); defer { cleanup(url) }
        let a = ForkEnergyCounters(fileURL: url, timeZone: utc)
        a.bookWalProbe(path: "/db", reading: reading(seq: 1, backfill: 0, maxFrame: 1, wal: 3_000_000), at: date("2026-12-05T10:00:00Z"))
        a.note(.hkObserverWake, at: date("2026-12-05T10:00:00Z"))
        a.flush(now: date("2026-12-05T10:30:00Z"))
        let b = ForkEnergyCounters(fileURL: url, timeZone: utc)   // noted before the first load, so the file merges into memory
        b.bookWalProbe(path: "/db", reading: reading(seq: 1, backfill: 0, maxFrame: 1, wal: 1_000_000), at: date("2026-12-05T10:00:00Z"))
        b.note(.hkObserverWake, at: date("2026-12-05T10:00:00Z"))
        let hour = b.snapshot()["2026-12-05 10"]
        XCTAssertEqual(hour?["walFileMaxBytes"], 3_000_000)
        XCTAssertEqual(hour?["hkObserverWake"], 2)
    }

    func testLatestCountersReplaceWithinAnHourAndTheDayTakesTheNewestHour() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        c.noteLatest(.dexcomCatchUpRows, value: 40, at: date("2026-12-05T10:00:00Z"))
        c.noteLatest(.dexcomCatchUpRows, value: 12, at: date("2026-12-05T10:30:00Z"))
        c.noteLatest(.dexcomCatchUpSpanMin, value: 0, at: date("2026-12-05T10:30:00Z"))
        c.noteLatest(.dexcomCatchUpRows, value: 7, at: date("2026-12-05T14:00:00Z"))
        c.note(.hkObserverWake, by: 2, at: date("2026-12-05T10:00:00Z"))
        c.note(.hkObserverWake, by: 3, at: date("2026-12-05T14:00:00Z"))
        XCTAssertEqual(c.snapshot()["2026-12-05 10"]?["dexcomCatchUpRows"], 12)
        XCTAssertEqual(c.snapshot()["2026-12-05 10"]?["dexcomCatchUpSpanMin"], 0, "a zero span is kept")
        let total = c.report().split(separator: "\n").first { $0.hasPrefix("2026-12-05 total:") }.map(String.init) ?? ""
        XCTAssertTrue(total.contains("dexcomCatchUpRows=7"), total)
        XCTAssertTrue(total.contains("dexcomCatchUpSpanMin=0"), total)
        XCTAssertTrue(total.contains("hkObserverWake=5"), total)
    }

    func testLatestValueNotedAfterLoadReplacesTheStoredOne() {
        let url = tempURL(); defer { cleanup(url) }
        let a = ForkEnergyCounters(fileURL: url, timeZone: utc)
        a.noteLatest(.dexcomCatchUpRows, value: 40, at: date("2026-12-05T10:00:00Z"))
        a.flush(now: date("2026-12-05T10:30:00Z"))
        let b = ForkEnergyCounters(fileURL: url, timeZone: utc)
        b.noteLatest(.dexcomCatchUpRows, value: 5, at: date("2026-12-05T10:00:00Z"))
        XCTAssertEqual(b.snapshot()["2026-12-05 10"]?["dexcomCatchUpRows"], 5)
    }

    func testReportCarriesTheCounterLegend() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        c.note(.hkObserverWake, at: date("2026-12-05T10:00:00Z"))
        XCTAssertTrue(c.report().contains("walFileMaxBytes = largest -wal seen (max, not sum); fsTouched* = sizes of files modified, not bytes written"))
    }

    func testBookWalProbeBaselinesThenBooksDeltasAndKeepsTheHourlyWalMaximum() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        let now = date("2026-12-05T10:00:00Z")
        c.bookWalProbe(path: "/db", reading: reading(seq: 1, backfill: 0, maxFrame: 500, wal: 2_000_000, db: 100), at: now)
        XCTAssertNil(c.snapshot()["2026-12-05 10"]?["walCkptResets"])     // baseline books nothing but the size
        c.bookWalProbe(path: "/db", reading: reading(seq: 2, backfill: 40, maxFrame: 90, wal: 500_000, db: 4196), at: now)
        c.bookWalProbe(path: "/db", reading: reading(seq: 2, backfill: 90, maxFrame: 90, wal: 900_000, db: 4196), at: now)
        let hour = c.snapshot()["2026-12-05 10"]
        XCTAssertEqual(hour?["walCkptResets"], 1)
        XCTAssertEqual(hour?["walCkptBackfillPages"], 500 + 40 + 50)
        XCTAssertEqual(hour?["walFileMaxBytes"], 2_000_000)
        XCTAssertEqual(hour?["dbFileGrowthBytes"], 4096)
        c.bookWalProbe(path: "/db", reading: nil, at: now)               // gone: forgotten, so the next one is a baseline
        c.bookWalProbe(path: "/db", reading: reading(seq: 9, backfill: 5, maxFrame: 5, wal: 1), at: now)
        XCTAssertEqual(c.snapshot()["2026-12-05 10"]?["walCkptResets"], 1)
    }

    func testWalProbeReadsARealStoreAndSeesTheRestartAfterAFullCheckpoint() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fork-wal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("probe.sqlite").path
        let store = try await WhoopStore(path: path)
        XCTAssertEqual(ForkWalProbe.databases(in: dir), [path])
        for i in 0..<20 { try await store.recordEvent(deviceId: "d", ts: 1000 + i, kind: "K", payloadJSON: "{}") }
        let first = try XCTUnwrap(ForkWalProbe.read(databasePath: path))
        XCTAssertGreaterThan(first.maxFrame, 0)
        XCTAssertGreaterThan(first.walBytes, 0)
        XCTAssertEqual(first.backfill, 0)                                  // nothing copied back yet (4000-page autocheckpoint)
        try await store.checkpointWAL()                                    // the test checkpoints; the probe never does
        try await store.recordEvent(deviceId: "d", ts: 5000, kind: "K", payloadJSON: "{}")
        let second = try XCTUnwrap(ForkWalProbe.read(databasePath: path))
        XCTAssertEqual(second.sequence, first.sequence &+ 1)
        let delta = ForkWalProbe.delta(previous: first, current: second)
        XCTAssertEqual(delta.resets, 1)
        XCTAssertEqual(delta.backfillPages, Int(first.maxFrame) + Int(second.backfill))
        _ = store
    }

    // MARK: Container file scan (fork-perf: TEMP)

    func testFileScanClassifiesByNameThenFolder() {
        typealias S = ForkFileScan
        XCTAssertEqual(S.classify(path: "/a/OpenWhoop/whoop.sqlite", appGroup: false), .db)
        XCTAssertEqual(S.classify(path: "/a/OpenWhoop/whoop.sqlite-wal", appGroup: false), .wal)
        XCTAssertEqual(S.classify(path: "/a/OpenWhoop/whoop.sqlite-shm", appGroup: false), .shm)
        XCTAssertEqual(S.classify(path: "/a/OpenWhoop/strap-log/0001.log", appGroup: false), .strapLog)
        XCTAssertEqual(S.classify(path: "/a/ForkPerf/energy-counters/x.json", appGroup: false), .forkPerf)
        XCTAssertEqual(S.classify(path: "/a/Library/Preferences/app.plist", appGroup: false), .prefs)
        XCTAssertEqual(S.classify(path: "/a/Library/Caches/img.bin", appGroup: false), .caches)
        XCTAssertEqual(S.classify(path: "/g/snapshot.json", appGroup: true), .appGroup)
        XCTAssertEqual(S.classify(path: "/tmp/x.json", appGroup: false), .other)
    }

    func testFileScanBooksTouchedAndGrowthAfterABaselineAndReportsRecentFiles() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("fork-scan-\(UUID().uuidString)")
        try fm.createDirectory(at: dir.appendingPathComponent("ForkPerf"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let wal = dir.appendingPathComponent("whoop.sqlite-wal"), perf = dir.appendingPathComponent("ForkPerf/a.json")
        try Data(count: 1000).write(to: wal); try Data(count: 10).write(to: perf)
        let roots = [ForkFileScan.Root(label: "support", url: dir)]
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        let now = date("2026-12-05T10:00:00Z")
        c.registerFileScanRoots(roots)
        c.bookFileScan(ForkFileScan.scan(roots: roots), at: now)                  // baseline
        XCTAssertNil(c.snapshot()["2026-12-05 10"]?["fsTouchedWalBytes"])
        try Data(count: 5000).write(to: wal)                                      // wal grew and was touched
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: wal.path)
        try fm.removeItem(at: perf)                                               // a smaller category shrinks: books no growth
        c.bookFileScan(ForkFileScan.scan(roots: roots), at: now)
        let hour = c.snapshot()["2026-12-05 10"]
        XCTAssertEqual(hour?["fsTouchedWalBytes"], 5000)
        XCTAssertEqual(hour?["fsGrowthWalBytes"], 4000)
        XCTAssertNil(hour?["fsGrowthForkPerfBytes"])
        XCTAssertNil(hour?["fsTouchedForkPerfBytes"])
        let lines = ForkFileScan.recentLines(roots: roots, now: Date())
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[1].hasPrefix("5000 bytes"))
        XCTAssertTrue(lines[1].hasSuffix("support/whoop.sqlite-wal"))
        XCTAssertTrue(ForkFileScan.recentLines(roots: roots, now: Date().addingTimeInterval(3 * 86_400)).isEmpty)
    }

    func testRescoreRefreshCountersBookCPUSpentSinceTheStart() {
        let c = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        let now = date("2026-12-05T10:00:00Z")
        c.noteCPU(.rescoreRefreshEarlyMs, since: ForkEnergyCounters.cpuNowMillis() - 40, at: now)
        c.noteCPU(.rescoreRefreshFinalMs, since: ForkEnergyCounters.cpuNowMillis() - 70, at: now)
        let hour = c.snapshot()["2026-12-05 10"]
        XCTAssertGreaterThanOrEqual(hour?["rescoreRefreshEarlyMs"] ?? 0, 40)
        XCTAssertGreaterThanOrEqual(hour?["rescoreRefreshFinalMs"] ?? 0, 70)
        XCTAssertTrue(ForkEnergyCounters.format(hour ?? [:]).contains("rescoreRefreshFinalMs="))
    }

    func testScore2SubPhasesMapToTheirOwnCountersAndBookCPU() {
        typealias C = ForkEnergyCounters
        XCTAssertEqual(C.postLoopSubPhaseCounter("selfHeal"), .rescoreS2SelfHealMs)
        XCTAssertEqual(C.postLoopSubPhaseCounter("dayCycle"), .rescoreS2DayCycleMs)
        XCTAssertEqual(C.postLoopSubPhaseCounter("inputs"), .rescoreS2InputsMs)
        XCTAssertEqual(C.postLoopSubPhaseCounter("loop"), .rescoreS2LoopMs)
        let c = C(fileURL: nil, timeZone: utc)
        let now = date("2026-12-05T10:00:00Z")
        c.notePostLoopSubPhase("inputs", cpuSince: C.cpuNowMillis() - 25, at: now)
        c.notePostLoopSubPhase("inputs", cpuSince: C.cpuNowMillis() - 25, at: now)      // two groups accumulate
        XCTAssertGreaterThanOrEqual(c.snapshot()["2026-12-05 10"]?["rescoreS2InputsMs"] ?? 0, 50)
    }
}
