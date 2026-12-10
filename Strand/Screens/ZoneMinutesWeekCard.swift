import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

// fork: weekly minutes in heart-rate zones 1-3 and 4-5, from the daily figures the scoring pass persists
// (`HRZoneMinutes`). Whole-day minutes (not only workouts), Monday-first weeks, average of the last four
// closed weeks. The zone colours are the existing `StrandPalette.hrZoneColor`; the zone definition is
// `Profile.hrZoneSet` (the app's single one), carried here only through the records' fingerprint.

/// Pure helpers behind `ZoneMinutesWeekCard`, kept out of the view so they can be tested.
enum ZoneMinutesWeek {

    /// The most negative week offset worth offering: whole weeks between the week of the earliest day
    /// holding a record and the current week. 0 when there is none.
    static func minOffset(earliestRecordDay: String?, today: String) -> Int {
        guard let earliest = earliestRecordDay,
              let earliestMon = WeeklyDigestEngine.mondayOfWeek(containing: earliest),
              var mon = WeeklyDigestEngine.mondayOfWeek(containing: today) else { return 0 }
        var off = 0
        while mon > earliestMon && off > -520 {
            mon = WeeklyDigestEngine.addDays(mon, -7)
            off -= 1
        }
        return off
    }

    /// Any day of the week `offset` whole weeks before `today`'s.
    static func anchorDay(offset: Int, today: String) -> String {
        WeeklyDigestEngine.addDays(today, offset * 7)
    }

    /// Workouts that started on `dayKey`, through the same funnel the Today summary uses.
    static func workoutCount(rows: [WorkoutRow], dayKey: String, now: Date, calendar: Calendar) -> Int {
        guard let date = CalendarMonthBuilder.pickerDate(forDayKey: dayKey, calendar: calendar) else { return 0 }
        return TodayWorkoutSummary.workouts(rows, onDayOf: date, now: now, calendar: calendar).count
    }

    /// Height reference for the bars: the busiest day of the week, never below an hour so a quiet week
    /// does not stretch a few minutes to full height.
    static func scaleMax(_ days: [HRZoneMinutes.DayEntry]) -> Double {
        max(60, days.map { $0.zones.reduce(0, +) }.max() ?? 0)
    }

    /// Bar fill for the activity points: 100 points fill it, more never overflows.
    static func pointsFraction(_ points: Double) -> Double { min(1, max(0, points / 100)) }

    /// Points as shown: whole number, never capped (150 points reads 150 with a full bar).
    static func pointsRounded(_ points: Double) -> Int { Int(points.rounded()) }

    enum PointsNote: Equatable {
        case inProgress
        case missingDays(Int)
    }

    /// The qualifiers under the points figure. The missing-days count lives here and nowhere else in the
    /// card, so two lines can never state it differently.
    static func pointsNotes(_ w: HRZoneMinutes.WeekSummary) -> [PointsNote] {
        var notes: [PointsNote] = []
        if w.isCurrentWeek { notes.append(.inProgress) }
        if w.missingDays > 0 { notes.append(.missingDays(w.missingDays)) }
        return notes
    }

    /// "45 min" / "1 h 5 min".
    static func minutesLabel(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        if total < 60 { return String(localized: "\(total) min", table: "Fork") }
        let h = total / 60, m = total % 60
        return String(localized: "\(h) h \(m) min", table: "Fork")
    }

    /// Tile caption for the closed-week average: names the real number of weeks it covers.
    static func averageLabel(_ average: Double?, weeks: Int) -> String {
        guard let average, weeks > 0 else { return String(localized: "Average not available yet", table: "Fork") }
        return String(localized: "\(weeks)-wk avg: \(minutesLabel(average))", table: "Fork")
    }
}

struct ZoneMinutesWeekCard: View {
    @EnvironmentObject var repo: Repository
    @EnvironmentObject var profile: ProfileStore

    @State private var records: [String: HRZoneMinutes.DayRecord] = [:]
    @State private var loaded = false
    @State private var weekOffset = 0
    @State private var selectedDay: String?
    /// Loaded on the first day tap only, so the card costs no workout read until someone asks.
    @State private var workoutRows: [WorkoutRow]?

    private static let barHeight: CGFloat = 84

    /// Monday-first, in the user's language (L M M G V S D in Italian).
    private var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }

    private var todayKey: String { Repository.localDayKey(Date()) }
    private var fingerprint: UInt32 { HRZoneMinutes.fingerprint(profile.hrZoneSet) }

    private var minOffset: Int {
        ZoneMinutesWeek.minOffset(earliestRecordDay: records.keys.min(), today: todayKey)
    }

    private var week: HRZoneMinutes.WeekSummary? {
        HRZoneMinutes.week(containing: ZoneMinutesWeek.anchorDay(offset: weekOffset, today: todayKey),
                           records: records, currentFingerprint: fingerprint, today: todayKey)
    }

    var body: some View {
        NoopCard(tint: StrandPalette.hrZoneColor(5)) {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                Text(String(localized: "Time in heart-rate zones", table: "Fork"))
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                if let w = week, loaded, !records.isEmpty {
                    weekNav(w)
                    tiles(w)
                    pointsRow(w)
                    bars(w)
                    legend
                    if let day = selectedDay { dayRow(day, in: w) }
                    footnotes(w)
                } else if loaded {
                    Text(String(localized: "Zone minutes appear after the next scoring pass.", table: "Fork"))
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
        .task(id: "\(repo.refreshSeq)") {
            let r = await repo.zoneMinutesByDay()
            if Task.isCancelled { return }
            records = r
            loaded = true
            weekOffset = max(weekOffset, ZoneMinutesWeek.minOffset(earliestRecordDay: r.keys.min(), today: todayKey))
        }
    }

    // MARK: Week navigation (same scheme as the Trends digest)

    private func weekNav(_ w: HRZoneMinutes.WeekSummary) -> some View {
        let atOldest = weekOffset <= minOffset
        let atNewest = weekOffset >= 0
        return HStack(spacing: NoopMetrics.cardInnerSpacing) {
            Button { step(-1) } label: {
                Image(systemName: "chevron.left").font(StrandFont.headline.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(atOldest ? StrandPalette.textTertiary : StrandPalette.accent)
            .disabled(atOldest)
            .accessibilityLabel(String(localized: "Previous week"))

            Spacer()
            VStack(spacing: 2) {
                Text(weekTitle)
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Text(rangeLabel(w))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
            .multilineTextAlignment(.center)
            Spacer()

            Button { step(1) } label: {
                Image(systemName: "chevron.right").font(StrandFont.headline.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(atNewest ? StrandPalette.textTertiary : StrandPalette.accent)
            .disabled(atNewest)
            .accessibilityLabel(String(localized: "Next week"))
        }
    }

    private func step(_ delta: Int) {
        weekOffset = max(minOffset, min(0, weekOffset + delta))
        selectedDay = nil
    }

    private var weekTitle: String {
        if weekOffset == 0 { return String(localized: "This week") }
        if weekOffset == -1 { return String(localized: "Last week") }
        let n = -weekOffset
        return String(localized: "\(n) weeks ago")
    }

    private func rangeLabel(_ w: HRZoneMinutes.WeekSummary) -> String {
        guard let first = w.days.first, let last = w.days.last,
              let a = CalendarMonthBuilder.pickerDate(forDayKey: first.day, calendar: calendar),
              let b = CalendarMonthBuilder.pickerDate(forDayKey: last.day, calendar: calendar) else { return "" }
        let style = Date.FormatStyle(date: .omitted, time: .omitted, locale: .current, calendar: calendar,
                                     timeZone: calendar.timeZone).day().month(.abbreviated)
        return "\(a.formatted(style)) – \(b.formatted(style))"
    }

    // MARK: Tiles

    private func tiles(_ w: HRZoneMinutes.WeekSummary) -> some View {
        HStack(alignment: .top, spacing: NoopMetrics.cardInnerSpacing) {
            tile(title: String(localized: "Zones 1-3", table: "Fork"), color: StrandPalette.hrZoneColor(2),
                 total: w.totalLow, average: w.averageLow, weeks: w.averageWeeks)
            tile(title: String(localized: "Zones 4-5", table: "Fork"), color: StrandPalette.hrZoneColor(5),
                 total: w.totalHigh, average: w.averageHigh, weeks: w.averageWeeks)
        }
    }

    private func tile(title: String, color: Color, total: Double, average: Double?, weeks: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 9, height: 9)
                Text(title).strandOverline()
            }
            Text(ZoneMinutesWeek.minutesLabel(total))
                .font(StrandFont.number(22))
                .foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(ZoneMinutesWeek.averageLabel(average, weeks: weeks))
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Activity points (G29)

    private func pointsRow(_ w: HRZoneMinutes.WeekSummary) -> some View {
        let points = ZoneMinutesWeek.pointsRounded(w.activityPoints)
        let fraction = ZoneMinutesWeek.pointsFraction(w.activityPoints)
        let notes = ZoneMinutesWeek.pointsNotes(w).map { note -> String in
            switch note {
            case .inProgress: return String(localized: "In progress", table: "Fork")
            case .missingDays(let n): return String(localized: "\(n) days without data yet", table: "Fork")
            }
        }
        let value = String(localized: "\(points) / 100", table: "Fork")
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "Activity points", table: "Fork")).strandOverline()
                Spacer(minLength: 0)
                Text(value)
                    .font(StrandFont.number(22))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(StrandPalette.hairline.opacity(0.35))
                    Capsule().fill(StrandPalette.hrZoneColor(4)).frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 6)
            Text(String(localized: "Counts zone 3 once and zones 4-5 twice; 150 weighted minutes make 100 points.",
                        table: "Fork"))
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            if !notes.isEmpty {
                Text(notes.joined(separator: " · "))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(String(localized: "Activity points", table: "Fork")), \(value)")
        .accessibilityValue(notes.joined(separator: ", "))
    }

    // MARK: Bars

    private func bars(_ w: HRZoneMinutes.WeekSummary) -> some View {
        let symbols = CalendarMonthBuilder.weekdaySymbols(calendar: calendar, locale: .current)
        let scale = ZoneMinutesWeek.scaleMax(w.days)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(w.days.enumerated()), id: \.element.day) { i, entry in
                column(entry, letter: i < symbols.count ? symbols[i] : "", scale: scale)
            }
        }
    }

    private func column(_ entry: HRZoneMinutes.DayEntry, letter: String, scale: Double) -> some View {
        let isToday = entry.day == todayKey
        let isSelected = entry.day == selectedDay
        let selectable = entry.state != .future
        return Button {
            guard selectable else { return }
            selectedDay = isSelected ? nil : entry.day
            if selectedDay != nil { ensureWorkoutsLoaded() }
        } label: {
            VStack(spacing: 6) {
                barBody(entry, scale: scale)
                    .frame(height: Self.barHeight)
                Text(letter)
                    .font(isToday ? StrandFont.caption.weight(.bold) : StrandFont.caption)
                    .foregroundStyle(isToday ? StrandPalette.accent : StrandPalette.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? StrandPalette.accent : Color.clear, lineWidth: 1.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!selectable)
        .accessibilityLabel(accessibilityLabel(entry))
    }

    @ViewBuilder
    private func barBody(_ entry: HRZoneMinutes.DayEntry, scale: Double) -> some View {
        switch entry.state {
        case .future:
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(StrandPalette.hairline, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        case .notComputed:
            // No figure yet: a faint track with a dash, never an empty bar that would read as zero.
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(StrandPalette.hairline.opacity(0.35))
                Text("–").font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
        case .computed(let zones):
            VStack(spacing: 1) {
                Spacer(minLength: 0)
                ForEach((1...5).reversed(), id: \.self) { z in
                    let m = zones[z - 1]
                    if m > 0 {
                        Rectangle()
                            .fill(StrandPalette.hrZoneColor(z))
                            .frame(height: max(2, CGFloat(m / scale) * Self.barHeight))
                    }
                }
                // A computed day with no zone time keeps a hairline baseline: a real zero, not a gap.
                if zones.allSatisfy({ $0 <= 0 }) {
                    Rectangle().fill(StrandPalette.hairline).frame(height: 2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
    }

    private var legend: some View {
        HStack(spacing: 10) {
            ForEach(1...5, id: \.self) { z in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(StrandPalette.hrZoneColor(z)).frame(width: 8, height: 8)
                    Text("Z\(z)" as String).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }

    // MARK: Selected day

    private func dayName(_ key: String) -> String {
        guard let d = CalendarMonthBuilder.pickerDate(forDayKey: key, calendar: calendar) else { return key }
        let style = Date.FormatStyle(date: .omitted, time: .omitted, locale: .current, calendar: calendar,
                                     timeZone: calendar.timeZone).weekday(.wide).day().month(.wide)
        return d.formatted(style)
    }

    private func accessibilityLabel(_ e: HRZoneMinutes.DayEntry) -> String {
        let name = dayName(e.day)
        switch e.state {
        case .future: return name
        case .notComputed: return "\(name), \(String(localized: "No data", table: "Fork"))"
        case .computed:
            let low = ZoneMinutesWeek.minutesLabel(e.low), high = ZoneMinutesWeek.minutesLabel(e.high)
            return String(localized: "\(name), \(low) in zones 1-3, \(high) in zones 4-5", table: "Fork")
        }
    }

    @ViewBuilder
    private func dayRow(_ day: String, in w: HRZoneMinutes.WeekSummary) -> some View {
        if let entry = w.days.first(where: { $0.day == day }) {
            VStack(alignment: .leading, spacing: 3) {
                Text(dayName(day)).strandOverline()
                Text(daySummary(entry))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private func daySummary(_ e: HRZoneMinutes.DayEntry) -> String {
        guard e.hasData else { return String(localized: "No data", table: "Fork") }
        var parts: [String] = []
        if let rows = workoutRows {
            let n = ZoneMinutesWeek.workoutCount(rows: rows, dayKey: e.day, now: Date(), calendar: calendar)
            if n > 0 { parts.append(String(localized: "\(n) workouts", table: "Fork")) }
        }
        let low = ZoneMinutesWeek.minutesLabel(e.low), high = ZoneMinutesWeek.minutesLabel(e.high)
        parts.append(String(localized: "\(low) in zones 1-3", table: "Fork"))
        parts.append(String(localized: "\(high) in zones 4-5", table: "Fork"))
        return parts.joined(separator: " · ")
    }

    private func ensureWorkoutsLoaded() {
        guard workoutRows == nil else { return }
        Task {
            let rows = await repo.workoutRows(days: 400)
            workoutRows = rows
        }
    }

    // MARK: Footnotes

    private func footnotes(_ w: HRZoneMinutes.WeekSummary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(localized: "Whole-day minutes, not only workouts.", table: "Fork"))
            if w.averageWeeks > 0 {
                let n = w.averageWeeks
                Text(String(localized: "Average over \(n) closed weeks. Incomplete or empty weeks are left out.", table: "Fork"))
            }
        }
        .font(StrandFont.footnote)
        .foregroundStyle(StrandPalette.textTertiary)
    }
}
