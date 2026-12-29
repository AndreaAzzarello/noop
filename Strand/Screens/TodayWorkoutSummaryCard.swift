import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - Today: summary of today's workouts
//
// The most recent workout of TODAY in full (header, average HR, a one-line zone summary, the zone-coloured
// HR curve) and below it "My day" (G05): the night's sleep and every other workout of the day (walks included),
// oldest first, one compact row each, with no cap (`MyDayTimeline`). The sleep is the one the Night card shows
// (same resolution, same gates). A tap opens `WorkoutDetailView` (the sleep row opens the Sleep chart); the pencil opens the
// `WorkoutQuickEditSheet` (sport, start and end in one screen; its "More details…" opens the
// `ManualWorkoutSheet` the Workouts list uses), for the rows that list lets the user edit.
//
// The caller passes the workout rows it already loaded (`TodayView.workouts` / `LiquidTodayView.workouts`)
// instead of this card querying again, which has two consequences:
//  - the card appears the moment Today's own refresh (`repo.refreshSeq`) delivers the new row, e.g. right
//    after `AutoWorkoutCard` saved a detected activity, with no extra trigger;
//  - when there is nothing to show the body is an `if` with no branch, so it adds no spacing to the Today
//    stack (an always-present zero-size placeholder would add one gap).
//
// HR samples and zone minutes are read once per workout (and per zone set) and kept in `@State`; every
// string and formatter is built in the loader, never in `body`.

struct TodayWorkoutSummaryCard: View {

    /// Workout rows already loaded by the host screen (any order, any range).
    let workouts: [WorkoutRow]
    /// False while browsing a past day: the card then shows THAT day's workouts (no "Today" prefix).
    let isViewingToday: Bool
    /// The calendar day the card is about: `now` while viewing today, the selected day otherwise.
    let day: Date
    /// The selected day's metric row: gates the sleep row of a past day exactly as `PastNightSummaryCard` does.
    let sleepDay: DailyMetric?

    var body: some View {
        let shown = TodayWorkoutSummary.workouts(workouts, onDayOf: day, now: Date())
        if let featured = shown.first {
            TodayWorkoutSummaryContent(featured: featured, others: Array(shown.dropFirst()),
                                       isToday: isViewingToday, day: day, sleepDay: sleepDay)
        }
    }
}

// MARK: - Content

private struct TodayWorkoutSummaryContent: View {

    let featured: WorkoutRow
    let others: [WorkoutRow]
    /// Only today's featured row carries the "Today" prefix; a past day's date is already in the day bar.
    let isToday: Bool
    let day: Date
    let sleepDay: DailyMetric?

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var intelligence: IntelligenceEngine

    private struct RowTarget: Identifiable {
        let row: WorkoutRow
        let id = UUID()
    }
    @State private var detailTarget: RowTarget?
    @State private var editTarget: RowTarget?

    /// HR samples of the featured workout, read once for (row, zone set).
    private struct Samples {
        let row: WorkoutRow
        let zoneSet: HRZoneSet
        let points: [TrendPoint]
        let derivedMinutes: [Double]?
    }
    @State private var samples: Samples?
    /// The night the "My day" list shows, resolved by `resolveSleepSpan`; nil when the Night card would show none.
    @State private var sleepSpan: (start: Int, end: Int)?
    /// The `SleepKey` `sleepSpan` was resolved for; a load with an equal key reuses the span and reads nothing.
    @State private var resolvedSleepKey: SleepKey?
    @ScaledMetric(relativeTo: .subheadline) private var rowIcon: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The Effort scale the user picked; part of `LoadKey` so a change re-formats the Effort figure.
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue

    /// Everything the body shows, precomputed by `makeDisplay`.
    private struct Display {
        /// One "My day" row. `row` is nil for the sleep.
        struct Compact: Identifiable {
            let row: WorkoutRow?
            let id: String
            let name: String
            let time: String
            let detail: String?
            let label: String
        }
        let name: String
        let header: String
        let avgHr: Int?
        /// Effort and energy of the featured workout; nil (and not drawn) when the row has none.
        let effort: WorkoutWindowMetrics.Effort?
        let kcal: String?
        let sentence: String?
        let points: [TrendPoint]
        let range: ClosedRange<Double>
        let axis: ClosedRange<Date>?
        let timeFormatter: DateFormatter
        let compact: [Compact]
    }
    @State private var display: Display?

    /// Re-runs the loader when the rows or the zone set change; an empty read is retried on a refresh.
    private struct LoadKey: Equatable {
        let rows: [WorkoutRow]
        let zoneSet: HRZoneSet
        let retrySeq: Int
        let effortScaleRaw: String
        let isToday: Bool
        let sleep: SleepKey
    }

    /// Everything the "My day" sleep row depends on, and nothing else: a refresh that moves strain, steps or
    /// calories leaves it equal, so it does not re-read the sleep sessions. `figuresDay` and `totalMin` are the
    /// gate's inputs (`repo.today` while viewing today, `sleepDay` on a past day).
    private struct SleepKey: Equatable {
        let dayStart: Date
        let isToday: Bool
        let sessions: Int
        let figuresDay: String?
        let totalMin: Double?
    }

    private var zoneSet: HRZoneSet { profile.hrZoneSet }

    private var loadKey: LoadKey {
        let empty = samples.map { $0.points.isEmpty } ?? true
        return LoadKey(rows: [featured] + others, zoneSet: zoneSet, retrySeq: empty ? repo.refreshSeq : 0,
                       effortScaleRaw: effortScaleRaw, isToday: isToday,
                       sleep: sleepKey)
    }

    private var sleepKey: SleepKey {
        let figures = isToday ? repo.today : sleepDay
        return SleepKey(dayStart: Calendar.current.startOfDay(for: day), isToday: isToday,
                        sessions: repo.sleeps.count, figuresDay: figures?.day, totalMin: figures?.totalSleepMin)
    }

    // MARK: Body

    var body: some View {
        NoopCard(tint: StrandPalette.effortColor) {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                featuredBlock
                if let compact = display?.compact, !compact.isEmpty {
                    Divider().overlay(StrandPalette.hairline)
                    Text("My day", tableName: "Fork").strandOverline()
                    ForEach(compact) { item in compactRow(item) }
                }
            }
        }
        .task(id: loadKey) { await load() }
        .sheet(item: $detailTarget) { target in
            NavigationStack {
                WorkoutDetailView(row: target.row)
                    .environmentObject(repo)
            }
            #if os(iOS)
            .noopSheetPresentation(largeFirst: true)
            // One flat base under the whole sheet, so the strip below the last card (home indicator) matches the page.
            .presentationBackground(StrandPalette.surfaceBase)
            #else
            .frame(width: 620, height: 720)
            #endif
        }
        .sheet(item: $editTarget) { target in
            WorkoutQuickEditSheet(row: target.row) { row, replacing in
                Task {
                    await repo.saveManualWorkout(row, replacing: replacing)
                    await intelligence.analyzeRecent()
                    await repo.refresh()
                }
            }
        }
    }

    // MARK: Featured workout

    private var featuredBlock: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                detailTarget = RowTarget(row: featured)
            } label: {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    header
                    statsRow
                    if let sentence = display?.sentence { zoneSummary(sentence) }
                    chart
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(TapOnlyPressStyle.liquid)

            if TodayWorkoutSummary.isEditable(featured) {
                Button {
                    editTarget = RowTarget(row: featured)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(StrandPalette.textSecondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Edit…"))
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: NoopMetrics.space3) {
            Image(systemName: sportSymbol(featured.sport))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(StrandPalette.effortColor)
                .frame(width: 40, height: 40)
                .background(StrandPalette.effortColor.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: SportDisplayName.localized(display?.name ?? WorkoutSource.displaySport(featured.sport)))
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
                if let line = display?.header {
                    Text(line)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            Spacer(minLength: 0)
            // Room for the pencil, which sits above this label so its tap is its own.
            if TodayWorkoutSummary.isEditable(featured) {
                Color.clear.frame(width: 36, height: 36)
            }
        }
    }

    /// Avg HR, then Effort and energy when the row has them. Nothing is drawn for a missing figure.
    @ViewBuilder private var statsRow: some View {
        let avg = display?.avgHr, effort = display?.effort, kcal = display?.kcal
        if avg != nil || effort != nil || kcal != nil {
            HStack(alignment: .bottom, spacing: NoopMetrics.space4) {
                if let avg { averageBlock(avg) }
                if let effort {
                    secondaryStat("Effort", value: ForkText.localizedDecimal(effort.value),
                                  caption: effort.scale == .whoop ? String(localized: "of 21", table: "Fork")
                                                                  : String(localized: "of 100"))
                }
                if let kcal { secondaryStat("Calories", value: kcal, caption: "kcal") }
            }
        }
    }

    private func secondaryStat(_ label: LocalizedStringKey, value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).strandOverline()
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: value)
                    .font(StrandFont.number(22))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(verbatim: caption)
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func averageBlock(_ avg: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Avg HR").strandOverline()
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "\(avg)")
                    .font(StrandFont.number(34))
                    .foregroundStyle(StrandPalette.textPrimary)
                Text("bpm")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func zoneSummary(_ sentence: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("HR Zones").strandOverline()
            Text(sentence)
                .font(StrandFont.subhead)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var chart: some View {
        if let d = display, d.points.count > 1 {
            ZoneColoredHRChart(
                points: d.points,
                zoneSet: zoneSet,
                valueRange: d.range,
                height: 150,
                valueFormat: { String(localized: "\(Int($0.rounded())) bpm") },
                dateFormat: { [formatter = d.timeFormatter] in formatter.string(from: $0) },
                accessibilityLabel: String(localized: "Heart rate during \(d.name)"),
                workoutTimeAxis: d.axis
            )
        }
    }

    // MARK: Compact rows

    /// Name, then "time · detail" on one wrapping line; at accessibility sizes the time and the detail stack under
    /// the name. Nothing is truncated or scaled down.
    @ViewBuilder private func compactRow(_ item: Display.Compact) -> some View {
        if let row = item.row {
            Button { detailTarget = RowTarget(row: row) } label: { rowBody(item, symbol: sportSymbol(row.sport),
                                                                         tint: StrandPalette.effortColor) }
                .buttonStyle(TapOnlyPressStyle.liquid)
        } else {
            NavigationLink(value: TabRoute.sleep) { rowBody(item, symbol: "moon.zzz.fill", tint: StrandPalette.restColor) }
                .buttonStyle(TapOnlyPressStyle.liquid)
        }
    }

    private func rowBody(_ item: Display.Compact, symbol: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: NoopMetrics.space3) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: rowIcon, height: rowIcon)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: item.row == nil ? item.name : SportDisplayName.localized(item.name))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                if typeSize.isAccessibilitySize {
                    secondaryLine(item.time)
                    if let detail = item.detail { secondaryLine(detail) }
                } else {
                    secondaryLine(item.detail.map { "\(item.time) · \($0)" } ?? item.time)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
                .padding(.top, 4)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: item.label))
        .accessibilityAddTraits(.isButton)
    }

    /// The footnote line under a row's name; it wraps, never truncates.
    private func secondaryLine(_ text: String) -> some View {
        Text(verbatim: text)
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.textTertiary)
    }

    /// The night the Night card shows for this day, by the same rules and the same reads (no new query): today's
    /// through `NightSummary.lastNightSpan` and its gates, a past day's through `PastNight`.
    private func resolveSleepSpan() async -> (start: Int, end: Int)? {
        let now = Date()
        let dayStart = Calendar.current.startOfDay(for: day)
        if isToday {
            let nowTs = Int(now.timeIntervalSince1970)
            let recent = await repo.allSleepSessions(days: 2).filter { $0.endTs > nowTs - 36 * 3600 }
            let habitual = await repo.habitualMidsleepSec()
            guard let span = NightSummary.lastNightSpan(recent: recent, habitualMidsleepSec: habitual, now: now),
                  PastNight.hasSleep(repo.today),
                  NightSummary.sleepCountsToday(
                      wakeTs: span.end, wakeDay: Repository.dayString(Date(timeIntervalSince1970: Double(span.end))),
                      figuresDay: repo.today?.day, now: now) else { return nil }
            return span
        }
        guard PastNight.hasSleep(sleepDay) else { return nil }
        let daysBack = max(0, Calendar.current.dateComponents([.day], from: dayStart, to: now).day ?? 0)
        let all = await repo.allSleepSessions(days: daysBack + 3)
        let habitual = await repo.habitualMidsleepSec()
        return SleepView.mainNightSpan(PastNight.windowSessions(all, dayStart: dayStart), habitualMidsleepSec: habitual)
    }

    // MARK: Loading (off the render path)

    private func load() async {
        let zoneSet = self.zoneSet
        let row = featured

        // Sample-independent part first, so the header and compact rows never wait on the database.
        let scale = UnitPrefs.resolveEffortScale(effortScaleRaw)
        let dayStart = Calendar.current.startOfDay(for: day)
        let base = Self.makeDisplay(featured: row, others: others, samples: samples?.row == row ? samples : nil,
                                    zoneSet: zoneSet, effortScale: scale, includeToday: isToday,
                                    sleep: sleepSpan, dayStart: dayStart)
        display = base

        let key = sleepKey
        if key != resolvedSleepKey {
            let span = await resolveSleepSpan()
            guard !Task.isCancelled else { return }
            resolvedSleepKey = key
            if span?.start != sleepSpan?.start || span?.end != sleepSpan?.end {
                sleepSpan = span
                display = Self.makeDisplay(featured: row, others: others, samples: samples?.row == row ? samples : nil,
                                           zoneSet: zoneSet, effortScale: scale, includeToday: isToday,
                                           sleep: span, dayStart: dayStart)
            }
        }

        if let cached = samples, cached.row == row, cached.zoneSet == zoneSet, !cached.points.isEmpty {
            return
        }
        let buckets = await repo.workoutHrBuckets(from: row.startTs, to: row.endTs, source: row.source)
        let points = buckets.map { TrendPoint(date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: $0.bpm) }
        var derived: [Double]?
        if WorkoutZones.percents(row.zonesJSON) == nil {
            derived = await repo.workoutZoneMinutes(from: row.startTs, to: row.endTs, zoneSet: zoneSet,
                                                    source: row.source)
        }
        guard !Task.isCancelled else { return }
        let loaded = Samples(row: row, zoneSet: zoneSet, points: points, derivedMinutes: derived)
        samples = loaded
        display = Self.makeDisplay(featured: row, others: others, samples: loaded, zoneSet: zoneSet,
                                   effortScale: scale, includeToday: isToday, sleep: sleepSpan, dayStart: dayStart)
    }

    private static func makeDisplay(featured row: WorkoutRow, others: [WorkoutRow],
                                    samples: Samples?, zoneSet: HRZoneSet,
                                    effortScale: EffortScale, includeToday: Bool,
                                    sleep: (start: Int, end: Int)?, dayStart: Date) -> Display {
        let formatter = AppClock.hourMinuteFormatter()
        let system = distanceSystem()
        let points = samples?.points ?? []

        let avg: Int? = row.avgHr ?? {
            guard !points.isEmpty else { return nil }
            return Int((points.map(\.value).reduce(0, +) / Double(points.count)).rounded())
        }()

        var sentence: String?
        if let samples,
           let minutes = TodayWorkoutSummary.zoneMinutes(row: row, derived: samples.derivedMinutes) {
            sentence = TodayWorkoutSummary.sentence(TodayWorkoutSummary.highlights(minutes),
                                                    locale: AppLanguage.activeLocale)
        }

        let values = points.map(\.value)
        let lo = max(0, (values.min() ?? 60) - 8)
        let hi = (values.max() ?? 180) + 8
        let axis: ClosedRange<Date>? = row.endTs > row.startTs
            ? Date(timeIntervalSince1970: TimeInterval(row.startTs))...Date(timeIntervalSince1970: TimeInterval(row.endTs))
            : nil

        return Display(
            name: WorkoutSource.displaySport(row.sport),
            header: line(for: row, includeToday: includeToday, includeAvg: false, formatter: formatter, system: system),
            avgHr: avg,
            effort: WorkoutWindowMetrics.effort(strain: row.strain, scale: effortScale),
            kcal: row.energyKcal.flatMap { $0.isFinite && $0 > 0 ? Self.kcalFormatter.string(from: NSNumber(value: Int($0.rounded()))) : nil },
            sentence: sentence,
            points: points,
            range: lo...max(hi, lo + 1),
            axis: axis,
            timeFormatter: formatter,
            compact: MyDayTimeline.events(workouts: others, sleep: sleep, dayStart: dayStart).map {
                timelineRow($0, formatter: formatter, system: system)
            })
    }

    /// One "My day" row. The time is its own line ("07:12 → 08:04", "+1" past midnight); the detail is the
    /// workout's duration, distance and average HR. The VoiceOver label is built here, never in `body`.
    private static func timelineRow(_ e: MyDayTimeline.Event, formatter: DateFormatter,
                                    system: UnitSystem) -> Display.Compact {
        func at(_ ts: Int) -> String { formatter.string(from: Date(timeIntervalSince1970: TimeInterval(ts))) }
        let range = "\(at(e.startTs)) → \(at(e.endTs))" + (e.endsAfterDay ? " +1" : "")
        let name = e.workout.map { WorkoutSource.displaySport($0.sport) } ?? String(localized: "Sleep", table: "Fork")
        let detail = e.workout.flatMap { line(for: $0, includeToday: false, includeAvg: true, includeTime: false,
                                              formatter: formatter, system: system) }
        let spoken = e.workout.map { SportDisplayName.localized(WorkoutSource.displaySport($0.sport)) } ?? name
        let from = at(e.startTs), to = at(e.endTs)
        var label = e.startsBeforeDay
            ? String(localized: "\(spoken), from \(from) the day before to \(to)", table: "Fork")
            : e.endsAfterDay
                ? String(localized: "\(spoken), from \(from) to \(to) the next day", table: "Fork")
                : String(localized: "\(spoken), from \(from) to \(to)", table: "Fork")
        if let detail, !detail.isEmpty { label += ". " + detail }
        return Display.Compact(row: e.workout, id: "\(e.kind.rawValue)-\(e.startTs)-\(e.workout?.sport ?? "")-\(e.workout?.source ?? "")",
                               name: name, time: range, detail: detail?.isEmpty == false ? detail : nil, label: label)
    }

    /// "Today · 07:12 · 52m · 6.2 km" for the featured row, "34m · 128 bpm" for a "My day" one (its time is its own line).
    private static func line(for row: WorkoutRow, includeToday: Bool, includeAvg: Bool, includeTime: Bool = true,
                             formatter: DateFormatter, system: UnitSystem) -> String {
        var parts: [String] = []
        if includeToday { parts.append(String(localized: "Today")) }
        if includeTime { parts.append(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(row.startTs)))) }
        let secs = row.durationS ?? Double(max(row.endTs - row.startTs, 0))
        let mins = Int((secs / 60).rounded())
        if mins > 0 {
            parts.append(mins >= 60 ? String(localized: "\(mins / 60)h \(mins % 60)m")
                                    : String(localized: "\(mins)m"))
        }
        if let m = row.distanceM, m > 0 {
            parts.append(ForkText.localizedDecimal(UnitFormatter.distanceFromMeters(m, system: system)))
        }
        if includeAvg, let avg = row.avgHr { parts.append(String(localized: "\(avg) bpm")) }
        return parts.joined(separator: " · ")
    }

    private static let kcalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.locale = AppLanguage.activeLocale
        return f
    }()

    /// The same resolution `WorkoutDetailView` applies to its two `@AppStorage` unit keys.
    private static func distanceSystem() -> UnitSystem {
        let defaults = UserDefaults.standard
        let base = UnitSystem(rawValue: defaults.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric
        return UnitPrefs.resolveDistance(system: base,
                                         override: defaults.string(forKey: UnitPrefs.distanceSystemKey) ?? "")
    }
}
