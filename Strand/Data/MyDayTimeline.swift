import Foundation
import WhoopStore

/// fork: G05, the ordered events behind the "My day" section of the Today workout card. Pure: the card hands over
/// the rows and the sleep span it already resolved, so every rule is testable without an app.
///
/// Workouts belong to the day they START on (the same set `TodayWorkoutSummary.workouts` returns, which the other Today
/// readouts also use), so a session running past midnight stays here and only carries `endsAfterDay`. A walk is a
/// workout row like any other.
enum MyDayTimeline {

    /// The raw value is the tie-break rank at an equal start: the sleep first.
    enum Kind: Int { case sleep = 0, workout = 1 }

    struct Event: Equatable {
        let kind: Kind
        let startTs: Int
        let endTs: Int
        /// nil for the sleep.
        let workout: WorkoutRow?
        /// The sleep began on the previous day.
        let startsBeforeDay: Bool
        /// The event ends on a later day than it starts on the shown one.
        let endsAfterDay: Bool
    }

    /// Ascending by start. Total order (start, kind, end, source, sport), so equal starts never depend on input order.
    static func events(workouts: [WorkoutRow], sleep: (start: Int, end: Int)?,
                       dayStart: Date, calendar: Calendar = .current) -> [Event] {
        let lo = Int(calendar.startOfDay(for: dayStart).timeIntervalSince1970)
        let hi = Int((calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: dayStart)) ?? dayStart)
            .timeIntervalSince1970)
        var out = workouts.map { w in
            Event(kind: .workout, startTs: w.startTs, endTs: max(w.endTs, w.startTs), workout: w,
                  startsBeforeDay: false, endsAfterDay: max(w.endTs, w.startTs) >= hi)
        }
        if let sleep, sleep.end > sleep.start {
            out.append(Event(kind: .sleep, startTs: sleep.start, endTs: sleep.end, workout: nil,
                             startsBeforeDay: sleep.start < lo, endsAfterDay: sleep.end >= hi))
        }
        return out.sorted { a, b in
            if a.startTs != b.startTs { return a.startTs < b.startTs }
            if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
            if a.endTs != b.endTs { return a.endTs < b.endTs }
            let (sa, sb) = (a.workout?.source ?? "", b.workout?.source ?? "")
            if sa != sb { return sa < sb }
            return (a.workout?.sport ?? "") < (b.workout?.sport ?? "")
        }
    }
}
