#if os(iOS)
import SwiftUI
import StrandDesign
import WhoopStore

// MARK: - Stress calendar
//
// fork: read-only month view of the daily stress score, opened from Today's Stress card. The grid is
// `CalendarMonthBuilder` (shared with the Trends calendar), Rest and Charge come from the shared
// `CalendarIndexMemo`, stress from `StressCalendarMemo` (the very trend StressView charts). One series
// read per data refresh, one workout read per month shown; nothing is written or persisted.

struct StressCalendarView: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @State private var calIndex: CalendarIndex = .empty
    @State private var stressIndex: StressCalendarIndex = .empty
    @State private var earliestDay: String?
    @State private var todayKey = Repository.logicalDayKey(Date())
    @State private var calendar = StressCalendarModel.calendar()
    @State private var shownMonth: CalendarYearMonth?
    @State private var tab: StressCalendarTab = .stress
    @State private var selectedDayKey: String = Repository.logicalDayKey(Date())
    @State private var cache = CalendarMonthCache()
    @State private var monthWorkouts: [WorkoutRow] = []
    @State private var detailTarget: WorkoutTarget?

    private struct WorkoutTarget: Identifiable {
        let row: WorkoutRow
        let id = UUID()
    }

    private struct WorkoutLoadKey: Equatable {
        let month: CalendarYearMonth?
        let seq: Int
    }

    private var range: ClosedRange<CalendarYearMonth> {
        CalendarMonthBuilder.monthRange(earliestDay: earliestDay, todayKey: todayKey,
                                        including: CalendarYearMonth(dayKey: selectedDayKey))
    }
    private var month: CalendarYearMonth {
        shownMonth.map { min(max($0, range.lowerBound), range.upperBound) } ?? range.upperBound
    }

    var body: some View {
        ScreenScaffold(title: LocalizedStringKey(String(localized: "Stress calendar", table: "Fork")),
                       topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                SegmentedPillControl(StressCalendarTab.allCases, selection: $tab,
                                     adaptsToAvailableWidth: true, label: Self.title)
                header
                NoopCard {
                    VStack(spacing: NoopMetrics.space2) {
                        weekdayRow
                        grid
                    }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
                legend
                detailCard
                ForkCumulativeStressSection(byDay: stressIndex.byDay)
            }
        }
        .task(id: repo.refreshSeq) { await loadIndexes() }
        .task(id: WorkoutLoadKey(month: CalendarYearMonth(dayKey: selectedDayKey), seq: repo.refreshSeq)) {
            await loadWorkouts()
        }
        .sheet(item: $detailTarget) { target in
            NavigationStack { WorkoutDetailView(row: target.row).environmentObject(repo) }
                .noopSheetPresentation(largeFirst: true)
                .presentationBackground(StrandPalette.surfaceBase)
        }
    }

    // MARK: Loading

    private func loadIndexes() async {
        let cal = await CalendarIndexMemo.shared.index(for: repo)
        let stress = await StressCalendarMemo.shared.index(for: repo)
        guard !Task.isCancelled else { return }
        calendar = StressCalendarModel.calendar()
        todayKey = Repository.logicalDayKey(Date())
        earliestDay = [cal.earliestDay, stress.byDay.keys.min()].compactMap { $0 }.min()
        calIndex = cal
        stressIndex = stress
    }

    /// The workouts of the selected day's month: ONE read, kept only in memory; a tap on another day of the
    /// same month filters it again and reads nothing.
    private func loadWorkouts() async {
        guard let first = CalendarYearMonth(dayKey: selectedDayKey).flatMap({
            CalendarMonthBuilder.date($0, day: 1, calendar: calendar)
        }) else { return }
        let all = await repo.workoutRows(days: DayWorkoutList.daysToRead(from: first, now: Date(), calendar: calendar))
        guard !Task.isCancelled else { return }
        monthWorkouts = all
    }

    // MARK: Labels

    static func title(_ tab: StressCalendarTab) -> String {
        switch tab {
        case .stress: return String(localized: "Stress", table: "Fork")
        case .all: return String(localized: "All", table: "Fork")
        }
    }

    // MARK: Colours (existing tokens only)

    /// Low / medium / high take the three anchors of StressView's own ramp.
    private static func levelColor(_ score: Double) -> Color {
        switch StressCalendarModel.level(score) {
        case .low: return StressRamp.calm
        case .medium: return StressRamp.steady
        case .high: return StressRamp.tense
        }
    }

    // MARK: Header

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: NoopMetrics.space2) {
                monthTitle.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: NoopMetrics.space2)
                detailsLink
                arrows
            }
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                monthTitle
                HStack(spacing: NoopMetrics.space2) {
                    detailsLink
                    Spacer(minLength: NoopMetrics.space2)
                    arrows
                }
            }
        }
    }

    private var monthTitle: some View {
        let name = CalendarMonthBuilder.date(month, day: 1, calendar: calendar).map {
            $0.formatted(Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar,
                                          timeZone: calendar.timeZone).month(.wide).year())
        } ?? ""
        return Text(name)
            .font(StrandFont.title2)
            .foregroundStyle(StrandPalette.textPrimary)
            .accessibilityAddTraits(.isHeader)
            .frame(minHeight: NoopMetrics.minTouchTarget)
    }

    /// StressView stays one tap away; the card on Today now opens this calendar.
    private var detailsLink: some View {
        NavigationLink(value: TabRoute.stress) {
            Text("Details", tableName: "Fork")
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.accent)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: NoopMetrics.minTouchTarget, minHeight: NoopMetrics.minTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var arrows: some View {
        HStack(spacing: NoopMetrics.space2) {
            arrow("chevron.left", label: Text("Previous month", tableName: "Fork"), delta: -1)
            arrow("chevron.right", label: Text("Next month", tableName: "Fork"), delta: 1)
        }
    }

    private func arrow(_ symbol: String, label: Text, delta: Int) -> some View {
        let target = CalendarMonthBuilder.step(month: month, by: delta, range: range)
        return Button {
            guard let target else { return }
            if reduceMotion {
                shownMonth = target
            } else {
                withAnimation(.easeInOut(duration: StrandMotion.durationFast)) { shownMonth = target }
            }
        } label: {
            Image(systemName: symbol)
                .font(StrandFont.headline)
                .frame(width: NoopMetrics.minTouchTarget, height: NoopMetrics.minTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(target == nil ? StrandPalette.textTertiary : StrandPalette.textPrimary)
        .disabled(target == nil)
        .accessibilityLabel(label)
    }

    // MARK: Grid

    private var weekdayRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(CalendarMonthBuilder.weekdaySymbols(calendar: calendar, locale: locale).enumerated()), id: \.offset) { _, s in
                Text(s)
                    .font(StrandFont.overline)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private var grid: some View {
        let shown = cache.month(month, calendar: calendar, index: calIndex, todayKey: todayKey)
        let columns = Array(repeating: GridItem(.flexible(), spacing: NoopMetrics.space1), count: 7)
        return LazyVGrid(columns: columns, spacing: NoopMetrics.space1) {
            ForEach(0..<shown.leadingBlanks, id: \.self) { i in
                Color.clear.frame(height: NoopMetrics.calendarCellHeight).id("blank-\(i)")
            }
            ForEach(shown.cells) { cell in
                dayCell(cell, month: shown.month)
            }
        }
        .id(shown.month)
        .transition(reduceMotion ? .identity : .opacity)
    }

    @ViewBuilder
    private func dayCell(_ cell: CalendarCell, month: CalendarYearMonth) -> some View {
        if cell.isFuture {
            cellContent(cell, month: month)
        } else {
            Button { selectedDayKey = cell.dayKey } label: { cellContent(cell, month: month) }
                .buttonStyle(TapOnlyPressStyle.plain)
                .accessibilityAddTraits(.isButton)
        }
    }

    private func cellContent(_ cell: CalendarCell, month: CalendarYearMonth) -> some View {
        let stress = StressCalendarModel.stress(on: cell, index: stressIndex)
        let isSelected = cell.dayKey == selectedDayKey
        let label = StressCalendarModel.accessibilityLabel(cell: cell, month: month, tab: tab, stress: stress,
                                                           calendar: calendar, locale: locale)
        let shape = RoundedRectangle(cornerRadius: NoopMetrics.space2, style: .continuous)
        return VStack(spacing: NoopMetrics.spaceHalf) {
            Text("\(cell.dayNumber)")
                .font(StrandFont.captionNumber)
                .foregroundStyle(cell.isToday ? StrandPalette.goldDeepText : StrandPalette.textSecondary)
                .padding(.horizontal, NoopMetrics.space1 + NoopMetrics.spaceHalf)
                .background { if cell.isToday { Capsule().fill(StrandPalette.accent) } }
            if tab == .stress {
                Text(stress.map(StressTrace.formatLevel) ?? " ")
                    .font(StrandFont.bodyNumber)
                    .foregroundStyle(StrandPalette.textPrimary)
            } else {
                dots(cell, stress: stress)
            }
        }
        .frame(maxWidth: .infinity, minHeight: NoopMetrics.calendarCellHeight)
        .background { cellFill(cell, stress: stress, shape: shape) }
        .overlay {
            if isSelected { shape.strokeBorder(StrandPalette.textPrimary, lineWidth: 2) }
        }
        .contentShape(shape)
        .opacity(cell.isFuture ? StrandPalette.disabledOpacity : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Text(label) }
    }

    /// Stress chip: the level colour fills the cell. A day without a value, and every cell of "All", stays neutral.
    @ViewBuilder
    private func cellFill(_ cell: CalendarCell, stress: Double?, shape: RoundedRectangle) -> some View {
        if cell.isFuture {
            Color.clear
        } else if tab == .stress, let stress {
            shape.fill(Self.levelColor(stress).opacity(0.30))
        } else {
            shape.fill(StrandPalette.surfaceOverlay.opacity(0.5))
        }
    }

    /// Stress, Rest, Charge. A missing value keeps its slot empty so the other dots never shift.
    private func dots(_ cell: CalendarCell, stress: Double?) -> some View {
        HStack(spacing: NoopMetrics.spaceHalf + 1) {
            dot(stress.map(Self.levelColor))
            dot(cell.values.rest == nil ? nil : StrandPalette.restColor)
            dot(cell.values.charge.map(StrandPalette.recoveryColor))
        }
        .frame(height: NoopMetrics.space2)
    }

    private func dot(_ color: Color?) -> some View {
        Circle().fill(color ?? .clear).frame(width: NoopMetrics.space2, height: NoopMetrics.space2)
    }

    // MARK: Legend

    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: NoopMetrics.space3) { legendItems; Spacer(minLength: 0) }
            VStack(alignment: .leading, spacing: NoopMetrics.space1) { legendItems }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var legendItems: some View {
        if tab == .stress {
            legendItem(StressRamp.calm, Text("Low", tableName: "Fork"))
            legendItem(StressRamp.steady, Text("Medium", tableName: "Fork"))
            legendItem(StressRamp.tense, Text("High", tableName: "Fork"))
        } else {
            legendItem(LinearGradient(gradient: StressRamp.gradient, startPoint: .leading, endPoint: .trailing),
                       Text("Stress", tableName: "Fork"))
            legendItem(StrandPalette.restColor, Text(CalendarView.title(.rest)))
            legendItem(LinearGradient(gradient: StrandPalette.recoveryGradient, startPoint: .leading, endPoint: .trailing),
                       Text(CalendarView.title(.charge)))
        }
    }

    private func legendItem<S: ShapeStyle>(_ style: S, _ title: Text) -> some View {
        HStack(spacing: NoopMetrics.space1 + NoopMetrics.spaceHalf) {
            Circle().fill(style).frame(width: NoopMetrics.space2, height: NoopMetrics.space2)
            title
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    // MARK: Day detail

    private var detailCard: some View {
        let isToday = selectedDayKey == todayKey
        let values = calIndex.values(for: selectedDayKey)
        let stress = selectedDayKey > todayKey ? nil : stressIndex.byDay[selectedDayKey]
        let workouts = selectedWorkouts
        return NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                Text(CalendarMonthBuilder.dayTitle(dayKey: selectedDayKey, calendar: calendar, locale: locale))
                    .font(StrandFont.title2)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    detailRow(Text("Stress", tableName: "Fork"), color: stress.map(Self.levelColor),
                              value: stress.map { "\(StressCalendarModel.levelName(StressCalendarModel.level($0))) · \(StressTrace.formatLevel($0))" },
                              isToday: isToday)
                    Divider().overlay(StrandPalette.hairline)
                    detailRow(Text(CalendarView.title(.rest)), color: values.rest == nil ? nil : StrandPalette.restColor,
                              value: values.rest.map(percent), isToday: false)
                    Divider().overlay(StrandPalette.hairline)
                    detailRow(Text(CalendarView.title(.charge)), color: values.charge.map(StrandPalette.recoveryColor),
                              value: values.charge.map(percent), isToday: false)
                }
                if !workouts.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Workouts")
                            .strandOverline()
                            .accessibilityAddTraits(.isHeader)
                            .padding(.bottom, NoopMetrics.space1)
                        ForEach(Array(workouts.enumerated()), id: \.offset) { index, workout in
                            if index > 0 { Divider().overlay(StrandPalette.hairline) }
                            DayWorkoutRow(workout: workout) { detailTarget = WorkoutTarget(row: workout) }
                        }
                    }
                }
            }
        }
    }

    private var selectedWorkouts: [WorkoutRow] {
        guard let day = CalendarMonthBuilder.pickerDate(forDayKey: selectedDayKey, calendar: calendar) else { return [] }
        return DayWorkoutList.rows(monthWorkouts, onDayOf: day, now: Date(), calendar: calendar)
    }

    private func percent(_ value: Double) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    private func detailRow(_ title: Text, color: Color?, value: String?, isToday: Bool) -> some View {
        let empty = isToday ? String(localized: "No data yet", table: "Fork") : String(localized: "No data", table: "Fork")
        return HStack(spacing: NoopMetrics.space3) {
            Circle().fill(color ?? StrandPalette.hairline).frame(width: NoopMetrics.space2, height: NoopMetrics.space2)
                .accessibilityHidden(true)
            title
                .font(StrandFont.headline)
                .foregroundStyle(StrandPalette.textPrimary)
            Spacer(minLength: NoopMetrics.space2)
            Text(value ?? empty)
                .font(StrandFont.bodyNumber)
                .foregroundStyle(value == nil ? StrandPalette.textTertiary : StrandPalette.textPrimary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, NoopMetrics.space3)
        .accessibilityElement(children: .combine)
    }
}
#endif
