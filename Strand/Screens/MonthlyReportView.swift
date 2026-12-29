import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - Monthly report (experimental, off by default)
//
// fork: one calendar month against the previous one, plus personal records. The maths is the pure
// `MonthlyReportEngine`; the series come from `repo.days` (already loaded, no refresh is triggered here) plus one
// read each of the workout list, Apple Health days and zone minutes when the screen opens or the data refreshes.
// Nothing is written, scheduled or persisted. A missing day is a missing day: no value is ever filled in.

struct MonthlyReportView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceRaw = ""
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue

    private struct Loaded {
        let series: [MonthlyMetric: [String: Double]]
        let workouts: [MonthlyWorkout]
        let records: PersonalRecords
    }

    @State private var loaded: Loaded?
    @State private var todayKey: String
    @State private var month: CalendarYearMonth

    init() {
        let today = Repository.localDayKey(Date())
        let m = MonthlyReportEngine.defaultMonth(today: today)
        _todayKey = State(initialValue: today)
        _month = State(initialValue: CalendarYearMonth(year: m?.year ?? 1970, month: m?.month ?? 1))
    }

    private var effortFactor: Double {
        UnitPrefs.resolveEffortScale(effortScaleRaw) == .whoop ? UnitFormatter.effortScaleFactor : 1.0
    }
    private var distanceSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceRaw)
    }
    private var currentMonth: CalendarYearMonth {
        CalendarYearMonth(dayKey: todayKey) ?? month
    }
    private var firstMonth: CalendarYearMonth {
        min(loaded?.records.since.flatMap(CalendarYearMonth.init(dayKey:)) ?? currentMonth, currentMonth)
    }

    var body: some View {
        ScreenScaffold(title: LocalizedStringKey(String(localized: "Monthly report", table: "Fork")),
                       topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                monthNav
                if let loaded {
                    content(loaded)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: NoopMetrics.readableContentWidth)
            .frame(maxWidth: .infinity)
        }
        .task(id: "\(repo.refreshSeq)-\(repo.days.count)") { await load() }
    }

    // MARK: Loading

    private func load() async {
        async let apple = repo.appleDailyRows()
        async let zones = repo.zoneMinutesByDay()
        async let rows = repo.workoutRows()
        let (a, z, r) = await (apple, zones, rows)
        if Task.isCancelled { return }
        let series = MonthlyReportData.series(days: repo.days, apple: a, zones: z,
                                              zoneFingerprint: HRZoneMinutes.fingerprint(profile.hrZoneSet))
        let workouts = MonthlyReportData.workouts(r)
        loaded = Loaded(series: series, workouts: workouts,
                        records: MonthlyReportEngine.records(series: series, workouts: workouts, today: todayKey))
    }

    // MARK: Month navigation

    private var monthTitle: String {
        var c = DateComponents(); c.year = month.year; c.month = month.month; c.day = 1
        let f = DateFormatter()
        f.locale = locale
        f.setLocalizedDateFormatFromTemplate("LLLL yyyy")
        return Calendar.current.date(from: c).map { f.string(from: $0).capitalized(with: locale) } ?? ""
    }

    private var monthNav: some View {
        HStack {
            navButton("chevron.left", label: String(localized: "Previous month", table: "Fork"),
                      disabled: month <= firstMonth) {
                month = CalendarYearMonth(year: month.year, month: month.month - 1)
            }
            Spacer(minLength: NoopMetrics.space2)
            Text(verbatim: monthTitle)
                .font(StrandFont.title2)
                .foregroundStyle(StrandPalette.textPrimary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: NoopMetrics.space2)
            navButton("chevron.right", label: String(localized: "Next month", table: "Fork"),
                      disabled: month >= currentMonth) {
                month = CalendarYearMonth(year: month.year, month: month.month + 1)
            }
        }
    }

    private func navButton(_ symbol: String, label: String, disabled: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(StrandFont.headline)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(disabled ? StrandPalette.textTertiary : StrandPalette.accent)
        .disabled(disabled)
        .accessibilityLabel(Text(verbatim: label))
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ l: Loaded) -> some View {
        if let w = MonthlyReportEngine.window(year: month.year, month: month.month, today: todayKey) {
            comparisonCard(MonthlyReportEngine.build(series: l.series, workouts: l.workouts, window: w))
        } else {
            NoopCard {
                Text("No complete day yet this month. Come back tomorrow, or pick the previous month.", tableName: "Fork")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        recordsCard(l.records)
    }

    private func comparisonCard(_ r: MonthlyReport) -> some View {
        NoopCard(tint: StrandPalette.accent) {
            VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                Text("Compared with the previous month", tableName: "Fork").strandOverline()
                if r.window.isPartial {
                    Text("Month in progress: complete days only, up to yesterday. The previous month is cut to the same days.",
                         tableName: "Fork")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(r.metrics, id: \.metric) { c in
                    Divider().overlay(StrandPalette.hairline)
                    metricRow(c, windowDays: r.window.days)
                }
                Divider().overlay(StrandPalette.hairline)
                workoutsRow(r)
            }
        }
    }

    private func metricRow(_ c: MonthlyMetricComparison, windowDays: Int) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    name(c.metric); Spacer(minLength: NoopMetrics.space2); value(c)
                }
                VStack(alignment: .leading, spacing: NoopMetrics.space1) { name(c.metric); value(c) }
            }
            caption(directionText(c.metric.higherIsBetter))
            if let cur = c.current, let delta = c.delta, let prev = c.previous {
                caption(String(format: String(localized: "Change %@, previous month %@", table: "Fork"),
                               fmt(c.metric, delta, signed: true), fmt(c.metric, prev.mean)))
                caption(String(format: String(localized: "Days with data: %lld of %lld", table: "Fork"),
                               cur.n, windowDays))
            } else if c.current != nil {
                caption(String(localized: "No data in the previous month", table: "Fork"))
            }
            verdictLabel(c)
        }
        .accessibilityElement(children: .combine)
    }

    private func name(_ m: MonthlyMetric) -> some View {
        Text(verbatim: metricName(m))
            .font(StrandFont.subhead)
            .foregroundStyle(StrandPalette.textSecondary)
    }

    private func value(_ c: MonthlyMetricComparison) -> some View {
        Group {
            if let cur = c.current {
                Text(verbatim: fmt(c.metric, cur.mean)).font(StrandFont.title2)
                    .foregroundStyle(StrandPalette.textPrimary)
            } else {
                Text("No data", tableName: "Fork").font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }

    private func caption(_ s: String) -> some View {
        Text(verbatim: s).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Always an icon plus words, never colour alone.
    @ViewBuilder
    private func verdictLabel(_ c: MonthlyMetricComparison) -> some View {
        let up = (c.delta ?? 0) > 0
        switch c.verdict {
        case .better:
            Label { Text("Better", tableName: "Fork") } icon: { Image(systemName: up ? "arrow.up.right" : "arrow.down.right") }
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.chargeColor)
        case .worse:
            Label { Text("Worse", tableName: "Fork") } icon: { Image(systemName: up ? "arrow.up.right" : "arrow.down.right") }
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.metricRose)
        case .steady:
            Label { Text("Steady", tableName: "Fork") } icon: { Image(systemName: "equal") }
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
        case .rough:
            Text("Indicative only. Days with data: \(c.current?.n ?? 0) this month, \(c.previous?.n ?? 0) the previous one, \(MonthlyReportEngine.Limits.minDaysForVerdict) needed in each.", tableName: "Fork")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        case .neutral, .noData:
            EmptyView()
        }
    }

    private func workoutsRow(_ r: MonthlyReport) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            Text(verbatim: String(localized: "Workouts", table: "Fork"))
                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            if r.workouts.sessions == 0 {
                Text("No workouts logged", tableName: "Fork")
                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textTertiary)
            } else {
                Text(verbatim: String(format: String(localized: "Sessions: %lld · total time %@", table: "Fork"),
                                      r.workouts.sessions, duration(minutes: r.workouts.minutes)))
                    .font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                caption(String(format: String(localized: "Days with a workout: %lld of %lld", table: "Fork"),
                               r.workouts.days, r.window.days))
            }
            caption(directionText(nil))
            // Sessions and time of the previous window: a month without workouts is a real zero, not a gap.
            let change = (r.workouts.sessions - r.previousWorkouts.sessions)
                .formatted(.number.sign(strategy: .always()).locale(locale))
            caption(String(format: String(localized: "Change %@, previous month %@", table: "Fork"), change,
                           "\(r.previousWorkouts.sessions) · \(duration(minutes: r.previousWorkouts.minutes))"))
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Records

    private func recordsCard(_ rec: PersonalRecords) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                Text("Personal records", tableName: "Fork").strandOverline()
                if let since = rec.since {
                    caption(String(format: String(localized: "Records look at the history loaded in NOOP since %@.", table: "Fork"),
                                   prettyDay(since)))
                }
                ForEach(rec.items, id: \.kind) { item in
                    Divider().overlay(StrandPalette.hairline)
                    recordRow(item)
                }
            }
        }
    }

    private func recordRow(_ item: PersonalRecord) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            Text(verbatim: recordName(item.kind))
                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
            switch item.result {
            case .record(let v):
                Text(verbatim: recordValue(item.kind, v))
                    .font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                caption(recordWhen(v))
            case .tooShort(let have, let needed):
                let key = isDayBased(item.kind)
                    ? String(localized: "History still too short: %lld of %lld days", table: "Fork")
                    : String(localized: "History still too short: %lld of %lld workouts", table: "Fork")
                caption(String(format: key, have, needed))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func isDayBased(_ k: RecordKind) -> Bool {
        switch k {
        case .hrv, .restingHr, .steps, .chargeStreak: return true
        case .longestWorkout, .longestDistance, .workoutStreak: return false
        }
    }

    private func recordWhen(_ v: RecordValue) -> String {
        if let end = v.endDay {
            return String(format: String(localized: "From %@ to %@", table: "Fork"), prettyDay(v.day), prettyDay(end))
        }
        let date = prettyDay(v.day)
        guard let sport = v.sport else { return date }
        return "\(SportDisplayName.localized(sport)) · \(date)" // fork
    }

    private func recordValue(_ k: RecordKind, _ v: RecordValue) -> String {
        switch k {
        case .hrv:             return fmt(.hrv, v.value)
        case .restingHr:       return fmt(.restingHr, v.value)
        case .steps:           return fmt(.steps, v.value)
        case .longestWorkout:  return duration(minutes: v.value / 60)
        case .longestDistance: return ForkText.localizedDecimal(UnitFormatter.distanceFromMeters(v.value, system: distanceSystem)) // fork
        case .chargeStreak, .workoutStreak:
            return String(format: String(localized: "Days in a row: %lld", table: "Fork"), Int(v.value))
        }
    }

    // MARK: Text helpers

    private func directionText(_ higherIsBetter: Bool?) -> String {
        switch higherIsBetter {
        case .some(true):  return String(localized: "Higher is better", table: "Fork")
        case .some(false): return String(localized: "Lower is better", table: "Fork")
        case .none:        return String(localized: "No good or bad direction", table: "Fork")
        }
    }

    private func metricName(_ m: MonthlyMetric) -> String {
        switch m {
        case .sleepHours:      return String(localized: "Sleep", table: "Fork")
        case .charge:          return String(localized: "Charge", table: "Fork")
        case .effort:          return String(localized: "Effort", table: "Fork")
        case .hrv:             return String(localized: "HRV", table: "Fork")
        case .restingHr:       return String(localized: "Resting HR", table: "Fork")
        case .steps:           return String(localized: "Steps", table: "Fork")
        case .zoneHighMinutes: return String(localized: "Zone 4–5 minutes per day", table: "Fork")
        }
    }

    private func recordName(_ k: RecordKind) -> String {
        switch k {
        case .hrv:             return String(localized: "Highest HRV", table: "Fork")
        case .restingHr:       return String(localized: "Lowest resting HR", table: "Fork")
        case .steps:           return String(localized: "Most steps in a day", table: "Fork")
        case .longestWorkout:  return String(localized: "Longest workout", table: "Fork")
        case .longestDistance: return String(localized: "Longest distance", table: "Fork")
        case .chargeStreak:    return String(localized: "Longest streak of days with a Charge score", table: "Fork")
        case .workoutStreak:   return String(localized: "Longest streak of days with a workout", table: "Fork")
        }
    }

    /// Stored value on the user's axes (Effort scale), with its unit.
    private func fmt(_ m: MonthlyMetric, _ v: Double, signed: Bool = false) -> String {
        let shown = m == .effort ? v * effortFactor : v
        let decimals: Int, unit: String
        switch m {
        case .sleepHours:      decimals = 1; unit = " h"
        case .charge, .steps:  decimals = 0; unit = ""
        case .effort:          decimals = effortFactor == 1 ? 0 : 1; unit = effortFactor == 1 ? "" : " / 21"
        case .hrv:             decimals = 0; unit = " ms"
        case .restingHr:       decimals = 0; unit = " bpm"
        case .zoneHighMinutes: decimals = 0; unit = " min"
        }
        let n = shown.formatted(.number.precision(.fractionLength(decimals))
            .sign(strategy: signed ? .always() : .automatic).locale(locale))
        return n + unit
    }

    private func duration(minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return total >= 60 ? "\(total / 60) h \(total % 60) min" : "\(total) min"
    }

    private func prettyDay(_ ymd: String) -> String {
        let p = DateFormatter(); p.locale = Locale(identifier: "en_US_POSIX"); p.dateFormat = "yyyy-MM-dd"
        guard let d = p.date(from: ymd) else { return ymd }
        let f = DateFormatter(); f.locale = locale; f.dateStyle = .medium; f.timeStyle = .none
        return f.string(from: d)
    }
}

// MARK: - Entry row (Trends) and switch (Experimental)

/// fork: the Trends row that opens the report. Draws nothing while the experimental switch is off.
struct MonthlyReportEntryRow: View {
    @AppStorage(MonthlyReportData.enabledKey) private var enabled = false

    var body: some View {
        if enabled {
            NavigationLink(value: TabRoute.monthlyReport) {
                NoopCard(tint: StrandPalette.accent) {
                    HStack(spacing: NoopMetrics.space3) {
                        Image(systemName: "calendar.badge.clock")
                            .font(StrandFont.title2)
                            .foregroundStyle(StrandPalette.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                            Text("Monthly report", tableName: "Fork").strandOverline()
                            Text("This month against the last, and your personal records.", tableName: "Fork")
                                .font(StrandFont.footnote)
                                .foregroundStyle(StrandPalette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: NoopMetrics.space2)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(StrandPalette.textTertiary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }
}

/// fork: the switch for the monthly report (off by default), a row of the Experimental card.
struct MonthlyReportSwitchRow: View {
    @AppStorage(MonthlyReportData.enabledKey) private var enabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Toggle(isOn: $enabled) {
                Text("Monthly report", tableName: "Fork")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            .toggleStyle(.switch)
            .tint(StrandPalette.accent)
            Text("A month against the previous one, with your personal records, opened from Trends. It uses only data NOOP already has and stores nothing.",
                 tableName: "Fork")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
