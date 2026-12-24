import Foundation

// MonthlyReport.swift - fork: pure maths for the monthly report and the personal records.
//
// Pure, deterministic, DB-free, timezone-free (ISO "yyyy-MM-dd" strings in, values out). The app layer hands in
// day->value series it already holds; nothing is read, stored or filled in here. A metric with no value in a
// window is "no data", never zero. No Kotlin twin (fork-only, like CumulativeStress).

// MARK: - Metrics

/// The metrics the monthly report compares. Valence is shared with the PDF report where a twin exists.
public enum MonthlyMetric: String, CaseIterable, Sendable {
    case sleepHours, charge, effort, hrv, restingHr, steps, zoneHighMinutes

    /// true = higher is better, false = lower is better, nil = no verdict (neutral).
    public var higherIsBetter: Bool? {
        switch self {
        case .sleepHours: return ReportMetric.sleepHours.higherIsBetter
        case .charge:     return ReportMetric.recovery.higherIsBetter
        case .effort:     return ReportMetric.strain.higherIsBetter
        case .hrv:        return ReportMetric.hrv.higherIsBetter
        case .restingHr:  return ReportMetric.restingHr.higherIsBetter
        case .steps:      return true
        case .zoneHighMinutes: return nil
        }
    }

    /// Largest move (stored units) still read as "steady".
    public var steadyBand: Double {
        switch self {
        case .sleepHours: return 0.25
        case .charge, .effort, .hrv: return 3
        case .restingHr:  return 1
        case .steps:      return 500
        case .zoneHighMinutes: return 5
        }
    }
}

/// One workout, already de-duplicated across sources by the app. `day` is the local day it started on.
public struct MonthlyWorkout: Equatable, Sendable {
    public let day: String
    public let durationS: Double
    public let distanceM: Double?
    public let sport: String
    public init(day: String, durationS: Double, distanceM: Double?, sport: String) {
        self.day = day; self.durationS = durationS; self.distanceM = distanceM; self.sport = sport
    }
}

// MARK: - Window

public struct MonthWindow: Equatable, Sendable {
    public let year: Int
    public let month: Int
    public let start: String, end: String
    public let previousStart: String, previousEnd: String
    /// The month in progress: it ends yesterday and the previous month is cut to the same days.
    public let isPartial: Bool
    public let days: Int, previousDays: Int
}

// MARK: - Comparison

public struct PeriodStat: Equatable, Sendable {
    public let mean: Double
    /// Days carrying a value.
    public let n: Int
}

public enum MonthlyVerdict: Equatable, Sendable {
    case better, worse, steady
    /// A move on a metric with no good or bad direction.
    case neutral
    /// A side has too few days: the move is shown without a verdict.
    case rough
    /// One side has no value at all.
    case noData
}

public struct MonthlyMetricComparison: Equatable, Sendable {
    public let metric: MonthlyMetric
    public let current: PeriodStat?
    public let previous: PeriodStat?
    public let delta: Double?
    public let verdict: MonthlyVerdict
}

public struct WorkoutTotals: Equatable, Sendable {
    public let sessions: Int
    public let minutes: Double
    /// Distinct days with at least one workout.
    public let days: Int
}

public struct MonthlyReport: Equatable, Sendable {
    public let window: MonthWindow
    public let metrics: [MonthlyMetricComparison]
    public let workouts: WorkoutTotals
    public let previousWorkouts: WorkoutTotals
}

// MARK: - Records

public enum RecordKind: String, CaseIterable, Sendable {
    case hrv, restingHr, steps, longestWorkout, longestDistance, chargeStreak, workoutStreak
}

public struct RecordValue: Equatable, Sendable {
    /// ms, bpm, steps, seconds, metres, or days for a streak.
    public let value: Double
    /// The day it happened (a streak: its first day).
    public let day: String
    /// A streak's last day.
    public let endDay: String?
    public let sport: String?
}

public enum RecordResult: Equatable, Sendable {
    case record(RecordValue)
    /// History too short to call anything a record: `have` qualifying days (or sessions) of `needed`.
    case tooShort(have: Int, needed: Int)
}

public struct PersonalRecord: Equatable, Sendable {
    public let kind: RecordKind
    public let result: RecordResult
}

public struct PersonalRecords: Equatable, Sendable {
    /// Earliest day any input carries: records are "since" this day, not all-time.
    public let since: String?
    public let items: [PersonalRecord]
}

// MARK: - Engine

public enum MonthlyReportEngine {

    /// Every threshold in one place.
    public enum Limits {
        public static let minDaysForVerdict = 7
        public static let minQualifyingDays = 30
        public static let minQualifyingSessions = 5
        public static let minNightSleepMin = 180.0
        public static let hrvRange = 5.0...300.0
        public static let restingHrRange = 30.0...120.0
        public static let stepsRange = 1.0...100_000.0
        public static let maxWorkoutS = 6.0 * 3600
        public static let maxDistanceM = 300_000.0
        public static let maxSpeedKmh = 60.0
    }

    // MARK: Windows

    private static func key(_ y: Int, _ m: Int, _ d: Int) -> String {
        String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// Month to open on: the current one, or the previous one on the 1st (no complete day yet).
    public static func defaultMonth(today: String) -> (year: Int, month: Int)? {
        guard let (y, m, d) = RangeReportEngine.parseYMD(today) else { return nil }
        guard d == 1 else { return (y, m) }
        return m == 1 ? (y - 1, 12) : (y, m - 1)
    }

    /// The window for `year`/`month`, or nil for a future month or the current month before any day is complete.
    public static func window(year: Int, month: Int, today: String) -> MonthWindow? {
        guard (1...12).contains(month), let (ty, tm, _) = RangeReportEngine.parseYMD(today) else { return nil }
        let start = key(year, month, 1)
        let sel = year * 12 + month, cur = ty * 12 + tm
        let end: String
        let partial: Bool
        if sel > cur { return nil }
        if sel == cur {
            end = WeeklyDigestEngine.addDays(today, -1)
            partial = true
            guard end >= start else { return nil }
        } else {
            end = key(year, month, RangeReportEngine.daysInMonth(year, month))
            partial = false
        }
        let days = RangeReportEngine.dayCount(start: start, end: end)
        let (py, pm) = month == 1 ? (year - 1, 12) : (year, month - 1)
        let prevLen = RangeReportEngine.daysInMonth(py, pm)
        let prevDays = partial ? Swift.min(days, prevLen) : prevLen
        return MonthWindow(year: year, month: month, start: start, end: end,
                           previousStart: key(py, pm, 1), previousEnd: key(py, pm, prevDays),
                           isPartial: partial, days: days, previousDays: prevDays)
    }

    // MARK: Comparison

    public static func build(series: [MonthlyMetric: [String: Double]],
                             workouts: [MonthlyWorkout], window w: MonthWindow) -> MonthlyReport {
        let metrics = MonthlyMetric.allCases.map { m -> MonthlyMetricComparison in
            let s = series[m] ?? [:]
            let cur = stat(s, w.start, w.end), prev = stat(s, w.previousStart, w.previousEnd)
            guard let c = cur, let p = prev else {
                return MonthlyMetricComparison(metric: m, current: cur, previous: prev,
                                               delta: nil, verdict: .noData)
            }
            let delta = c.mean - p.mean
            return MonthlyMetricComparison(metric: m, current: c, previous: p, delta: delta,
                                           verdict: verdict(m, delta: delta, c.n, p.n))
        }
        return MonthlyReport(window: w, metrics: metrics,
                             workouts: totals(workouts, w.start, w.end),
                             previousWorkouts: totals(workouts, w.previousStart, w.previousEnd))
    }

    static func verdict(_ m: MonthlyMetric, delta: Double, _ nCur: Int, _ nPrev: Int) -> MonthlyVerdict {
        if Swift.min(nCur, nPrev) < Limits.minDaysForVerdict { return .rough }
        guard let higher = m.higherIsBetter else { return .neutral }
        if abs(delta) <= m.steadyBand { return .steady }
        return (delta > 0) == higher ? .better : .worse
    }

    private static func stat(_ s: [String: Double], _ a: String, _ b: String) -> PeriodStat? {
        let v = s.filter { $0.key >= a && $0.key <= b }.map(\.value)
        return v.isEmpty ? nil : PeriodStat(mean: RangeReportEngine.mean(v), n: v.count)
    }

    private static func totals(_ ws: [MonthlyWorkout], _ a: String, _ b: String) -> WorkoutTotals {
        let inRange = ws.filter { $0.day >= a && $0.day <= b }
        return WorkoutTotals(sessions: inRange.count, minutes: inRange.reduce(0) { $0 + $1.durationS } / 60,
                             days: Set(inRange.map(\.day)).count)
    }

    // MARK: Records

    /// Records over the whole history handed in. No outlier rejection (it would delete the extremes being
    /// looked for): only plausibility limits and, for HRV / resting HR, a minimum night of sleep.
    /// Ties go to the earliest day.
    public static func records(series: [MonthlyMetric: [String: Double]],
                               workouts: [MonthlyWorkout], today: String) -> PersonalRecords {
        let sleep = series[.sleepHours] ?? [:]
        func night(_ m: MonthlyMetric, _ range: ClosedRange<Double>) -> [String: Double] {
            (series[m] ?? [:]).filter {
                range.contains($0.value) && (sleep[$0.key] ?? 0) * 60 >= Limits.minNightSleepMin
            }
        }
        let steps = (series[.steps] ?? [:]).filter { Limits.stepsRange.contains($0.value) && $0.key < today }
        let longWorkouts = workouts.filter { $0.durationS > 0 && $0.durationS <= Limits.maxWorkoutS }
        let withDistance = longWorkouts.filter {
            guard let d = $0.distanceM, d > 0, d <= Limits.maxDistanceM else { return false }
            return d / $0.durationS * 3.6 <= Limits.maxSpeedKmh
        }
        let charge = Set((series[.charge] ?? [:]).keys)
        let workoutDays = Set(workouts.map(\.day))

        func best(_ m: [String: Double], max: Bool, needed: Int) -> RecordResult {
            guard m.count >= needed else { return .tooShort(have: m.count, needed: needed) }
            var top: (day: String, v: Double)?
            for (d, v) in m.sorted(by: { $0.key < $1.key }) where top == nil || (max ? v > top!.v : v < top!.v) {
                top = (d, v)
            }
            return .record(RecordValue(value: top!.v, day: top!.day, endDay: nil, sport: nil))
        }
        func bestWorkout(_ ws: [MonthlyWorkout], _ f: (MonthlyWorkout) -> Double) -> RecordResult {
            let n = Limits.minQualifyingSessions
            guard ws.count >= n else { return .tooShort(have: ws.count, needed: n) }
            var top: MonthlyWorkout?
            for w in ws.sorted(by: { $0.day < $1.day }) where top == nil || f(w) > f(top!) { top = w }
            return .record(RecordValue(value: f(top!), day: top!.day, endDay: nil, sport: top!.sport))
        }
        func streak(_ days: Set<String>, needed: Int, have: Int) -> RecordResult {
            guard have >= needed, let r = longestRun(days) else { return .tooShort(have: have, needed: needed) }
            return .record(RecordValue(value: Double(r.length), day: r.start, endDay: r.end, sport: nil))
        }

        let d = Limits.minQualifyingDays
        let allDays = series.values.flatMap(\.keys) + workouts.map(\.day)
        return PersonalRecords(since: allDays.min(), items: [
            PersonalRecord(kind: .hrv, result: best(night(.hrv, Limits.hrvRange), max: true, needed: d)),
            PersonalRecord(kind: .restingHr, result: best(night(.restingHr, Limits.restingHrRange), max: false, needed: d)),
            PersonalRecord(kind: .steps, result: best(steps, max: true, needed: d)),
            PersonalRecord(kind: .longestWorkout, result: bestWorkout(longWorkouts) { $0.durationS }),
            PersonalRecord(kind: .longestDistance, result: bestWorkout(withDistance) { $0.distanceM ?? 0 }),
            PersonalRecord(kind: .chargeStreak, result: streak(charge, needed: d, have: charge.count)),
            PersonalRecord(kind: .workoutStreak,
                           result: streak(workoutDays, needed: Limits.minQualifyingSessions, have: workouts.count)),
        ])
    }

    /// Longest run of consecutive civil days, with its first and last day. Ties go to the earliest run.
    public static func longestRun(_ days: Set<String>) -> (length: Int, start: String, end: String)? {
        var byEpoch: [Int: String] = [:]
        for d in days { if let e = Baselines.isoEpochDay(d) { byEpoch[e] = d } }
        var best: (length: Int, start: String, end: String)?
        for e in byEpoch.keys.sorted() where byEpoch[e - 1] == nil {
            var len = 1
            while byEpoch[e + len] != nil { len += 1 }
            if best == nil || len > best!.length { best = (len, byEpoch[e]!, byEpoch[e + len - 1]!) }
        }
        return best
    }
}
