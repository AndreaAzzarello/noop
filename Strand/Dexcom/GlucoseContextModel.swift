import Foundation
import StrandAnalytics
import WhoopStore

/// fork: the pure arithmetic behind the glucose context views (a workout, a night, the nightly trend). Cross-platform
/// so it is unit-tested on the macOS host. Nothing here reads a store, interpolates a missing reading or scores anything:
/// every figure is computed from real readings and always comes with the share of readings it stands on.
enum GlucoseContextModel {

    /// The G7 cadence. Coverage is measured against one reading every 5 minutes.
    static let cadenceSeconds = 300

    /// Share of the expected readings present in `from...to`, 0...100, whole percent. nil for an empty or reversed span.
    static func coveragePercent(count: Int, from: Date, to: Date) -> Int? {
        let seconds = to.timeIntervalSince(from)
        guard seconds > 0 else { return nil }
        let expected = max(1, seconds / Double(cadenceSeconds))
        return min(100, Int((Double(count) * 100 / expected).rounded()))
    }

    /// The readings with `from <= date <= to`, oldest first, one per instant.
    static func readings(_ all: [GlucoseReading], from: Date, to: Date) -> [GlucoseReading] {
        all.filter { $0.date >= from && $0.date <= to }.sorted { $0.date < $1.date }
    }

    // MARK: Workout

    /// An hour before the start and two hours after the end.
    static let workoutLeadSeconds = 3600
    static let workoutTailSeconds = 7200
    /// Readings needed in the hour before the start for a baseline.
    static let baselineMinimumReadings = 6
    /// Consecutive readings (about 15 minutes) that must sit near the baseline to count as back to it.
    static let returnRunLength = 3
    /// "Near the baseline": within this many mg/dL of it.
    static let returnToleranceMgdl = 15.0

    enum Recovery: Equatable {
        /// Back within the band, this many whole minutes after the workout ended.
        case returned(minutesAfterEnd: Int)
        /// Readings were continuous after the end and none held the band for the whole run.
        case notReturned
        /// Gaps after the end hide whether it returned.
        case missingData
        /// Fewer than `baselineMinimumReadings` readings in the hour before the start.
        case noBaseline
        /// The window ends now, before the two hours are over.
        case windowOpen
    }

    struct WorkoutAnalysis: Equatable {
        /// The window shown: an hour before the start to two hours after the end, stopped at now.
        let window: ClosedRange<Date>
        /// The window is cut at now, because two hours after the end have not passed.
        let windowIsOpen: Bool
        let readings: [GlucoseReading]
        /// nil when there are no readings.
        let coveragePercent: Int?
        let minimum: GlucoseReading?
        let maximum: GlucoseReading?
        let recovery: Recovery
        /// The median of the hour before the start, when there is a baseline.
        let baselineMgdl: Double?
    }

    /// The workout's window in absolute time. An overnight workout needs no day rollover: these are instants.
    static func workoutWindow(startTs: Int, endTs: Int, now: Date) -> (window: ClosedRange<Date>, isOpen: Bool)? {
        let start = Date(timeIntervalSince1970: Double(startTs - workoutLeadSeconds))
        let fullEnd = Date(timeIntervalSince1970: Double(endTs + workoutTailSeconds))
        guard fullEnd > start, now > start else { return nil }
        let end = min(fullEnd, now)
        return (start...end, now < fullEnd)
    }

    static func analyseWorkout(startTs: Int, endTs: Int, readings all: [GlucoseReading], now: Date) -> WorkoutAnalysis? {
        guard let (window, isOpen) = workoutWindow(startTs: startTs, endTs: endTs, now: now) else { return nil }
        let inWindow = readings(all, from: window.lowerBound, to: window.upperBound)
        let start = Date(timeIntervalSince1970: Double(startTs))
        let end = Date(timeIntervalSince1970: Double(endTs))
        let baselineReadings = inWindow.filter { $0.date >= window.lowerBound && $0.date < start }
        let baseline = baselineReadings.count >= baselineMinimumReadings ? median(baselineReadings.map { Double($0.mgdl) }) : nil
        let after = inWindow.filter { $0.date >= end }
        let recovery: Recovery
        if let baseline {
            recovery = returnToBaseline(after: after, end: end, windowEnd: window.upperBound, baseline: baseline, windowIsOpen: isOpen)
        } else {
            recovery = .noBaseline
        }
        return WorkoutAnalysis(window: window, windowIsOpen: isOpen, readings: inWindow,
                               coveragePercent: coveragePercent(count: inWindow.count, from: window.lowerBound, to: window.upperBound),
                               minimum: inWindow.min { $0.mgdl < $1.mgdl },
                               maximum: inWindow.max { $0.mgdl < $1.mgdl },
                               recovery: recovery, baselineMgdl: baseline)
    }

    /// The first reading after the end that starts a run of `returnRunLength` readings, no step longer than
    /// `GlucoseChartModel.gapSeconds`, all within `returnToleranceMgdl` of the baseline.
    static func returnToBaseline(after: [GlucoseReading], end: Date, windowEnd: Date, baseline: Double,
                                 windowIsOpen: Bool) -> Recovery {
        let step = TimeInterval(GlucoseChartModel.gapSeconds)
        if after.count >= returnRunLength {
            for i in 0...(after.count - returnRunLength) {
                let run = after[i..<(i + returnRunLength)]
                let continuous = zip(run, run.dropFirst()).allSatisfy { $1.date.timeIntervalSince($0.date) <= step }
                let near = run.allSatisfy { abs(Double($0.mgdl) - baseline) <= returnToleranceMgdl }
                if continuous && near {
                    let minutes = Int((after[i].date.timeIntervalSince(end) / 60).rounded())
                    return .returned(minutesAfterEnd: max(0, minutes))
                }
            }
        }
        if windowIsOpen { return .windowOpen }
        // Not found. It is only "not back" when the readings were continuous from the end to the end of the window;
        // a gap could be hiding the return.
        var previous = end
        var gap = false
        for r in after {
            if r.date.timeIntervalSince(previous) > step { gap = true }
            previous = r.date
        }
        if windowEnd.timeIntervalSince(previous) > step { gap = true }
        return gap ? .missingData : .notReturned
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mid = s.count / 2
        return s.count % 2 == 1 ? s[mid] : (s[mid - 1] + s[mid]) / 2
    }

    // MARK: Night

    /// Fewer readings than this in the span and no figure is shown: "not enough data".
    static let nightMinimumReadings = 12
    /// Below this share of the expected readings the night is flagged incomplete (the CGM consensus data-sufficiency threshold).
    static let nightCompleteCoveragePercent = 70

    struct NightStats: Equatable {
        /// Share of the readings inside the target range, 0...100, the same definition as `GlucoseChartModel.summary`.
        let inRangePercent: Int
        let minimum: GlucoseReading
        let maximum: GlucoseReading
        /// Coefficient of variation (population standard deviation over the mean), in percent. Unit-free, so identical in
        /// mg/dL and mmol/L, and independent of the mean level.
        let variabilityPercent: Double
    }

    struct NightAnalysis: Equatable {
        let span: ClosedRange<Date>
        let readingCount: Int
        let coveragePercent: Int
        /// nil below `nightMinimumReadings`.
        let stats: NightStats?
        /// Coverage under `nightCompleteCoveragePercent`.
        var isIncomplete: Bool { coveragePercent < nightCompleteCoveragePercent }
        /// A night that can feed a comparison: enough readings and not incomplete.
        var isUsableForComparison: Bool { stats != nil && !isIncomplete }
    }

    static func analyseNight(readings all: [GlucoseReading], startTs: Int, endTs: Int, targets: ClosedRange<Int>) -> NightAnalysis? {
        let from = Date(timeIntervalSince1970: Double(startTs)), to = Date(timeIntervalSince1970: Double(endTs))
        guard to > from else { return nil }
        let inSpan = readings(all, from: from, to: to)
        let coverage = coveragePercent(count: inSpan.count, from: from, to: to) ?? 0
        guard inSpan.count >= nightMinimumReadings,
              let lo = inSpan.min(by: { $0.mgdl < $1.mgdl }), let hi = inSpan.max(by: { $0.mgdl < $1.mgdl }),
              let cv = variabilityPercent(inSpan.map { Double($0.mgdl) }) else {
            return NightAnalysis(span: from...to, readingCount: inSpan.count, coveragePercent: coverage, stats: nil)
        }
        let inRange = inSpan.filter { targets.contains($0.mgdl) }.count
        let tir = Int((Double(inRange) * 100 / Double(inSpan.count)).rounded())
        return NightAnalysis(span: from...to, readingCount: inSpan.count, coveragePercent: coverage,
                             stats: NightStats(inRangePercent: tir, minimum: lo, maximum: hi, variabilityPercent: cv))
    }

    /// Population standard deviation over the mean, in percent. nil for fewer than two values or a mean that is not positive.
    static func variabilityPercent(_ values: [Double]) -> Double? {
        guard values.count >= 2 else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        guard mean > 0 else { return nil }
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return variance.squareRoot() / mean * 100
    }

    // MARK: Nightly variability vs next-day Recovery

    /// Pairs needed before any trend is stated. Under 14, a Pearson r below about 0.53 in size cannot be told from noise;
    /// 14 nights is also the CGM consensus minimum and two full weeks of work and rest.
    static let trendMinimumNights = 14
    /// Below this |r| the answer is "no clear trend".
    static let trendNeutralBand = 0.3

    /// One night, keyed by the day it ended: the day whose Recovery that morning carries.
    struct NightRecord: Equatable {
        let day: String
        let analysis: NightAnalysis
    }

    enum TrendDirection: Equatable {
        case none
        /// Higher variability goes with lower Recovery the next day.
        case lowerRecovery
        /// Higher variability goes with higher Recovery the next day.
        case higherRecovery
    }

    struct RecoveryTrend: Equatable {
        let nights: Int
        let r: Double
        let direction: TrendDirection
    }

    /// The nights in `sessions`, one per wake day: the main sleep of each day (the Sleep screen's pick) analysed against the
    /// readings. A night with no usable sleep span is left out.
    static func nightRecords(sessions: [CachedSleepSession], habitualMidsleepSec: Int?, readings: [GlucoseReading],
                             targets: ClosedRange<Int>, wakeDay: (Int) -> String) -> [NightRecord] {
        var byDay: [String: [CachedSleepSession]] = [:]
        for s in sessions { byDay[wakeDay(s.endTs), default: []].append(s) }
        var out: [NightRecord] = []
        // Sorted once; each night then reads only its own slice, so 90 nights do not scan 90 days of readings 90 times.
        let sorted = readings.sorted { $0.date < $1.date }
        for day in byDay.keys.sorted() {
            guard let span = SleepView.mainNightSpan(byDay[day] ?? [], habitualMidsleepSec: habitualMidsleepSec) else { continue }
            let from = Date(timeIntervalSince1970: Double(span.start)), to = Date(timeIntervalSince1970: Double(span.end))
            var lo = 0, hi = sorted.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if sorted[mid].date < from { lo = mid + 1 } else { hi = mid }
            }
            var end = lo
            while end < sorted.count && sorted[end].date <= to { end += 1 }
            guard let analysis = analyseNight(readings: Array(sorted[lo..<end]), startTs: span.start, endTs: span.end, targets: targets) else { continue }
            out.append(NightRecord(day: day, analysis: analysis))
        }
        return out
    }

    /// Variability of each night against the Recovery of the morning it ended on. Only nights usable for comparison and
    /// days that have a Recovery take part. nil under `trendMinimumNights` pairs, or when either series does not vary.
    static func recoveryTrend(nights: [NightRecord], recovery: [(day: String, value: Double)]) -> RecoveryTrend? {
        let x = nights.compactMap { n -> (day: String, value: Double)? in
            guard n.analysis.isUsableForComparison, let v = n.analysis.stats?.variabilityPercent else { return nil }
            return (n.day, v)
        }
        let pairs = CorrelationEngine.alignByDay(x, recovery)
        guard pairs.count >= trendMinimumNights, let c = CorrelationEngine.pearson(pairs) else { return nil }
        let direction: TrendDirection = abs(c.r) < trendNeutralBand ? .none : (c.r < 0 ? .lowerRecovery : .higherRecovery)
        return RecoveryTrend(nights: pairs.count, r: c.r, direction: direction)
    }
}
