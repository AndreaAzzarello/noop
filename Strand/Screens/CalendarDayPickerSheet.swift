#if os(iOS)
import SwiftUI
import StrandDesign

// MARK: - Today day picker
//
// The sheet behind Today's date title. It shows the same ring calendar as Trends and reports the
// chosen day through Today's own day-picker binding, whose setter turns the date into a day offset and
// closes the sheet. Nothing here reads or writes anything beyond the shared, memoised day index.

/// The ring calendar as a bottom sheet that picks the day Today shows.
struct CalendarDayPickerSheet: View {
    /// Today's `dayPickerBinding`: reads the shown logical day, and writes back the picked one.
    @Binding var selection: Date

    @EnvironmentObject private var repo: Repository
    @ScopedAppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue

    @State private var index: CalendarIndex = .empty
    @State private var todayKey = Repository.logicalDayKey(Date())
    @State private var shownMonth: CalendarYearMonth?
    @State private var metric: CalendarMetric = .all
    @State private var calendar = CalendarMonthBuilder.calendar()
    @State private var showsInfo = false

    init(selection: Binding<Date>) {
        _selection = selection
        _shownMonth = State(initialValue: CalendarYearMonth(dayKey: Repository.localDayKey(selection.wrappedValue)))
    }

    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    var body: some View {
        ScrollView {
            CalendarMonthPanel(index: index, calendar: calendar, todayKey: todayKey, effortScale: effortScale,
                               shownMonth: $shownMonth, metric: $metric,
                               selectedDayKey: Repository.localDayKey(selection),
                               onSelectDay: pick,
                               onToday: { choose(CalendarMonthBuilder.pickerDate(forDayKey: todayKey, calendar: calendar)) },
                               onInfo: { showsInfo = true })
                .padding(NoopMetrics.cardInnerPadding)
        }
        .background(StrandPalette.surfaceBase)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Choose a day", tableName: "Fork"))
        .noopSheetPresentation(largeFirst: true)
        .sheet(isPresented: $showsInfo) { CalendarInfoSheet(context: .today) }
        .task(id: repo.refreshSeq) { await load() }
    }

    private func pick(_ cell: CalendarCell) {
        guard CalendarMonthBuilder.isSelectable(cell) else { return }
        choose(CalendarMonthBuilder.pickerDate(for: cell, calendar: calendar))
    }

    private func choose(_ date: Date?) {
        guard let date else { return }
        selection = date
    }

    /// Charge and Effort show at once from `repo.days`; Rest joins when the shared index is ready.
    private func load() async {
        calendar = CalendarMonthBuilder.calendar()
        todayKey = Repository.logicalDayKey(Date())
        if let hit = CalendarIndexMemo.shared.cached(for: repo) {
            index = hit
            return
        }
        if index.byDay.isEmpty { index = CalendarIndex.build(days: repo.days, rest: [], revision: -1) }
        let built = await CalendarIndexMemo.shared.index(for: repo)
        guard !Task.isCancelled else { return }
        index = built
    }
}
#endif
