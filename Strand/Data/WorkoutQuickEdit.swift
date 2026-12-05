import Foundation
import WhoopProtocol
import WhoopStore

// MARK: - Quick edit of a saved workout: the row Save writes
//
// Pure logic behind `WorkoutQuickEditSheet`. It builds the replacement row through the same
// `WorkoutSource.buildManualRowFromSpan` + `preservingCaptured` path `ManualWorkoutSheet` uses, so name, icon
// and calculations follow from the saved row exactly as for a full edit. No clock of its own, no I/O.

enum WorkoutQuickEdit {

    /// The average HR the edited row carries: the stored value while the span is untouched, otherwise the mean
    /// over the new window (the stored value when no readings cover it).
    static func avgHr(row: WorkoutRow, start: Int, end: Int, samples: [HRSample]) -> Int? {
        guard start != row.startTs || end != row.endTs else { return row.avgHr }
        return DetectedWorkoutReview.stats(samples: samples, start: start, end: end)?.avgBpm ?? row.avgHr
    }

    /// The row to save with `replacing: row`, or nil when the span or sport cannot make a valid one (empty
    /// sport, end not after start, a span under a minute or over a day, an end in the future). The sport is
    /// stored as given (the English name or the "Activity" token).
    ///
    /// With the span untouched, distance, calories and the captured strain / zones / peak HR / steps of an
    /// existing session are carried over exactly. When the span MOVES and the new window holds at least two
    /// readings, the figures that described the old window are replaced instead of kept: average and peak HR come
    /// from the new window, and calories, Effort and zones are cleared so the rescore recomputes them from the
    /// strap's heart rate (it never lowers a stored calorie value, so a stale one would stay forever). Distance,
    /// notes and steps are kept. With fewer than two readings in the new window nothing is replaced: the stored
    /// values stay, as before.
    static func rebuilt(row: WorkoutRow, start: Date, end: Date, sport: String,
                        samples: [HRSample], now: Date = Date()) -> WorkoutRow? {
        let startSec = Int(start.timeIntervalSince1970), endSec = Int(end.timeIntervalSince1970)
        let moved = startSec != row.startTs || endSec != row.endTs
        let window = moved ? DetectedWorkoutReview.stats(samples: samples, start: startSec, end: endSec) : nil
        let avg = avgHr(row: row, start: startSec, end: endSec, samples: samples)
        guard let base = WorkoutSource.buildManualRowFromSpan(start: start, end: end, sport: sport, avgHr: avg,
                                                              energyKcal: window == nil ? row.energyKcal : nil,
                                                              distanceM: row.distanceM, now: now)
        else { return nil }
        let kept = WorkoutSource.preservingCaptured(base, from: row)
        guard let window else { return kept }
        return WorkoutRow(startTs: kept.startTs, endTs: kept.endTs, sport: kept.sport, source: kept.source,
                          durationS: kept.durationS, energyKcal: nil, avgHr: kept.avgHr, maxHr: window.maxBpm,
                          strain: nil, distanceM: kept.distanceM, zonesJSON: nil, notes: kept.notes,
                          steps: kept.steps)
    }
}
