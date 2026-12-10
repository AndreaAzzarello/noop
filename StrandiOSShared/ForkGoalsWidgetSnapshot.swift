import Foundation

// MARK: - Fork goals widget snapshot (G04b)
//
// What the "Goals" widget renders. The app writes it (the Today goals card with the values it already shows,
// Settings when a goal changes); the widget only reads it. Own App Group key, so `ForkWidgetSnapshot` and
// `WidgetSnapshot` stay untouched. Text arrives pre-formatted and pre-localised by the app: the extension
// sees neither `Fork.xcstrings` nor the app's number helpers.
//
// Nothing runs at midnight to tidy the App Group, so every row carries the scope it was measured in (the day
// number for steps, the Monday's day number for the week rows) and `rows` shows "—" for a stale scope
// instead of a number from yesterday or last week.

struct ForkGoalsWidgetSnapshot: Codable, Equatable {
    static let kind = "NOOPGoalsWidget"
    static let storageKey = "noop.fork.widget.goals"

    enum Kind: String, Codable { case steps, zone, strength }

    struct Item: Codable, Equatable {
        /// 0 = goal off: the row is not drawn.
        var goal = 0
        var label = ""
        var goalText = ""
        /// Day number (steps) or Monday's day number (week rows) `value` belongs to. 0 = never measured.
        var scope = 0
        var value: Double?
        var valueText: String?
    }

    /// One drawable row. `valueText == nil` means "no figure for the current day/week": draw "—".
    struct Row: Equatable {
        let kind: Kind
        let label: String
        let valueText: String?
        let goalText: String
        /// Bar fill, capped at 1 (same rule as `ForkGoals.Progress.fraction`).
        let fraction: Double
        let isMet: Bool
        /// Zones row only: days of the week without a record yet, so the total is a lower bound.
        let note: String?
    }

    /// When the app last wrote this. Not part of `contentEquals`.
    var publishedAt = Date.distantPast
    var title = ""
    var steps = Item()
    var zone = Item()
    var strength = Item()
    var zoneNote: String?

    // MARK: Persistence

    static func load(suiteName: String = WidgetSnapshot.suiteName) -> ForkGoalsWidgetSnapshot? {
        guard let defaults = UserDefaults(suiteName: suiteName),
              let data = defaults.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(ForkGoalsWidgetSnapshot.self, from: data)
    }

    /// - Returns: false when the App Group is unavailable or encoding failed (the caller only logs).
    @discardableResult
    func save(suiteName: String = WidgetSnapshot.suiteName) -> Bool {
        guard let defaults = UserDefaults(suiteName: suiteName),
              let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: ForkGoalsWidgetSnapshot.storageKey)
        return true
    }

    /// Whether `other` would render identically (everything but the write time).
    func contentEquals(_ other: ForkGoalsWidgetSnapshot) -> Bool {
        var a = self, b = other
        a.publishedAt = .distantPast
        b.publishedAt = .distantPast
        return a == b
    }

    // MARK: Resolved on read

    /// Day number of the Monday of the week containing `now`. Monday-first whatever the device locale, like
    /// the Today goals card and the zone card, so the three count the same week.
    static func weekStart(now: Date, calendar: Calendar = .current) -> Int {
        let startOfDay = calendar.startOfDay(for: now)
        let sinceMonday = (calendar.component(.weekday, from: now) + 5) % 7   // Mon 0 … Sun 6
        let monday = calendar.date(byAdding: .day, value: -sinceMonday, to: startOfDay) ?? startOfDay
        return WidgetSnapshot.localDayNumber(monday, calendar: calendar)
    }

    /// The rows to draw: only goals that are on, with "—" where the stored figure is from another day/week.
    func rows(now: Date, calendar: Calendar = .current) -> [Row] {
        let day = WidgetSnapshot.localDayNumber(now, calendar: calendar)
        let week = Self.weekStart(now: now, calendar: calendar)
        let entries: [(Kind, Item, Int)] = [(.steps, steps, day), (.zone, zone, week), (.strength, strength, week)]
        return entries.compactMap { kind, item, scope in
            guard item.goal > 0 else { return nil }
            let current = item.scope == scope
            let value = current ? item.value : nil
            return Row(kind: kind, label: item.label,
                       valueText: value == nil ? nil : item.valueText,
                       goalText: item.goalText,
                       fraction: value.map { min(1, max(0, $0) / Double(item.goal)) } ?? 0,
                       isMet: value.map { $0 >= Double(item.goal) } ?? false,
                       note: kind == .zone && current ? zoneNote : nil)
        }
    }

    /// First local midnight after `now`: the only instant the picture changes by itself (a Monday is one).
    static func nextMidnight(after now: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 0),
                          matchingPolicy: .nextTime) ?? now.addingTimeInterval(3_600)
    }
}
