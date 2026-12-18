import Foundation
import StrandDesign
import WhoopStore

// MARK: - Stress calendar: pure model
//
// fork: the database-free half of the Stress calendar. The month grid itself is `CalendarMonthBuilder`
// (shared with the Trends calendar); this file only adds the daily stress score per day and the rules
// that colour and word it. Stress is the SAME daily score StressView charts (`StressModel.fullTrend`),
// so the two screens cannot disagree. Read-only, nothing persisted.

/// The two chips of the Stress calendar.
enum StressCalendarTab: String, CaseIterable, Identifiable, Hashable {
    case stress, all

    var id: String { rawValue }
}

/// Daily stress score (0-3) per `yyyy-MM-dd` day key.
struct StressCalendarIndex: Equatable {
    var byDay: [String: Double] = [:]
    /// The `repo.refreshSeq` this index was built from.
    var revision = 0

    static let empty = StressCalendarIndex()

    /// `StressModel.fullTrend` carries UTC-midnight dates (its parser is UTC), so the key is read back in
    /// UTC too; the device's zone would shift the day west of Greenwich.
    static func build(trend: [TrendPoint], revision: Int = 0) -> StressCalendarIndex {
        var byDay: [String: Double] = [:]
        byDay.reserveCapacity(trend.count)
        for point in trend where point.value.isFinite {
            byDay[dayKey(utc: point.date)] = min(max(point.value, 0), StressTrace.domainMax)
        }
        return StressCalendarIndex(byDay: byDay, revision: revision)
    }

    static func dayKey(utc date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

extension TabRoute {
    /// What Today's Stress card opens: the calendar on iOS, `StressView` where there is no calendar (macOS).
    static var stressCard: TabRoute {
        #if os(iOS)
        return .stressCalendar
        #else
        return .stress
        #endif
    }
}

enum StressCalendarModel {

    /// Monday-first, as the Stress calendar's weekday header (L M M G V S D) requires.
    static func calendar(timeZone: TimeZone = .current) -> Calendar {
        CalendarMonthBuilder.calendar(firstWeekday: 2, timeZone: timeZone)
    }

    /// The level of a daily score; the one classifier StressView uses.
    static func level(_ score: Double) -> StressBand { StressBand(score: score) }

    /// A day's stress, or nil for a future day or one without a score.
    static func stress(on cell: CalendarCell, index: StressCalendarIndex) -> Double? {
        cell.isFuture ? nil : index.byDay[cell.dayKey]
    }

    static func levelName(_ band: StressBand, bundle: Bundle = .main) -> String {
        switch band {
        case .low: return String(localized: "Low", table: "Fork", bundle: bundle)
        case .medium: return String(localized: "Medium", table: "Fork", bundle: bundle)
        case .high: return String(localized: "High", table: "Fork", bundle: bundle)
        }
    }

    /// "Stress medium 1.4", the phrase one VoiceOver label and the detail card share.
    static func stressPhrase(_ score: Double, bundle: Bundle = .main) -> String {
        let name = levelName(level(score), bundle: bundle)
        let value = StressTrace.formatLevel(score)
        return String(localized: "Stress \(name) \(value)", table: "Fork", bundle: bundle,
                      comment: "Stress calendar VoiceOver: the day's stress level, then its 0-3 score.")
    }

    /// Rest and Charge are the app's own names for sleep and recovery; the phrases are the Calendar's existing ones.
    static func percentPhrase(rest value: Double, bundle: Bundle = .main) -> String {
        String(localized: "Rest \(Int(value.rounded())) percent", table: "Fork", bundle: bundle)
    }

    static func percentPhrase(charge value: Double, bundle: Bundle = .main) -> String {
        String(localized: "Charge \(Int(value.rounded())) percent", table: "Fork", bundle: bundle)
    }

    /// The single VoiceOver label for a cell: date, then the chip's values; "No data" when it has none.
    static func accessibilityLabel(cell: CalendarCell, month: CalendarYearMonth, tab: StressCalendarTab,
                                   stress: Double?, calendar: Calendar, locale: Locale,
                                   bundle: Bundle = .main) -> String {
        var parts: [String] = []
        if let d = CalendarMonthBuilder.date(month, day: cell.dayNumber, calendar: calendar) {
            let style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar,
                                         timeZone: calendar.timeZone).weekday(.wide).day().month(.wide)
            parts.append(d.formatted(style))
        }
        var values: [String] = []
        if let stress { values.append(stressPhrase(stress, bundle: bundle)) }
        if tab == .all {
            if let rest = cell.values.rest { values.append(percentPhrase(rest: rest, bundle: bundle)) }
            if let charge = cell.values.charge { values.append(percentPhrase(charge: charge, bundle: bundle)) }
        }
        if values.isEmpty { values.append(String(localized: "No data", table: "Fork", bundle: bundle)) }
        return (parts + values).joined(separator: ", ")
    }
}

/// The shared daily stress index. One series read plus O(days) per data refresh (`repo.refreshSeq`),
/// built off the main actor; opening the screen again without new data costs nothing.
@MainActor
final class StressCalendarMemo {
    static let shared = StressCalendarMemo()

    private var seq: Int?
    private var cached: StressCalendarIndex = .empty
    private var inFlight: (seq: Int, task: Task<StressCalendarIndex, Never>)?

    func index(for repo: Repository) async -> StressCalendarIndex {
        let current = repo.refreshSeq
        if seq == current { return cached }
        if let flight = inFlight, flight.seq == current { return await flight.task.value }
        let days = repo.days
        let task = Task { () -> StressCalendarIndex in
            let stored = await repo.series(key: "stress", source: "my-whoop")
            return await Task.detached(priority: .utility) {
                let trend = StressModel(days: days, stored: stored)?.fullTrend ?? []
                return StressCalendarIndex.build(trend: trend, revision: current)
            }.value
        }
        inFlight = (current, task)
        let built = await task.value
        if inFlight?.seq == current { inFlight = nil }
        if seq == nil || current >= (seq ?? 0) {
            seq = current
            cached = built
        }
        return built
    }
}
