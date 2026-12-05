import Foundation
import WhoopProtocol
import WhoopStore

// MARK: - Splitting one saved workout into two
//
// The correction tool for a session that really was two (a long day saved as one row, two bouts joined by a rest).
// Pure logic behind `WorkoutSplitSheet` and `Repository.splitWorkout`: no clock, no I/O.
//
// The two rows tile the original exactly: the first keeps the original natural key (startTs, sport) and ends at the
// cut, the second starts at the cut and ends where the original ended. Nothing is dropped from the stored rows
// except figures that no longer describe a part:
//  - average and peak heart rate come from each part's own readings (the original's when a part has fewer than two);
//  - calories and Effort are left empty when readings exist, so the existing rescore (`rescoreManualWorkouts`)
//    computes them for each part from the strap's heart rate; without readings the original's calories are shared
//    in proportion to duration and Effort stays empty;
//  - zones are not carried (they described the whole session);
//  - notes, distance and steps stay on the first part, which keeps the original key.

enum WorkoutSplit {

    /// The cut times allowed for `row`, or nil when it cannot be split (an imported row, or one too short to leave
    /// `WorkoutSource.minManualSpanSeconds` on both sides). Imported history is never rewritten.
    static func cutRange(for row: WorkoutRow) -> ClosedRange<Int>? {
        guard WorkoutMerge.isMergeable(row) else { return nil }
        let lo = row.startTs + WorkoutSource.minManualSpanSeconds
        let hi = row.endTs - WorkoutSource.minManualSpanSeconds
        return lo <= hi ? lo...hi : nil
    }

    /// The two rows `row` becomes when cut at `t` (unix seconds), or nil when `t` is outside `cutRange(for:)`.
    /// `samples` may cover more than the row; only readings inside each part count.
    static func split(row: WorkoutRow, at t: Int, samples: [HRSample]) -> (first: WorkoutRow, second: WorkoutRow)? {
        guard let range = cutRange(for: row), range.contains(t) else { return nil }
        // A legacy detected row carries the sport "detected", which is not a name a user can keep.
        let sport = WorkoutSource.classify(row.source) == .detected ? WorkoutSource.editableSport(row.sport) : row.sport
        let total = Double(row.endTs - row.startTs)

        func part(from: Int, to: Int, keepsDetails: Bool) -> WorkoutRow {
            let seconds = to - from
            // The reading exactly on the cut belongs to the second part only, so a peak right after the cut can
            // never leak into the first part's maximum.
            let lastReading = keepsDetails ? to - 1 : to
            let stats = DetectedWorkoutReview.stats(samples: samples, start: from, end: lastReading)
            return WorkoutRow(
                startTs: from, endTs: to, sport: sport, source: "manual",
                durationS: Double(seconds),
                energyKcal: stats == nil ? row.energyKcal.map { $0 * Double(seconds) / total } : nil,
                avgHr: stats?.avgBpm ?? row.avgHr,
                maxHr: stats?.maxBpm ?? row.maxHr,
                strain: nil,
                distanceM: keepsDetails ? row.distanceM : nil,
                zonesJSON: nil,
                notes: keepsDetails ? row.notes : nil,
                steps: keepsDetails ? row.steps : nil)
        }
        return (part(from: row.startTs, to: t, keepsDetails: true),
                part(from: t, to: row.endTs, keepsDetails: false))
    }
}
