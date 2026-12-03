import SwiftUI
import StrandDesign
import WhoopStore

// MARK: - Calendar
//
// Read-only month view of the three daily scores. Charge and Effort come straight from `repo.days`
// (no query); Rest comes from ONE `exploreSeries("sleep_performance", "my-whoop")` per data refresh.
// The day index is built off the main actor once per `refreshSeq`, and only the shown month and its
// neighbours stay memoised. No timers, no writes, no rescoring.

/// Month memo. A plain reference so reading it in `body` neither publishes nor invalidates.
final class CalendarMonthCache {
    private var months: [CalendarYearMonth: CalendarMonth] = [:]

    func reset() { months.removeAll() }

    func month(_ m: CalendarYearMonth, calendar: Calendar, index: CalendarIndex, todayKey: String) -> CalendarMonth {
        if let hit = months[m] { return hit }
        let built = CalendarMonthBuilder.build(month: m, calendar: calendar, index: index, todayKey: todayKey)
        months = months.filter { abs(($0.key.year - m.year) * 12 + $0.key.month - m.month) <= 1 }
        months[m] = built
        return built
    }
}

struct CalendarView: View {
    @EnvironmentObject var repo: Repository
    @ScopedAppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @State private var index: CalendarIndex = .empty
    @State private var todayKey = Repository.logicalDayKey(Date())
    @State private var shownMonth: CalendarYearMonth?
    @State private var metric: CalendarMetric = .all
    @State private var cache = CalendarMonthCache()
    @State private var calendar = CalendarMonthBuilder.calendar()
    @State private var selectedCell: CalendarCell?
    @State private var showsInfo = false
    /// Metric chosen in the day sheet; pushed once the sheet has finished dismissing.
    @State private var pendingMetricKey: String?
    @State private var openMetricKey: String?
    @State private var showsMetric = false

    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    private var range: ClosedRange<CalendarYearMonth> {
        CalendarMonthBuilder.monthRange(earliestDay: index.earliestDay, todayKey: todayKey)
    }
    private var month: CalendarYearMonth { shownMonth.map { min(max($0, range.lowerBound), range.upperBound) } ?? range.upperBound }

    var body: some View {
        ScreenScaffold(title: "Calendar", topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: NoopMetrics.sectionGap) {
                monthHeader
                SegmentedPillControl(CalendarMetric.allCases, selection: $metric,
                                     adaptsToAvailableWidth: true, label: Self.title)
                NoopCard {
                    VStack(spacing: NoopMetrics.space2) {
                        weekdayRow
                        grid
                    }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
                footer
            }
        }
        .task(id: repo.refreshSeq) { await loadIndex() }
        .sheet(item: $selectedCell, onDismiss: openPendingMetric) { cell in
            CalendarDaySheet(cell: cell, month: CalendarYearMonth(dayKey: cell.dayKey) ?? month,
                             calendar: calendar, effortScale: effortScale) { key in
                pendingMetricKey = key
                selectedCell = nil
            }
        }
        .sheet(isPresented: $showsInfo) { CalendarInfoSheet() }
        .navigationDestination(isPresented: $showsMetric) {
            if let key = openMetricKey { TabRouteMetricDestination(key: key) }
        }
    }

    private func openPendingMetric() {
        guard let key = pendingMetricKey else { return }
        pendingMetricKey = nil
        openMetricKey = key
        showsMetric = true
    }

    // MARK: Loading

    private func loadIndex() async {
        let days = repo.days
        let rest = await repo.exploreSeries(key: HeroRingMetric.rest, source: "my-whoop")
        let built = await Task.detached(priority: .utility) {
            CalendarIndex.build(days: days, rest: rest)
        }.value
        guard !Task.isCancelled else { return }
        cache.reset()
        calendar = CalendarMonthBuilder.calendar()
        todayKey = Repository.logicalDayKey(Date())
        index = built
    }

    // MARK: Header

    private var monthHeader: some View {
        HStack(spacing: NoopMetrics.space2) {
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
                    Image(systemName: "chevron.down")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(Text(monthName(month, withYear: true)))
            .accessibilityHint(Text("Choose month", tableName: "Fork"))
            Spacer(minLength: NoopMetrics.space2)
            arrow("chevron.left", label: Text("Previous month", tableName: "Fork"), delta: -1)
            arrow("chevron.right", label: Text("Next month", tableName: "Fork"), delta: 1)
        }
    }

    private func arrow(_ symbol: String, label: Text, delta: Int) -> some View {
        let target = CalendarMonthBuilder.step(month: month, by: delta, range: range)
        return Button { if let target { go(to: target) } } label: {
            Image(systemName: symbol)
                .font(StrandFont.headline)
                .frame(width: NoopMetrics.compactControlSize, height: NoopMetrics.compactControlSize)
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
                Color.clear.frame(height: NoopMetrics.calendarCellHeight).id("blank-\(i)")
            }
            ForEach(shown.cells) { cell in
                dayCell(cell, month: shown.month)
            }
        }
        .id(shown.month)
        .transition(.opacity)
        .contentShape(Rectangle())
        .gesture(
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
            Button { selectedCell = cell } label: { dayCellContent(cell, month: month) }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isButton)
        }
    }

    private func dayCellContent(_ cell: CalendarCell, month: CalendarYearMonth) -> some View {
        VStack(spacing: NoopMetrics.spaceHalf) {
            Text("\(cell.dayNumber)")
                .font(StrandFont.captionNumber)
                .foregroundStyle(cell.isToday ? StrandPalette.goldDeepText : StrandPalette.textSecondary)
                .padding(.horizontal, NoopMetrics.space1 + NoopMetrics.spaceHalf)
                .background {
                    if cell.isToday { Capsule().fill(StrandPalette.accent) }
                }
            CalendarCellMark(values: cell.values, metric: metric)
        }
        .frame(maxWidth: .infinity, minHeight: NoopMetrics.calendarCellHeight)
        .contentShape(Rectangle())
        .opacity(cell.isFuture ? StrandPalette.disabledOpacity : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(CalendarMonthBuilder.accessibilityLabel(
            cell: cell, month: month, metric: metric, calendar: calendar, locale: locale, effortScale: effortScale)))
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Button { go(to: range.upperBound) } label: {
                Text("Today")
                    .font(StrandFont.headline)
            }
            .buttonStyle(.plain)
            .foregroundStyle(month == range.upperBound ? StrandPalette.textTertiary : StrandPalette.accent)
            .disabled(month == range.upperBound)
            Spacer()
            Button { showsInfo = true } label: {
                Image(systemName: "info.circle")
                    .font(StrandFont.headline)
                    .frame(width: NoopMetrics.compactControlSize, height: NoopMetrics.compactControlSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(StrandPalette.textSecondary)
            .accessibilityLabel(Text("About the calendar", tableName: "Fork"))
        }
    }

    // MARK: Labels

    static func title(_ metric: CalendarMetric) -> String {
        switch metric {
        case .all: return String(localized: "All", table: "Fork", comment: "Calendar tab that shows Charge, Effort and Rest together.")
        case .charge: return String(localized: "Charge")
        case .effort: return String(localized: "Effort")
        case .rest: return String(localized: "Rest")
        }
    }
}
