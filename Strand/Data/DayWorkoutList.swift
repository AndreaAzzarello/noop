import Foundation
import WhoopStore

// MARK: - Day workout list: pure model
//
// What the calendar's day sheet lists under the scores: the day's workouts, oldest first, each with its sport and
// duration. No SwiftUI, no repository, no clock of its own, so `DayWorkoutListTests` pins the rules without a strap.
// The day rule is `TodayWorkoutSummary.workouts` (a workout belongs to the day it starts on), not a second one.

enum DayWorkoutList {

    /// The workouts that started on the calendar day of `day` and not after `now`, oldest first. Ties break on end
    /// time and sport, so the order is total and a re-read never reshuffles the rows.
    static func rows(_ rows: [WorkoutRow], onDayOf day: Date, now: Date, calendar: Calendar) -> [WorkoutRow] {
        TodayWorkoutSummary.workouts(rows, onDayOf: day, now: now, calendar: calendar)
            .sorted { ($0.startTs, $0.endTs, $0.sport) < ($1.startTs, $1.endTs, $1.sport) }
    }

    /// The `days` argument of `Repository.workoutRows` that reaches back to the start of `day`, with one day of margin.
    static func daysToRead(from day: Date, now: Date, calendar: Calendar) -> Int {
        let behind = now.timeIntervalSince(calendar.startOfDay(for: day))
        return max(Int((behind / 86_400).rounded(.up)), 0) + 1
    }

    /// Whole minutes from the stored duration, else from the start-to-end span; 0 when neither says.
    static func minutes(_ row: WorkoutRow) -> Int {
        let stored = row.durationS.flatMap { $0.isFinite ? $0 : nil }
        let seconds = stored ?? Double(max(row.endTs - row.startTs, 0))
        return Int((seconds / 60).rounded())
    }
}
