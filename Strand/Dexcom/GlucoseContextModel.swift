import Foundation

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
}
