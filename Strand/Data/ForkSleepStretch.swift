import Foundation
import StrandDesign

/// fork: the longest run of sleep with no awakening, from a night's recorded stage timeline.
///
/// Our own measure, not a clinical one: ANY recorded awake interval ends the run, however short (the chart may
/// smooth the shortest ones away). Cycles are deliberately not counted: the stages are estimates and the stager
/// already assumes a cycle shape, so a count would partly measure that assumption.
// ponytail: no cycle count, and a hole in the timeline adds nothing but does not end the run either.
enum ForkSleepStretch {
    static func longestMinutes(_ intervals: [SleepInterval]) -> Double? {
        var best = 0.0, run = 0.0
        for iv in intervals.sorted(by: { $0.start < $1.start }) {
            // Durations are summed, so a hole in the timeline adds nothing to the run.
            run = iv.stage == .awake ? 0 : run + max(0, iv.end - iv.start)
            best = max(best, run)
        }
        return best > 0 ? best / 60 : nil
    }
}
