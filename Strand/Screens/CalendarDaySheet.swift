import SwiftUI
import StrandDesign
import WhoopStore

// MARK: - Calendar sheets
//
// The day summary opened by tapping a calendar cell, and the legend behind the info button. The day
// summary reads the SAME `CalendarCell` the grid drew, so the sheet and the cell can never disagree.

/// One day's Charge, Effort and Rest, each row opening that metric's existing detail screen.
struct CalendarDaySheet: View {
    let cell: CalendarCell
    let month: CalendarYearMonth
    let calendar: Calendar
    let effortScale: EffortScale
    /// Called with a `MetricCatalog` key; the presenter dismisses the sheet and pushes the detail.
    let onOpenMetric: (String) -> Void

    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var repo: Repository
    @ScaledMetric(relativeTo: .subheadline) private var workoutIcon: CGFloat = 28

    /// The day's workouts, oldest first: ONE read when the sheet opens, kept only in memory.
    @State private var workouts: [WorkoutRow] = []
    @State private var detailTarget: WorkoutTarget?

    private struct WorkoutTarget: Identifiable {
        let row: WorkoutRow
        let id = UUID()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                Text(title)
                    .font(StrandFont.title2)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    row(.charge, key: HeroRingMetric.charge)
                    Divider().overlay(StrandPalette.hairline)
                    row(.effort, key: HeroRingMetric.effort)
                    Divider().overlay(StrandPalette.hairline)
                    row(.rest, key: HeroRingMetric.rest)
                }
                if !workouts.isEmpty { workoutsSection }
            }
            .padding(NoopMetrics.cardInnerPadding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(StrandPalette.surfaceBase)
        .task(id: cell.dayKey) { await loadWorkouts() }
        .sheet(item: $detailTarget) { target in
            NavigationStack {
                WorkoutDetailView(row: target.row)
                    .environmentObject(repo)
            }
            #if os(iOS)
            .noopSheetPresentation(largeFirst: true)
            .presentationBackground(StrandPalette.surfaceBase)
            #else
            .frame(width: 620, height: 720)
            #endif
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #else
        .frame(minWidth: NoopMetrics.editorSheetMinWidth, minHeight: NoopMetrics.editorSheetMinHeight / 2)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        #endif
    }

    private func loadWorkouts() async {
        guard let day = CalendarMonthBuilder.pickerDate(forDayKey: cell.dayKey, calendar: calendar) else { return }
        let now = Date()
        let all = await repo.workoutRows(days: DayWorkoutList.daysToRead(from: day, now: now, calendar: calendar))
        guard !Task.isCancelled else { return }
        workouts = DayWorkoutList.rows(all, onDayOf: day, now: now, calendar: calendar)
    }

    private var workoutsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Workouts")
                .strandOverline()
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, NoopMetrics.space1)
            ForEach(Array(workouts.enumerated()), id: \.offset) { index, workout in
                if index > 0 { Divider().overlay(StrandPalette.hairline) }
                workoutRow(workout)
            }
        }
    }

    /// Sport and duration; wraps at large Dynamic Type, never truncates. One VoiceOver element that opens the detail.
    private func workoutRow(_ workout: WorkoutRow) -> some View {
        let sport = SportDisplayName.localized(workout.sport)
        let minutes = DayWorkoutList.minutes(workout)
        let duration = minutes >= 60 ? String(localized: "\(minutes / 60)h \(minutes % 60)m") : String(localized: "\(minutes)m")
        return Button { detailTarget = WorkoutTarget(row: workout) } label: {
            HStack(spacing: NoopMetrics.space3) {
                Image(systemName: sportSymbol(workout.sport))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(StrandPalette.effortColor)
                    .frame(width: workoutIcon, height: workoutIcon)
                    .background(StrandPalette.effortColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                Text(verbatim: sport)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: NoopMetrics.space2)
                if minutes > 0 {
                    Text(verbatim: duration)
                        .font(StrandFont.bodyNumber)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .multilineTextAlignment(.trailing)
                }
                Image(systemName: "chevron.right")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, NoopMetrics.space3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: minutes > 0 ? "\(sport), \(String(localized: "\(minutes) min"))" : sport))
        .accessibilityAddTraits(.isButton)
    }

    private var title: String {
        CalendarMonthBuilder.dayTitle(dayKey: cell.dayKey, calendar: calendar, locale: locale)
    }

    private func row(_ metric: CalendarMetric, key: String) -> some View {
        let value = cell.values.value(for: metric)
        return Button { onOpenMetric(key) } label: {
            HStack(spacing: NoopMetrics.space3) {
                CalendarRing(fraction: value.map { CalendarMonthBuilder.fraction($0, metric: metric) },
                             color: CalendarCellMark.color(metric, value: value))
                Text(CalendarView.title(metric))
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: NoopMetrics.space2)
                Text(CalendarMonthBuilder.valueText(metric, value: value, isToday: cell.isToday,
                                                    effortScale: effortScale, locale: locale))
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(value == nil ? StrandPalette.textTertiary : StrandPalette.textPrimary)
                    .multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, NoopMetrics.space3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(CalendarMonthBuilder.valuePhrase(metric, cell: cell, effortScale: effortScale)
            ?? "\(CalendarView.title(metric)), \(String(localized: "No data", table: "Fork"))"))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Opens the \(CalendarView.title(metric)) details.", tableName: "Fork"))
    }
}

/// The calendar legend: what each tab and ring means, and why today can look different from Today.
struct CalendarInfoSheet: View {
    var context: CalendarInfoContext = .trends

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                Text("About the calendar", tableName: "Fork")
                    .font(StrandFont.title2)
                    .foregroundStyle(StrandPalette.textPrimary)
                legendRow(CalendarStackedRings(values: CalendarDayValues(charge: 80, effort: 60, rest: 70)),
                          Text("All shows three rings: Charge outside, Effort in the middle, Rest inside. A missing ring means that score is missing for the day.", tableName: "Fork"))
                legendRow(CalendarRing(fraction: 0.7, color: StrandPalette.chargeColor),
                          Text("A single tab shows one ring that fills with the day's score. A day with only its number has no score.", tableName: "Fork"))
                paragraph(Text("Effort has no ring today because the day is still adding to it. Today's screen shows the live value.", tableName: "Fork"))
                paragraph(Text("Charge and Rest sit on the day they belong to. When Today shows last night's score early in the morning, the calendar shows it on the previous day.", tableName: "Fork"))
                switch context {
                case .trends:
                    paragraph(Text("Tap a day to see its scores and open each metric.", tableName: "Fork"))
                case .today:
                    paragraph(Text("Tap a day to see its details, then Show this day.", tableName: "Fork"))
                }
            }
            .padding(NoopMetrics.cardInnerPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(StrandPalette.surfaceBase)
        #if os(iOS)
        .noopSheetPresentation(largeFirst: false)
        #else
        .frame(minWidth: NoopMetrics.editorSheetMinWidth, minHeight: NoopMetrics.editorSheetMinHeight / 2)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        #endif
    }

    private func legendRow(_ mark: some View, _ text: Text) -> some View {
        HStack(alignment: .top, spacing: NoopMetrics.space3) {
            mark
                .frame(width: NoopMetrics.calendarStackedRingDiameter)
                .accessibilityHidden(true)
            paragraph(text)
        }
    }

    private func paragraph(_ text: Text) -> some View {
        text
            .font(StrandFont.body)
            .foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
