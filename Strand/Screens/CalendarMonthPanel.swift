import SwiftUI
import StrandDesign
import WhoopStore

// MARK: - Calendar month panel
//
// The month header, metric tabs, ring grid and footer of the Calendar, shared by the Trends screen
// (`CalendarView`) and the Today day picker. It owns only view state (month memo, swipe); the index,
// the shown month and the metric come from the presenter, and every tap is reported through a closure.

/// Month memo. A plain reference so reading it in `body` neither publishes nor invalidates.
///
/// Rebuilds when the index revision, the calendar's first weekday or today's key changes, so a data
/// refresh never serves a month drawn from the previous index.
final class CalendarMonthCache {
    private var months: [CalendarYearMonth: CalendarMonth] = [:]
    private var stamp: String = ""

    func reset() { months.removeAll() }

    func month(_ m: CalendarYearMonth, calendar: Calendar, index: CalendarIndex, todayKey: String) -> CalendarMonth {
        let current = "\(index.revision)|\(calendar.firstWeekday)|\(todayKey)"
        if current != stamp {
            months.removeAll()
            stamp = current
        }
        if let hit = months[m] { return hit }
        let built = CalendarMonthBuilder.build(month: m, calendar: calendar, index: index, todayKey: todayKey)
        months = months.filter { abs(($0.key.year - m.year) * 12 + $0.key.month - m.month) <= 1 }
        months[m] = built
        return built
    }
}

/// The shared day index. Charge and Effort come straight from `repo.days` (no query); Rest comes from
/// ONE `exploreSeries` read per data refresh (`repo.refreshSeq`). Every screen that shows the calendar
/// reads this, so opening it again without new data costs nothing. The build runs off the main actor
/// and nothing is written.
@MainActor
final class CalendarIndexMemo {
    static let shared = CalendarIndexMemo()

    private var seq: Int?
    private var cached: CalendarIndex = .empty
    private var inFlight: (seq: Int, task: Task<CalendarIndex, Never>)?

    /// The memoised index when it was built from `repo`'s current data, with no work and no await.
    func cached(for repo: Repository) -> CalendarIndex? { seq == repo.refreshSeq ? cached : nil }

    /// The index for `repo`'s current data. Concurrent callers for one `refreshSeq` share one load.
    func index(for repo: Repository) async -> CalendarIndex {
        let current = repo.refreshSeq
        if seq == current {
            ForkEnergyCounters.shared.note(.calendarIndexMemoHit) // fork-perf: TEMP
            return cached
        }
        if let flight = inFlight, flight.seq == current { return await flight.task.value }
        let days = repo.days
        let forkStart = Date() // fork-perf: TEMP
        ForkEnergyCounters.shared.note(.calendarIndexLoad) // fork-perf: TEMP
        let task = Task { () -> CalendarIndex in
            let rest = await repo.exploreSeries(key: HeroRingMetric.rest, source: "my-whoop")
            return await Task.detached(priority: .utility) {
                CalendarIndex.build(days: days, rest: rest, revision: current)
            }.value
        }
        inFlight = (current, task)
        let built = await task.value
        ForkEnergyCounters.shared.note(.calendarIndexLoadMs, by: Int(Date().timeIntervalSince(forkStart) * 1000)) // fork-perf: TEMP
        if inFlight?.seq == current { inFlight = nil }
        // A newer refresh may have started meanwhile; keep only the latest result.
        if seq == nil || current >= (seq ?? 0) {
            seq = current
            cached = built
        }
        return built
    }
}

/// How much room the panel takes. `compact` is the Trends calendar and stays exactly as it was; `roomy` is
/// Today's day picker: larger cells and rings, Today and the legend button in the header, a month summary
/// line and a colour legend under the grid.
enum CalendarPanelStyle {
    case compact, roomy
}

/// One month of the Calendar with its header, metric tabs and footer.
struct CalendarMonthPanel: View {
    let index: CalendarIndex
    let calendar: Calendar
    let todayKey: String
    let effortScale: EffortScale
    @Binding var shownMonth: CalendarYearMonth?
    @Binding var metric: CalendarMetric
    /// The day to highlight, or nil where nothing is selected (Trends).
    let selectedDayKey: String?
    let onSelectDay: (CalendarCell) -> Void
    let onToday: () -> Void
    let onInfo: () -> Void
    var style: CalendarPanelStyle = .compact

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @State private var cache = CalendarMonthCache()

    private var isRoomy: Bool { style == .roomy }
    private var cellHeight: CGFloat { isRoomy ? NoopMetrics.calendarCellHeightRoomy : NoopMetrics.calendarCellHeight }
    private var markDiameter: CGFloat {
        isRoomy ? NoopMetrics.calendarStackedRingDiameterRoomy : NoopMetrics.calendarStackedRingDiameter
    }
    private var markStroke: CGFloat { isRoomy ? NoopMetrics.calendarRingStrokeRoomy : NoopMetrics.calendarRingStroke }

    private var range: ClosedRange<CalendarYearMonth> {
        CalendarMonthBuilder.monthRange(earliestDay: index.earliestDay, todayKey: todayKey,
                                        including: selectedDayKey.flatMap(CalendarYearMonth.init(dayKey:)))
    }
    private var month: CalendarYearMonth { shownMonth.map { min(max($0, range.lowerBound), range.upperBound) } ?? range.upperBound }

    var body: some View {
        // Reading order for VoiceOver follows the tree: header, month summary, filter, grid, legend.
        VStack(alignment: .leading, spacing: isRoomy ? NoopMetrics.cardInnerSpacing : NoopMetrics.sectionGap) {
            if isRoomy { roomyHeader } else { monthHeader }
            if isRoomy { summaryLine }
            SegmentedPillControl(CalendarMetric.allCases, selection: $metric,
                                 adaptsToAvailableWidth: true, label: CalendarView.title)
            NoopCard {
                VStack(spacing: NoopMetrics.space2) {
                    weekdayRow
                    grid
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            if isRoomy {
                if metric == .all { legend }
            } else {
                footer
            }
        }
    }

    // MARK: Header

    /// One row (month menu, then arrows) while it fits; at the largest text sizes the arrows drop
    /// under the month so neither is clipped.
    private var monthHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: NoopMetrics.space2) {
                monthMenu.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: NoopMetrics.space2)
                arrows
            }
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                monthMenu
                HStack(spacing: NoopMetrics.space2) {
                    Spacer(minLength: 0)
                    arrows
                }
            }
        }
    }

    /// The roomy header: month menu, Today, the legend button and the month arrows. One row while it
    /// fits; then the month on its own line with the rest under it; then, at the largest text sizes, each
    /// group on its own line so nothing is clipped. Every layout keeps the same reading order.
    private var roomyHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: NoopMetrics.space2) {
                monthMenu.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: NoopMetrics.space2)
                todayButton
                infoButton
                arrows
            }
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                monthMenu
                HStack(spacing: NoopMetrics.space2) {
                    todayButton
                    infoButton
                    Spacer(minLength: NoopMetrics.space2)
                    arrows
                }
            }
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                monthMenu
                HStack(spacing: NoopMetrics.space2) {
                    todayButton
                    infoButton
                    Spacer(minLength: 0)
                }
                HStack(spacing: NoopMetrics.space2) {
                    Spacer(minLength: 0)
                    arrows
                }
            }
        }
    }

    /// Selects today (Today's own picker closes on it). A text button at least 44 pt each way, never
    /// truncated: at large sizes the header moves it to another line instead.
    private var todayButton: some View {
        Button { onToday() } label: {
            Text("Today")
                .font(StrandFont.headline)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, NoopMetrics.space2)
                .frame(minWidth: NoopMetrics.minTouchTarget, minHeight: NoopMetrics.minTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(todayIsDisabled ? StrandPalette.textTertiary : StrandPalette.accent)
        .disabled(todayIsDisabled)
    }

    /// The month's headline from the values already behind the grid, in the chosen filter's metric.
    private var summaryLine: some View {
        let summary = CalendarMonthBuilder.summary(month: month, index: index, metric: metric, todayKey: todayKey)
        return Text(CalendarMonthBuilder.summaryText(summary, metric: metric, effortScale: effortScale, locale: locale))
            .font(StrandFont.caption)
            .foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What the three rings are, shown under the grid for "All": the same order as the stacked mark, outside
    /// in. It reads as one VoiceOver element with the legend sheet's own sentence.
    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: NoopMetrics.space3) {
                legendItem(.charge, Self.chargeLegendStyle)
                legendItem(.effort, StrandPalette.effortColor)
                legendItem(.rest, StrandPalette.restColor)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                legendItem(.charge, Self.chargeLegendStyle)
                legendItem(.effort, StrandPalette.effortColor)
                legendItem(.rest, StrandPalette.restColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("All shows three rings: Charge outside, Effort in the middle, Rest inside. A missing ring means that score is missing for the day.", tableName: "Fork"))
    }

    /// The Charge dot follows the recovery scale (red to green) instead of one fixed colour, because the
    /// roomy rings now take each day's real Charge colour. The scale comes from the same palette as Today.
    private static var chargeLegendStyle: LinearGradient {
        LinearGradient(gradient: StrandPalette.recoveryGradient, startPoint: .leading, endPoint: .trailing)
    }

    private func legendItem<S: ShapeStyle>(_ metric: CalendarMetric, _ style: S) -> some View {
        HStack(spacing: NoopMetrics.space1 + NoopMetrics.spaceHalf) {
            Circle()
                .fill(style)
                .frame(width: NoopMetrics.space2, height: NoopMetrics.space2)
            Text(CalendarView.title(metric))
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var arrows: some View {
        HStack(spacing: NoopMetrics.space2) {
            arrow("chevron.left", label: Text("Previous month", tableName: "Fork"), delta: -1)
            arrow("chevron.right", label: Text("Next month", tableName: "Fork"), delta: 1)
        }
    }

    private var monthMenu: some View {
        Menu {
            ForEach(Array(stride(from: range.upperBound.year, through: range.lowerBound.year, by: -1)), id: \.self) { year in
                Menu(String(year)) {
                    ForEach(months(in: year), id: \.self) { m in
                        Button(monthName(m, withYear: false)) { go(to: m) }
                    }
                }
            }
        } label: {
            HStack(spacing: NoopMetrics.space1) {
                Text(monthName(month, withYear: true))
                    .font(StrandFont.title2)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.down")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: NoopMetrics.minTouchTarget)
        }
        .accessibilityLabel(Text(monthName(month, withYear: true)))
        .accessibilityHint(Text("Choose month", tableName: "Fork"))
    }

    private func arrow(_ symbol: String, label: Text, delta: Int) -> some View {
        let target = CalendarMonthBuilder.step(month: month, by: delta, range: range)
        return Button { if let target { go(to: target) } } label: {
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

    private func months(in year: Int) -> [CalendarYearMonth] {
        (1...12).map { CalendarYearMonth(year: year, month: $0) }.filter { range.contains($0) }.reversed()
    }

    private func monthName(_ m: CalendarYearMonth, withYear: Bool) -> String {
        guard let d = CalendarMonthBuilder.date(m, day: 1, calendar: calendar) else { return "" }
        let style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar,
                                     timeZone: calendar.timeZone)
        return withYear ? d.formatted(style.month(.wide).year()) : d.formatted(style.month(.wide))
    }

    private func go(to m: CalendarYearMonth) {
        guard m != month else { return }
        if reduceMotion {
            shownMonth = m
        } else {
            withAnimation(.easeInOut(duration: StrandMotion.durationFast)) { shownMonth = m }
        }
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
        let shown = cache.month(month, calendar: calendar, index: index, todayKey: todayKey)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        return LazyVGrid(columns: columns, spacing: NoopMetrics.space1) {
            ForEach(0..<shown.leadingBlanks, id: \.self) { i in
                Color.clear.frame(height: cellHeight).id("blank-\(i)")
            }
            ForEach(shown.cells) { cell in
                dayCell(cell, month: shown.month)
            }
        }
        .id(shown.month)
        .transition(reduceMotion ? .identity : .opacity)
        .contentShape(Rectangle())
        // Simultaneous, not exclusive: an exclusive drag here wins over the enclosing ScrollView's pan and
        // freezes vertical scrolling whenever the finger starts on the grid.
        .simultaneousGesture(
            DragGesture(minimumDistance: NoopMetrics.space6)
                .onEnded { value in
                    let dx = value.translation.width
                    guard abs(dx) > abs(value.translation.height), abs(dx) > NoopMetrics.space10,
                          let target = CalendarMonthBuilder.step(month: month, by: dx < 0 ? 1 : -1, range: range)
                    else { return }
                    go(to: target)
                }
        )
    }

    @ViewBuilder
    private func dayCell(_ cell: CalendarCell, month: CalendarYearMonth) -> some View {
        if cell.isFuture {
            dayCellContent(cell, month: month)
        } else {
            Button { onSelectDay(cell) } label: { dayCellContent(cell, month: month) }
                .buttonStyle(TapOnlyPressStyle.plain)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(selectedDayKey == nil ? Text(verbatim: "")
                                   : Text("Shows this day's details", tableName: "Fork"))
        }
    }

    private func dayCellContent(_ cell: CalendarCell, month: CalendarYearMonth) -> some View {
        let isSelected = cell.dayKey == selectedDayKey
        let label = CalendarMonthBuilder.accessibilityLabel(
            cell: cell, month: month, metric: metric, calendar: calendar, locale: locale, effortScale: effortScale)
        return VStack(spacing: NoopMetrics.spaceHalf) {
            Text("\(cell.dayNumber)")
                .font(isRoomy ? StrandFont.bodyNumber : StrandFont.captionNumber)
                .foregroundStyle(cell.isToday ? StrandPalette.goldDeepText
                                 : (isRoomy ? StrandPalette.textPrimary : StrandPalette.textSecondary))
                .padding(.horizontal, NoopMetrics.space1 + NoopMetrics.spaceHalf)
                .background {
                    if cell.isToday { Capsule().fill(StrandPalette.accent) }
                }
            CalendarCellMark(values: cell.values, metric: metric, diameter: markDiameter, stroke: markStroke,
                             chargeFollowsScore: isRoomy)
        }
        .frame(maxWidth: .infinity, minHeight: cellHeight)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: NoopMetrics.space2, style: .continuous)
                    .fill(StrandPalette.surfaceOverlay)
                    .overlay {
                        RoundedRectangle(cornerRadius: NoopMetrics.space2, style: .continuous)
                            .strokeBorder(StrandPalette.accent, lineWidth: isRoomy ? 2 : 1.5)
                    }
            }
        }
        .contentShape(Rectangle())
        .opacity(cell.isFuture ? StrandPalette.disabledOpacity : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Text(label) }
    }

    // MARK: Footer

    /// In Trends "Today" only jumps to the current month, so it rests there. Where a day is selected it
    /// selects today, which is always a valid action.
    private var todayIsDisabled: Bool { selectedDayKey == nil && month == range.upperBound }

    private var footer: some View {
        HStack {
            Button { onToday() } label: {
                Text("Today")
                    .font(StrandFont.headline)
            }
            .buttonStyle(.plain)
            .frame(minHeight: NoopMetrics.minTouchTarget)
            .foregroundStyle(todayIsDisabled ? StrandPalette.textTertiary : StrandPalette.accent)
            .disabled(todayIsDisabled)
            Spacer()
            infoButton
        }
    }

    /// Opens the calendar legend. Shared by the compact footer and the roomy header.
    private var infoButton: some View {
        Button { onInfo() } label: {
            Image(systemName: "info.circle")
                .font(StrandFont.headline)
                .frame(width: NoopMetrics.minTouchTarget, height: NoopMetrics.minTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(StrandPalette.textSecondary)
        .accessibilityLabel(Text("About the calendar", tableName: "Fork"))
    }
}
