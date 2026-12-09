import Foundation
import os
import StrandAnalytics
import WhoopProtocol
import WhoopStore

// IntelligenceEngine+ZoneMinutes.swift — fork-only (G01). Daily minutes in the five %HRmax zones, stored
// per day in metricSeries so the weekly card can read ~35 days while a scoring pass only rescans 21.
//
// How it rides on the existing pass without a new job:
//  1. The scan loop already holds each freshly scored day's `dayHr` in memory. One line there hands its
//     zone minutes and row count to an `HRZoneDaySink`. A day reused from `dayScanCache` adds nothing: its
//     cache key covers the owner's HR over [from, to] ⊇ [dayMid, min(dayEnd, now)], so a day whose HR
//     changed is a cache miss and lands in the sink with the new count.
//  2. As the last step of `analyzeRecent` (awaited, off the main actor) `forkZoneFinish` reads the stored
//     records with ONE query, writes the sink's days that differ, then computes at most
//     `forkZoneBatchLimit` days the pass did not cover (first run, zone change, days skipped by the
//     `minHrSamples` gate). Being awaited, it is serialised with the next pass by the existing pass guard.

/// Collects (day, minutes, count) from the detached scan loop. One writer (the loop is a single
/// sequential task), drained once after `await …value`, which gives the happens-before; the lock exists so
/// the type is honestly Sendable, and is never contended.
final class HRZoneDaySink: Sendable {
    struct Entry: Sendable, Equatable {
        let day: String
        let minutes: [Double]
        let count: Int
    }

    private let lock = OSAllocatedUnfairLock<[Entry]>(initialState: [])

    func add(day: String, minutes: [Double], count: Int) {
        lock.withLock { $0.append(Entry(day: day, minutes: minutes, count: count)) }
    }

    func drain() -> [Entry] {
        lock.withLock { state in
            let out = state
            state = []
            return out
        }
    }
}

extension IntelligenceEngine {

    /// Days the weekly card needs (current week + 4 closed weeks + margin).
    static let forkZoneWindowDays = 35
    /// Days computed outside the scan loop per pass, so a first run completes over several passes.
    static let forkZoneBatchLimit = 7

    /// Persist this pass's zone minutes and backfill a bounded number of missing days. Off the main
    /// actor; the caller awaits it so it cannot overlap the next pass.
    func forkZoneFinish(store: WhoopStore, computedId: String, sink: HRZoneDaySink, zoneSet: HRZoneSet,
                        nowLocalMidnight: Int, now: Int, tzOffset: Int, devices: [PairedDevice],
                        activeId: String, registry: DeviceRegistryStore, fallbackDeviceId: String) async {
        let fresh = sink.drain()
        // `Task.detached` does not inherit the caller's cancellation, so forward it explicitly: when the
        // pass is cancelled (e.g. background time running out) the batch stops at its next day boundary,
        // keeps the days already computed, and the rest resumes on the next pass.
        let work = Task.detached(priority: .utility) {
            await Self.forkZoneFinishOffActor(
                store: store, computedId: computedId, fresh: fresh, zoneSet: zoneSet,
                nowLocalMidnight: nowLocalMidnight, now: now, tzOffset: tzOffset, devices: devices,
                activeId: activeId, registry: registry, fallbackDeviceId: fallbackDeviceId)
        }
        await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    nonisolated static func forkZoneFinishOffActor(
        store: WhoopStore, computedId: String, fresh: [HRZoneDaySink.Entry], zoneSet: HRZoneSet,
        nowLocalMidnight: Int, now: Int, tzOffset: Int, devices: [PairedDevice], activeId: String,
        registry: DeviceRegistryStore, fallbackDeviceId: String
    ) async {
        let fp = HRZoneMinutes.fingerprint(zoneSet)
        let window = (0..<forkZoneWindowDays).map {
            AnalyticsEngine.dayString(nowLocalMidnight - $0 * 86_400, offsetSec: tzOffset)
        }
        guard let newest = window.first, let oldest = window.last else { return }

        // ONE query for every stored fork_hrzone_* point in the window.
        let points = (try? await store.metricSeriesPrefix(
            deviceId: computedId, keyPrefix: HRZoneMinutes.seriesKeyPrefix, from: oldest, to: newest)) ?? []
        var valuesByDay: [String: [String: Double]] = [:]
        for p in points { valuesByDay[p.day, default: [:]][p.key] = p.value }
        var records = HRZoneMinutes.records(from: valuesByDay)

        var toWrite: [MetricPoint] = []
        func queue(day: String, minutes: [Double], count: Int) {
            for (k, v) in HRZoneMinutes.seriesValues(minutes: minutes, fingerprint: fp, sampleCount: count) {
                toWrite.append(MetricPoint(day: day, key: k, value: v))
            }
        }

        // Days the loop just scored: write only when the stored record is missing or differs (another
        // zone definition, or the source row count moved).
        let freshByDay = Dictionary(fresh.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        let changed = Set(HRZoneMinutes.daysToRefresh(
            window: Array(freshByDay.keys), records: records, currentFingerprint: fp,
            liveCounts: freshByDay.mapValues(\.count), limit: Int.max))
        for day in changed {
            if let e = freshByDay[day] { queue(day: day, minutes: e.minutes, count: e.count) }
        }
        // Loop days now count as valid, so they can never enter the backfill batch below.
        for (day, e) in freshByDay {
            records[day] = HRZoneMinutes.DayRecord(minutes: e.minutes, fingerprint: fp, sampleCount: e.count)
        }

        // Bounded backfill: days the loop did not cover. Same owner, same day bounds and same read as the
        // loop, so the stored count and minutes cannot depend on which path computed them.
        let batch = HRZoneMinutes.daysToRefresh(window: window, records: records, currentFingerprint: fp,
                                                limit: forkZoneBatchLimit)
        var paceMark = DispatchTime.now().uptimeNanoseconds
        for day in batch {
            if Task.isCancelled { break }
            guard let offset = window.firstIndex(of: day) else { continue }
            let dayStart = nowLocalMidnight - offset * 86_400
            let from = dayStart - StreamReadCap.lookbackSeconds
            let to = sleepReadWindowEnd(dayStart: dayStart, nowLocalMidnight: nowLocalMidnight, now: now)
            let owner = await resolveDayOwner(day: day, from: from, to: to, store: store, devices: devices,
                                              activeId: activeId, registry: registry,
                                              fallbackDeviceId: fallbackDeviceId)
            let dayMid = midnightLocal(dayStart, offsetSec: tzOffset)
            let dayEnd = dayMid + 86_400 - 1
            // A failed read is skipped, never stored as an empty day.
            guard let hr = try? await store.hrSamples(deviceId: owner, from: dayMid, to: dayEnd, limit: 200_000)
            else { continue }
            queue(day: day, minutes: HRZoneMinutes.dayMinutes(hr: hr, zoneSet: zoneSet), count: hr.count)
            await RescoreBackgroundScheduler.paceIfBackgrounded(since: &paceMark)
        }

        guard !toWrite.isEmpty else { return }
        _ = try? await store.upsertMetricSeries(toWrite, deviceId: computedId)
    }
}
