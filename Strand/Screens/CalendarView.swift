import SwiftUI
import StrandDesign
import WhoopStore

// MARK: - Calendar
//
// Read-only month view of the three daily scores. Charge and Effort come straight from `repo.days`
// (no query); Rest comes from ONE `exploreSeries("sleep_performance", "my-whoop")` per data refresh.
// The day index is built off the main actor once per `refreshSeq`, and only the shown month and its
// neighbours stay memoised. No timers, no writes, no rescoring.

struct CalendarView: View {
    @EnvironmentObject var repo: Repository
    @ScopedAppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var index: CalendarIndex = .empty
    @State private var todayKey = Repository.logicalDayKey(Date())
    @State private var shownMonth: CalendarYearMonth?
    @State private var metric: CalendarMetric = .all
    @State private var calendar = CalendarMonthBuilder.calendar()
    @State private var selectedCell: CalendarCell?
    @State private var showsInfo = false
    /// Metric chosen in the day sheet; pushed once the sheet has finished dismissing.
    @State private var pendingMetricKey: String?
    @State private var openMetricKey: String?
    @State private var showsMetric = false

    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    var body: some View {
        ScreenScaffold(title: "Calendar", topBackground: liquidScaffoldSky()) {
            CalendarMonthPanel(index: index, calendar: calendar, todayKey: todayKey, effortScale: effortScale,
                               shownMonth: $shownMonth, metric: $metric, selectedDayKey: nil,
                               onSelectDay: { selectedCell = $0 },
                               onToday: showCurrentMonth,
                               onInfo: { showsInfo = true })
        }
        .task(id: repo.refreshSeq) { await loadIndex() }
        .sheet(item: $selectedCell, onDismiss: openPendingMetric) { cell in
            CalendarDaySheet(cell: cell, month: CalendarYearMonth(dayKey: cell.dayKey) ?? currentMonth,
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

    /// The month the panel shows, resolved the way the panel resolves it.
    private var currentMonth: CalendarYearMonth {
        let range = CalendarMonthBuilder.monthRange(earliestDay: index.earliestDay, todayKey: todayKey)
        return shownMonth.map { min(max($0, range.lowerBound), range.upperBound) } ?? range.upperBound
    }

    private func showCurrentMonth() {
        if reduceMotion {
            shownMonth = nil
        } else {
            withAnimation(.easeInOut(duration: StrandMotion.durationFast)) { shownMonth = nil }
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
        let built = await CalendarIndexMemo.shared.index(for: repo)
        guard !Task.isCancelled else { return }
        calendar = CalendarMonthBuilder.calendar()
        todayKey = Repository.logicalDayKey(Date())
        index = built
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
