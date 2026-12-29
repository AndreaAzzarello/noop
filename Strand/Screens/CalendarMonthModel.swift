import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Calendar month model
//
// Pure, database-free half of the monthly Calendar screen. Everything here is a value computed from
// rows the Repository already published (`repo.days`) plus ONE Rest series read per data refresh, so
// the screen never queries per month or per cell and never writes or rescores anything.
//
// Day keys are the stored `yyyy-MM-dd` LOGICAL day keys. Month keys are generated once per month
// from integers, so the view never parses a date per cell.

/// Where the calendar legend is opened from; only its last line changes.
enum CalendarInfoContext {
    /// The Trends calendar: a tap opens the day's summary.
    case trends
    /// The Today day picker: a tap shows the day in Today.
    case today
}

/// The metric a calendar tab shows. `all` stacks the other three as concentric rings.
enum CalendarMetric: String, CaseIterable, Identifiable, Hashable {
    case all, charge, effort, rest

    var id: String { rawValue }
}

/// One day's three daily scores, each on the stored 0-100 axis, or nil when the day has none.
struct CalendarDayValues: Equatable, Hashable {
    var charge: Double?
    var effort: Double?
    var rest: Double?

    static let empty = CalendarDayValues()

    var isEmpty: Bool { charge == nil && effort == nil && rest == nil }

    /// The value one single-metric tab reads. `all` has no single value.
    func value(for metric: CalendarMetric) -> Double? {
        switch metric {
        case .all: return nil
        case .charge: return charge
        case .effort: return effort
        case .rest: return rest
        }
    }
}

/// A calendar month as plain integers. Comparable, so a month range is an ordinary `ClosedRange`.
struct CalendarYearMonth: Hashable, Comparable {
    let year: Int
    let month: Int

    init(year: Int, month: Int) {
        // Normalise an out-of-range month so arithmetic callers can pass month 0 or 13.
        let zeroBased = year * 12 + (month - 1)
        self.year = Int((Double(zeroBased) / 12).rounded(.down))
        self.month = zeroBased - self.year * 12 + 1
    }

    /// The month of a `yyyy-MM-dd` key, or nil when the key is not one.
    init?(dayKey: String) {
        let parts = dayKey.split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), (1...12).contains(m) else { return nil }
        self.init(year: y, month: m)
    }

    static func < (lhs: CalendarYearMonth, rhs: CalendarYearMonth) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }

    func adding(months: Int) -> CalendarYearMonth { CalendarYearMonth(year: year, month: month + months) }

    /// The `yyyy-MM-dd` key of `day` in this month.
    func dayKey(_ day: Int) -> String { String(format: "%04d-%02d-%02d", year, month, day) }
}

/// Every day that carries at least one value, keyed by day, plus the earliest such day.
struct CalendarIndex: Equatable {
    var byDay: [String: CalendarDayValues] = [:]
    var earliestDay: String?
    /// The `repo.refreshSeq` this index was built from; lets a month memo tell two indexes apart cheaply.
    var revision = 0

    static let empty = CalendarIndex()

    func values(for dayKey: String) -> CalendarDayValues { byDay[dayKey] ?? .empty }

    /// Builds the index from the merged daily rows (Charge, Effort) and the Rest series.
    static func build(days: [DailyMetric], rest: [(day: String, value: Double)], revision: Int = 0) -> CalendarIndex {
        build(rows: days.map { (day: $0.day, charge: $0.recovery, effort: $0.strain) }, rest: rest, revision: revision)
    }

    /// Same as `build(days:rest:)` over plain tuples, so tests need no `DailyMetric`.
    ///
    /// Rest is applied in series order, last value per day wins, the same overwrite `exploreSeries`
    /// uses when it merges its layers. A Rest point on a day with no daily row still gets an entry.
    /// Every value is clamped to 0...100; a non-finite value is treated as missing.
    static func build(rows: [(day: String, charge: Double?, effort: Double?)],
                      rest: [(day: String, value: Double)], revision: Int = 0) -> CalendarIndex {
        var byDay: [String: CalendarDayValues] = [:]
        byDay.reserveCapacity(rows.count)
        for row in rows {
            var v = byDay[row.day] ?? .empty
            if let c = clamp(row.charge) { v.charge = c }
            if let e = clamp(row.effort) { v.effort = e }
            byDay[row.day] = v
        }
        for point in rest {
            guard let r = clamp(point.value) else { continue }
            var v = byDay[point.day] ?? .empty
            v.rest = r
            byDay[point.day] = v
        }
        byDay = byDay.filter { !$0.value.isEmpty }
        return CalendarIndex(byDay: byDay, earliestDay: byDay.keys.min(), revision: revision)
    }

    static func clamp(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(max(value, 0), 100)
    }
}

/// One day of a rendered month.
struct CalendarCell: Equatable, Hashable, Identifiable {
    let dayKey: String
    let dayNumber: Int
    /// The day's values as the calendar shows them. Today's Effort is dropped because the day is still
    /// accumulating it (Today reads a live value instead), so no cell or sheet can show a partial ring.
    let values: CalendarDayValues
    let isToday: Bool
    let isFuture: Bool

    var id: String { dayKey }
}

/// One rendered month: its blanks before day 1 and one cell per day.
struct CalendarMonth: Equatable {
    let month: CalendarYearMonth
    let leadingBlanks: Int
    let cells: [CalendarCell]
}

enum CalendarMonthBuilder {

    /// A Gregorian calendar carrying the system's first weekday, the one every builder call uses.
    static func calendar(firstWeekday: Int = Calendar.current.firstWeekday,
                         timeZone: TimeZone = .current) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = firstWeekday
        cal.timeZone = timeZone
        return cal
    }

    /// Noon on `day` of `month`, in `calendar`'s zone. Noon keeps a DST shift from crossing midnight.
    static func date(_ month: CalendarYearMonth, day: Int, calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: month.year, month: month.month, day: day, hour: 12))
    }

    static func build(month: CalendarYearMonth, calendar: Calendar, index: CalendarIndex,
                      todayKey: String) -> CalendarMonth {
        guard let first = date(month, day: 1, calendar: calendar),
              let dayCount = calendar.range(of: .day, in: .month, for: first)?.count else {
            return CalendarMonth(month: month, leadingBlanks: 0, cells: [])
        }
        let weekday = calendar.component(.weekday, from: first)
        let blanks = (weekday - calendar.firstWeekday + 7) % 7
        let cells = (1...dayCount).map { day -> CalendarCell in
            let key = month.dayKey(day)
            let isToday = key == todayKey
            let isFuture = key > todayKey
            var values = isFuture ? .empty : index.values(for: key)
            if isToday { values.effort = nil }
            return CalendarCell(dayKey: key, dayNumber: day, values: values, isToday: isToday, isFuture: isFuture)
        }
        return CalendarMonth(month: month, leadingBlanks: blanks, cells: cells)
    }

    /// Very short weekday symbols, rotated so the calendar's first weekday leads.
    static func weekdaySymbols(calendar: Calendar, locale: Locale) -> [String] {
        var cal = calendar
        cal.locale = locale
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        guard symbols.count == 7 else { return symbols }
        let start = (calendar.firstWeekday - 1 + 7) % 7
        return Array(symbols[start...] + symbols[..<start])
    }

    /// Whether a tap on `cell` can select it: every day up to and including today.
    static func isSelectable(_ cell: CalendarCell) -> Bool { !cell.isFuture }

    /// Noon on the cell's day in `calendar`'s zone, the date the Today day picker binding takes.
    static func pickerDate(for cell: CalendarCell, calendar: Calendar) -> Date? {
        pickerDate(forDayKey: cell.dayKey, calendar: calendar)
    }

    /// Noon on the `yyyy-MM-dd` day, or nil when the key is not one.
    static func pickerDate(forDayKey key: String, calendar: Calendar) -> Date? {
        guard let month = CalendarYearMonth(dayKey: key), let day = Int(key.suffix(2)) else { return nil }
        return date(month, day: day, calendar: calendar)
    }

    /// Earliest to latest month the calendar can show: the month of the first day with data (or the
    /// current month when there is none) up to the current month. `including` widens the lower bound
    /// so a selected day older than the data is still reachable.
    static func monthRange(earliestDay: String?, todayKey: String,
                           including: CalendarYearMonth? = nil) -> ClosedRange<CalendarYearMonth> {
        let today = CalendarYearMonth(dayKey: todayKey) ?? CalendarYearMonth(year: 1970, month: 1)
        let earliest = earliestDay.flatMap(CalendarYearMonth.init(dayKey:)) ?? today
        return min(earliest, today, including ?? today)...today
    }

    /// The month `delta` away from `month`, or nil when that leaves `range`.
    static func step(month: CalendarYearMonth, by delta: Int, range: ClosedRange<CalendarYearMonth>) -> CalendarYearMonth? {
        let next = month.adding(months: delta)
        return range.contains(next) ? next : nil
    }

    /// The single VoiceOver label for a cell: its date, then the tab's value, or all three in `all`.
    ///
    /// `bundle` picks the language (tests pass an `.lproj` bundle); `locale` formats the date.
    static func accessibilityLabel(cell: CalendarCell, month: CalendarYearMonth, metric: CalendarMetric,
                                   calendar: Calendar, locale: Locale, effortScale: EffortScale,
                                   bundle: Bundle = .main) -> String {
        var parts: [String] = []
        if let d = date(month, day: cell.dayNumber, calendar: calendar) {
            var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar,
                                         timeZone: calendar.timeZone)
            style = style.weekday(.wide).day().month(.wide)
            parts.append(d.formatted(style))
        }
        let metrics: [CalendarMetric] = metric == .all ? [.charge, .effort, .rest] : [metric]
        var values: [String] = []
        for m in metrics {
            if let text = valuePhrase(m, cell: cell, effortScale: effortScale, bundle: bundle, locale: locale) { values.append(text) }
        }
        if values.isEmpty {
            values.append(String(localized: "No data", table: "Fork", bundle: bundle,
                                 comment: "Calendar: a day with no value for the selected metric."))
        }
        return (parts + values).joined(separator: ", ")
    }

    /// One metric's spoken value for a cell, or nil when the day has none.
    static func valuePhrase(_ metric: CalendarMetric, cell: CalendarCell, effortScale: EffortScale,
                            bundle: Bundle = .main, locale: Locale = AppLanguage.activeLocale) -> String? {
        switch metric {
        case .all:
            return nil
        case .charge:
            guard let v = cell.values.charge else { return nil }
            let n = Int(v.rounded())
            return String(localized: "Charge \(n) percent", table: "Fork", bundle: bundle,
                          comment: "Calendar VoiceOver: the day's Charge score.")
        case .rest:
            guard let v = cell.values.rest else { return nil }
            let n = Int(v.rounded())
            return String(localized: "Rest \(n) percent", table: "Fork", bundle: bundle,
                          comment: "Calendar VoiceOver: the day's Rest score.")
        case .effort:
            if cell.isToday {
                return String(localized: "Effort in progress", table: "Fork", bundle: bundle,
                              comment: "Calendar: today's Effort is still accumulating, so no ring is shown.")
            }
            guard let v = cell.values.effort else { return nil }
            let value = ForkText.localizedDecimal(UnitFormatter.effortDisplay(v, scale: effortScale), locale: locale)
            let max = UnitFormatter.effortScaleMax(effortScale)
            return String(localized: "Effort \(value) of \(max)", table: "Fork", bundle: bundle,
                          comment: "Calendar VoiceOver: the day's Effort on the user's scale, then the scale maximum.")
        }
    }

    /// A day's long title, "Monday 7 December 2026" in `locale`, or the raw key when it is not a day key.
    static func dayTitle(dayKey: String, calendar: Calendar, locale: Locale) -> String {
        guard let d = pickerDate(forDayKey: dayKey, calendar: calendar) else { return dayKey }
        let style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar,
                                     timeZone: calendar.timeZone)
        return d.formatted(style.weekday(.wide).day().month(.wide).year())
    }

    /// One metric's shown value: the percent for Charge and Rest, "n of max" for Effort on the user's
    /// scale, "Effort in progress" for today's Effort, and "No data" when the day has none.
    ///
    /// Shared by the Trends day summary and the Today day detail so both word a value the same way.
    static func valueText(_ metric: CalendarMetric, value: Double?, isToday: Bool, effortScale: EffortScale,
                          locale: Locale, bundle: Bundle = .main) -> String {
        if metric == .effort, isToday { return String(localized: "Effort in progress", table: "Fork", bundle: bundle) }
        guard let value else { return String(localized: "No data", table: "Fork", bundle: bundle) }
        switch metric {
        case .effort:
            let max = UnitFormatter.effortScaleMax(effortScale)
            return "\(ForkText.localizedDecimal(UnitFormatter.effortDisplay(value, scale: effortScale), locale: locale)) \(String(localized: "of \(max)", bundle: bundle))" // fork
        default:
            return (value / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
        }
    }

    /// A month's headline for the calendar: how many of its days carry a value for `metric`, and the mean
    /// of those values. Read from `index.byDay`, the same values the cells draw, so the line can never
    /// disagree with the grid. Today's Effort is left out (the cell drops it, the day is still adding to it).
    /// Under `all` there is no single value, so only the day count is given.
    static func summary(month: CalendarYearMonth, index: CalendarIndex, metric: CalendarMetric,
                        todayKey: String) -> CalendarMonthSummary {
        var days = 0
        var sum = 0.0
        // Day keys past the month's length (the 31st of a 30-day month) are simply absent from the index.
        for day in 1...31 {
            let key = month.dayKey(day)
            var values = index.values(for: key)
            if key == todayKey { values.effort = nil }
            if metric == .all {
                if !values.isEmpty { days += 1 }
            } else if let value = values.value(for: metric) {
                days += 1
                sum += value
            }
        }
        return CalendarMonthSummary(daysWithData: days,
                                    average: metric == .all || days == 0 ? nil : sum / Double(days))
    }

    /// The summary as one line: "Average 64% · 21 days with data" for a single metric, "21 days with data"
    /// under "All", and "No data this month" for an empty month. The average is worded by `valueText`, so
    /// Effort comes out on the user's own scale through `UnitFormatter`, never a hand conversion.
    static func summaryText(_ summary: CalendarMonthSummary, metric: CalendarMetric, effortScale: EffortScale,
                            locale: Locale, bundle: Bundle = .main) -> String {
        guard summary.daysWithData > 0 else {
            return String(localized: "No data this month", table: "Fork", bundle: bundle)
        }
        let count = summary.daysWithData
        let days = String(localized: "\(count) days with data", table: "Fork", bundle: bundle, locale: locale)
        guard let average = summary.average else { return days }
        let value = valueText(metric, value: average, isToday: false, effortScale: effortScale,
                              locale: locale, bundle: bundle)
        let averageLine = String(localized: "Average \(value)", table: "Fork", bundle: bundle, locale: locale)
        return "\(averageLine) · \(days)"
    }

    /// Fill fraction 0...1 of a metric's ring. Effort divides by `StrainScorer.maxStrain`.
    static func fraction(_ value: Double, metric: CalendarMetric) -> Double {
        let top = metric == .effort ? StrainScorer.maxStrain : 100
        return min(max(value / top, 0), 1)
    }
}

/// One month's day count and mean for the calendar header (see `CalendarMonthBuilder.summary`).
struct CalendarMonthSummary: Equatable {
    /// Days of the month with a value for the chosen metric (under "All": with any value).
    let daysWithData: Int
    /// Mean on the stored 0-100 axis of the chosen metric, or nil under "All" and for a month with no data.
    let average: Double?
}

/// What the Today day picker's detail shows for one day, resolved from values already in memory.
///
/// `values` is the SAME `CalendarDayValues` the grid cell draws (from `CalendarIndex.byDay`), so cell and
/// detail cannot disagree. Sleep and the workout count come from the day's `DailyMetric`.
struct CalendarDayDetailModel: Equatable {
    /// The score rows to draw, in ring order. All three under "All", else just the chosen metric.
    let metrics: [CalendarMetric]
    let values: CalendarDayValues
    let isToday: Bool
    /// Total sleep in minutes (`DailyMetric.totalSleepMin`), only under "All".
    let sleepMinutes: Double?
    /// Workouts counted for the day (`DailyMetric.exerciseCount`), only under "All" and only when above 0.
    let workoutCount: Int?
    /// True when "All" is chosen and the day has no score, sleep or workout to show.
    let isEmpty: Bool

    static func build(values: CalendarDayValues, daily: DailyMetric?, metric: CalendarMetric,
                      isToday: Bool) -> CalendarDayDetailModel {
        let showsAll = metric == .all
        // Same rule as the grid cell: today's Effort is still accumulating, so it is never shown as a value.
        var values = values
        if isToday { values.effort = nil }
        let sleep = showsAll ? daily?.totalSleepMin : nil
        let workouts = showsAll ? daily?.exerciseCount.flatMap { $0 > 0 ? $0 : nil } : nil
        // Today keeps its rows: Effort reads "in progress", which is information even with nothing else.
        let isEmpty = showsAll && !isToday && values.isEmpty && sleep == nil && workouts == nil
        return CalendarDayDetailModel(metrics: showsAll ? [.charge, .effort, .rest] : [metric],
                                      values: values, isToday: isToday, sleepMinutes: sleep,
                                      workoutCount: workouts, isEmpty: isEmpty)
    }

    /// Sleep as "7h 12m", the same wording as the Liquid Today sleep card.
    static func sleepText(minutes: Double) -> String {
        "\(Int(minutes) / 60)h \(Int(minutes) % 60)m"
    }
}
