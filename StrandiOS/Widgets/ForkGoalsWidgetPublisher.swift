#if os(iOS)
import Foundation
import OSLog
import StrandAnalytics
import WidgetKit

/// Writes the `ForkGoalsWidgetSnapshot` the Goals widget reads (G04b), and reloads ONLY that widget.
///
/// No queries and no scoring here: the Today goals card hands over the figures it already shows (so the two
/// cannot disagree) and Settings hands over nothing but a goal change. A figure that is not passed keeps its
/// stored value. The write and the reload happen only when something the widget renders changed.
@MainActor
enum ForkGoalsWidgetPublisher {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "noop", category: "ForkGoalsWidget")

    /// - Parameters: each figure is nil when the caller does not have it; the previous one is kept.
    static func publish(steps: Double? = nil, week: HRZoneMinutes.WeekSummary? = nil, strengthCount: Int? = nil) {
        let now = Date()
        let calendar = Calendar.current
        let defaults = UserDefaults.standard
        let previous = ForkGoalsWidgetSnapshot.load()
        var next = previous ?? ForkGoalsWidgetSnapshot()

        let stepsGoal = defaults.integer(forKey: ForkGoals.Keys.steps)
        let zoneGoal = defaults.integer(forKey: ForkGoals.Keys.zoneHighMinutes)
        let strengthGoal = defaults.integer(forKey: ForkGoals.Keys.strengthSessions)

        next.title = String(localized: "Goals", table: "Fork")
        next.steps.goal = stepsGoal
        next.steps.label = String(localized: "Steps today", table: "Fork")
        next.steps.goalText = grouped(stepsGoal)
        next.zone.goal = zoneGoal
        next.zone.label = String(localized: "Zones 4-5 this week", table: "Fork")
        next.zone.goalText = ZoneMinutesWeek.minutesLabel(Double(zoneGoal))
        next.strength.goal = strengthGoal
        next.strength.label = String(localized: "Strength sessions this week", table: "Fork")
        next.strength.goalText = "\(strengthGoal)"

        if let steps {
            next.steps.scope = WidgetSnapshot.localDayNumber(now, calendar: calendar)
            next.steps.value = steps
            next.steps.valueText = grouped(Int(steps))
        }
        let weekScope = ForkGoalsWidgetSnapshot.weekStart(now: now, calendar: calendar)
        if let week {
            next.zone.scope = weekScope
            next.zone.value = week.totalHigh
            next.zone.valueText = ZoneMinutesWeek.minutesLabel(week.totalHigh)
            next.zoneNote = week.missingDays > 0
                ? String(localized: "\(week.missingDays) days without data yet", table: "Fork") : nil
        }
        if let strengthCount {
            next.strength.scope = weekScope
            next.strength.value = Double(strengthCount)
            next.strength.valueText = "\(strengthCount)"
        }

        if let previous, previous.contentEquals(next) { return }
        next.publishedAt = now
        guard next.save() else {
            log.error("goals widget snapshot not saved (App Group unavailable or encode failed)")
            return
        }
        WidgetCenter.shared.reloadTimelines(ofKind: ForkGoalsWidgetSnapshot.kind)
    }

    /// Same digit grouping as the Steps and goals cards.
    private static func grouped(_ n: Int) -> String {
        ForkFormatters.decimalFormatter(maxFractionDigits: 0).string(from: NSNumber(value: n)) ?? "\(n)"
    }
}
#endif
