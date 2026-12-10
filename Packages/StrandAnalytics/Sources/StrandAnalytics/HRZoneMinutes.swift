import Foundation
import WhoopProtocol

// HRZoneMinutes.swift — fork-only pure helpers for daily / weekly minutes in heart-rate zones.
//
// One zone definition for the whole app: the %HRmax `HRZoneSet` (`HRZones`, built by the app's
// `Profile.hrZoneSet`). Minutes are always produced by `HRZones.timeInZone`, the same function the
// workout detail uses, so a day total can never disagree with a workout total because of the model.
// The Edwards %HRR zones in `StrainScorer` stay an internal Effort weighting and are never shown.
//
// This file does no I/O: the engine persists the per-day values in `metricSeries` (see `seriesKeys`)
// and the Trends card feeds them back through `week(...)`. G29 (weekly activity score) and G04 (goals)
// are meant to read `WeekSummary` rather than recompute minutes.
//
// Kotlin twin: intentionally not implemented (iOS-only fork feature, no Android data involved).

public enum HRZoneMinutes {

    // MARK: - Persistence keys

    /// Every key this feature writes starts with this prefix, so generic metricSeries readers
    /// (e.g. the CSV sidecar) can recognise and skip them.
    public static let seriesKeyPrefix = "fork_hrzone_"
    /// Minutes in zone 1...5, in order.
    public static let minuteKeys: [String] = (1...5).map { "\(seriesKeyPrefix)m\($0)" }
    /// Fingerprint of the zone set the minutes were computed against.
    public static let fingerprintKey = "\(seriesKeyPrefix)fp"
    /// Count of the day's HR rows the minutes were computed from. A late strap sync that adds rows to an
    /// already-stored day changes the count of the next scan, which marks that day for a rewrite.
    public static let sampleCountKey = "\(seriesKeyPrefix)n"

    public static func isForkSeriesKey(_ key: String) -> Bool { key.hasPrefix(seriesKeyPrefix) }

    // MARK: - Day minutes

    /// Minutes in zones 1...5 for ONE calendar day of HR (callers pass the day slice, never the
    /// overnight window that spans two days). Always five values; all zero when there is no HR.
    public static func dayMinutes(hr: [HRSample], zoneSet: HRZoneSet) -> [Double] {
        guard !hr.isEmpty else { return [Double](repeating: 0, count: 5) }
        return HRZones.timeInZone(hr, zoneSet: zoneSet).seconds.map { $0 / 60.0 }
    }

    /// FNV-1a (32 bit) over the zone lower bounds and the top edge as IEEE bit patterns. Platform
    /// neutral and stable across launches (never `hashValue`). Changes when the max HR, the custom
    /// thresholds or the source change, so stored minutes computed under another definition are
    /// recognised as stale.
    public static func fingerprint(_ zoneSet: HRZoneSet) -> UInt32 {
        var h: UInt32 = 2166136261
        func mix(_ v: Double) {
            var bits = v.bitPattern
            for _ in 0..<8 {
                h ^= UInt32(bits & 0xFF)
                h = h &* 16777619
                bits >>= 8
            }
        }
        for z in zoneSet.zones { mix(z.lower) }
        mix(zoneSet.zones.last?.upper ?? 0)
        return h
    }

    // MARK: - Stored per-day record

    /// What the scoring pass stored for one day.
    public struct DayRecord: Equatable, Sendable {
        public let minutes: [Double]   // zones 1...5
        public let fingerprint: UInt32
        /// HR rows of the day's owner (`dayHr.count`) the minutes were computed from.
        public let sampleCount: Int
        public init(minutes: [Double], fingerprint: UInt32, sampleCount: Int = 0) {
            self.minutes = minutes
            self.fingerprint = fingerprint
            self.sampleCount = sampleCount
        }
    }

    /// Rebuild per-day records from raw metricSeries values (`day -> key -> value`). A day needs the
    /// fingerprint and all five minute keys, otherwise it is absent (not computed).
    public static func records(from valuesByDay: [String: [String: Double]]) -> [String: DayRecord] {
        var out: [String: DayRecord] = [:]
        for (day, kv) in valuesByDay {
            guard let fp = kv[fingerprintKey], fp >= 0, fp <= Double(UInt32.max) else { continue }
            var mins: [Double] = []
            for k in minuteKeys {
                guard let v = kv[k], v.isFinite, v >= 0 else { break }
                mins.append(v)
            }
            guard mins.count == 5, let n = kv[sampleCountKey], n.isFinite, n >= 0, n < 1e9 else { continue }
            out[day] = DayRecord(minutes: mins, fingerprint: UInt32(fp), sampleCount: Int(n))
        }
        return out
    }

    /// metricSeries values to persist for one computed day: five minute keys, the fingerprint and
    /// the source row count.
    public static func seriesValues(minutes: [Double], fingerprint: UInt32,
                                    sampleCount: Int) -> [(key: String, value: Double)] {
        var out: [(key: String, value: Double)] = []
        for (i, k) in minuteKeys.enumerated() {
            out.append((k, i < minutes.count ? minutes[i] : 0))
        }
        out.append((fingerprintKey, Double(fingerprint)))
        out.append((sampleCountKey, Double(sampleCount)))
        return out
    }

    // MARK: - Refresh selection

    /// Days of `window` (ISO yyyy-MM-dd, any order) whose stored minutes need recomputing, most recent
    /// first, capped at `limit` so a one-time backfill spreads over several passes. A day qualifies when
    /// it has no record, its record was computed under another zone definition, or `liveCounts` (row
    /// counts of days whose HR is already in memory, never a database query) differs from the count the
    /// record was computed from, i.e. HR landed late.
    public static func daysToRefresh(window: [String],
                                     records: [String: DayRecord],
                                     currentFingerprint: UInt32,
                                     liveCounts: [String: Int] = [:],
                                     limit: Int) -> [String] {
        guard limit > 0 else { return [] }
        let stale = window.filter { day in
            guard let r = records[day] else { return true }
            if r.fingerprint != currentFingerprint { return true }
            if let live = liveCounts[day], live != r.sampleCount { return true }
            return false
        }
        return Array(stale.sorted(by: >).prefix(limit))
    }

    // MARK: - Weekly summary

    /// Zones 1-3 and zones 4-5 group the five zones for display.
    public static func lowMinutes(_ zones: [Double]) -> Double { zones.prefix(3).reduce(0, +) }
    public static func highMinutes(_ zones: [Double]) -> Double { zones.dropFirst(3).prefix(2).reduce(0, +) }

    /// Minutes in zone 3 that equal 100 activity points; zones 4-5 count double (the WHO 150 moderate /
    /// 75 vigorous minutes a week guideline). Zones 1-2 score nothing. A transparent guide, not a
    /// measurement, and unrelated to any vendor's proprietary score.
    public static let activityPointsFullMinutes = 150.0

    /// Activity points for the given zone minutes (zones 1...5), linear and uncapped, so the points of a
    /// week are the sum of its days and N sessions in one day all count.
    public static func activityPoints(_ zones: [Double]) -> Double {
        let weighted = (zones.count > 2 ? zones[2] : 0) + 2 * highMinutes(zones)
        return weighted / activityPointsFullMinutes * 100
    }

    public enum DayState: Equatable, Sendable {
        /// After `today`: nothing to show yet.
        case future
        /// No usable record (never computed, or computed under another zone definition). Shown as
        /// "no data", never as zero.
        case notComputed
        /// Computed. All zeros is a real answer (no HR, or never above zone 1).
        case computed(zones: [Double])
    }

    public struct DayEntry: Equatable, Sendable {
        public let day: String
        public let state: DayState
        public var zones: [Double] {
            if case .computed(let z) = state { return z }
            return [0, 0, 0, 0, 0]
        }
        public var low: Double { HRZoneMinutes.lowMinutes(zones) }
        public var high: Double { HRZoneMinutes.highMinutes(zones) }
        public var hasData: Bool { if case .computed = state { return true } else { return false } }
    }

    public struct WeekSummary: Equatable, Sendable {
        /// Monday of the week (ISO yyyy-MM-dd).
        public let weekStart: String
        /// Monday ... Sunday.
        public let days: [DayEntry]
        public let isCurrentWeek: Bool
        /// Totals over the computed days of this week.
        public let totalLow: Double
        public let totalHigh: Double
        /// Average of the up-to-4 closed weeks before this one that are complete (all 7 days
        /// computed, some zone time). nil when none qualifies.
        public let averageLow: Double?
        public let averageHigh: Double?
        /// How many weeks the averages are over (0...4).
        public let averageWeeks: Int
        /// Days of THIS week still missing a record (not future).
        public var missingDays: Int { days.filter { $0.state == .notComputed }.count }
        /// Activity points over the computed days (G29). Days without a record add nothing, so with
        /// `missingDays > 0` this is a lower bound, never an average.
        public var activityPoints: Double {
            days.reduce(0) { $0 + ($1.hasData ? HRZoneMinutes.activityPoints($1.zones) : 0) }
        }
    }

    /// Minutes for the Monday-first week containing `day`, with the 4-closed-week average.
    /// `today` is the local "today" key; days after it are `.future`.
    public static func week(containing day: String,
                            records: [String: DayRecord],
                            currentFingerprint: UInt32,
                            today: String) -> WeekSummary? {
        guard let monday = WeeklyDigestEngine.mondayOfWeek(containing: day) else { return nil }
        let entries = weekEntries(monday: monday, records: records, fp: currentFingerprint, today: today)
        let computed = entries.filter { $0.hasData }
        let thisMonday = WeeklyDigestEngine.mondayOfWeek(containing: today)

        var avgLows: [Double] = []
        var avgHighs: [Double] = []
        for back in 1...4 {
            let m = WeeklyDigestEngine.addDays(monday, -7 * back)
            // Only closed weeks (strictly before the current calendar week).
            if let t = thisMonday, m >= t { continue }
            let e = weekEntries(monday: m, records: records, fp: currentFingerprint, today: today)
            guard e.allSatisfy({ $0.hasData }) else { continue }
            let total = e.reduce(0.0) { $0 + $1.zones.reduce(0, +) }
            guard total > 0 else { continue }
            avgLows.append(e.reduce(0.0) { $0 + $1.low })
            avgHighs.append(e.reduce(0.0) { $0 + $1.high })
        }
        let n = avgLows.count
        return WeekSummary(
            weekStart: monday,
            days: entries,
            isCurrentWeek: monday == thisMonday,
            totalLow: computed.reduce(0) { $0 + $1.low },
            totalHigh: computed.reduce(0) { $0 + $1.high },
            averageLow: n > 0 ? avgLows.reduce(0, +) / Double(n) : nil,
            averageHigh: n > 0 ? avgHighs.reduce(0, +) / Double(n) : nil,
            averageWeeks: n)
    }

    static func weekEntries(monday: String, records: [String: DayRecord],
                            fp: UInt32, today: String) -> [DayEntry] {
        (0..<7).map { i in
            let d = WeeklyDigestEngine.addDays(monday, i)
            if d > today { return DayEntry(day: d, state: .future) }
            if let r = records[d], r.fingerprint == fp { return DayEntry(day: d, state: .computed(zones: r.minutes)) }
            return DayEntry(day: d, state: .notComputed)
        }
    }
}
