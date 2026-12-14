import Foundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// fork: personal goals (G04). Pure helpers, no UI and no storage.

enum ForkGoals {

    /// UserDefaults keys of the three goals (Int, 0 = off). Pinned by a test: renaming one silently
    /// resets everybody's goal.
    enum Keys {
        static let steps = "noop.fork.goals.steps"
        static let zoneHighMinutes = "noop.fork.goals.zoneHighMin"
        static let strengthSessions = "noop.fork.goals.strengthSessions"
    }

    /// Input ceilings of the settings steppers. A week holds 10,080 minutes and nobody sits in zones 4-5
    /// for a fifth of it; these only stop a runaway stepper, they are not recommendations.
    enum Limits {
        static let steps = 100_000
        static let zoneHighMinutes = 1_500
        static let strengthSessions = 21
    }

    /// A goal with its current value. `goal` is always > 0: an off goal (0) has no progress at all.
    struct Progress: Equatable {
        let value: Double
        let goal: Int
        /// Bar fill, capped at 1; the card shows `value` itself so an overshoot stays readable.
        var fraction: Double { min(1, value / Double(goal)) }
        var isMet: Bool { value >= Double(goal) }
    }

    /// nil when the goal is off (0 or less), so the caller hides the row.
    static func progress(_ value: Double, goal: Int) -> Progress? {
        goal > 0 ? Progress(value: max(0, value), goal: goal) : nil
    }

    /// What the Liquid steps bar filled against before the goal existed.
    static let defaultStepsFillTarget = 10_000.0

    /// The step count the Liquid bar fills against: the goal while it is on (1...`Limits.steps`), else the 10,000 the bar
    /// always used. A stored value outside that range (the stepper cannot write one) counts as off.
    static func stepsFillTarget(goal: Int) -> Double {
        (1...Limits.steps).contains(goal) ? Double(goal) : defaultStepsFillTarget
    }

    /// Zones 4-5 minutes of the week against its goal, from the same `HRZoneMinutes.week` the zone card
    /// shows (so the two figures are one). `isMinimum` while a day of the week has no record yet: the total
    /// is then a lower bound, as that card says. nil while the week is not loaded or the goal is off.
    static func zoneHigh(week: HRZoneMinutes.WeekSummary?, goal: Int) -> (progress: Progress, isMinimum: Bool)? {
        guard let week, let progress = progress(week.totalHigh, goal: goal) else { return nil }
        return (progress, week.missingDays > 0)
    }

    /// Whether a stored sport label is a strength session (free-text labels from imports included).
    static func isStrength(sport: String) -> Bool {
        KnownWorkoutType.resolving(sport)?.isStrength == true
    }

    /// Strength sessions in the Monday-first week containing `dayKey`. Every workout counts, however many
    /// start on one day; days go through the same funnel as the Today summary, so a future workout is out.
    /// `rows` come from the repository already de-duplicated across sources.
    static func strengthSessions(rows: [WorkoutRow], weekContaining dayKey: String,
                                 now: Date, calendar: Calendar) -> Int {
        guard let monday = WeeklyDigestEngine.mondayOfWeek(containing: dayKey) else { return 0 }
        return (0..<7).reduce(0) { total, i in
            guard let date = CalendarMonthBuilder.pickerDate(forDayKey: WeeklyDigestEngine.addDays(monday, i),
                                                             calendar: calendar) else { return total }
            return total + TodayWorkoutSummary.workouts(rows, onDayOf: date, now: now, calendar: calendar)
                .filter { isStrength(sport: $0.sport) }.count
        }
    }

    /// The one steps precedence for every Today readout: the strap's own count, then Apple Health for the
    /// same day, then the on-device estimate. Each screen resolves its own tiers (they differ at the edges)
    /// and passes them in, so the order can only be defined here.
    static func steps(strap: Int?, imported: Int?, estimate: Double?) -> Double? {
        strap.map(Double.init) ?? imported.map(Double.init) ?? estimate
    }
}
