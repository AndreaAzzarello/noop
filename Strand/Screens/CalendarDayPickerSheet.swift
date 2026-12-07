#if os(iOS)
import SwiftUI
import StrandDesign
import WhoopStore

// MARK: - Today day picker
//
// The sheet behind Today's date title. It shows the same ring calendar as Trends. A tap on a day only
// selects it and shows its detail underneath; "Show in Today" then reports the day through Today's own
// day-picker binding, whose setter turns the date into a day offset and closes the sheet. Nothing here
// reads or writes anything beyond the shared, memoised day index and the in-memory `repo.days`.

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
    /// The day whose detail is shown. Starts on the day Today shows; a tap moves it without closing.
    @State private var previewKey: String
    /// The stored row of `previewKey`, resolved once per selection or data refresh from `repo.days`.
    @State private var resolved: ResolvedDay?

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    /// A day's stored row, tagged with the key it was resolved for so a stale row is never drawn.
    private struct ResolvedDay {
        let key: String
        let daily: DailyMetric?
    }

    init(selection: Binding<Date>) {
        _selection = selection
        let key = Repository.localDayKey(selection.wrappedValue)
        _shownMonth = State(initialValue: CalendarYearMonth(dayKey: key))
        _previewKey = State(initialValue: key)
    }

    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    /// The day Today shows right now; "Show in Today" hides when the preview is already this day.
    private var shownKey: String { Repository.localDayKey(selection) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                CalendarMonthPanel(index: index, calendar: calendar, todayKey: todayKey, effortScale: effortScale,
                                   shownMonth: $shownMonth, metric: $metric,
                                   selectedDayKey: previewKey,
                                   onSelectDay: pick,
                                   onToday: { choose(CalendarMonthBuilder.pickerDate(forDayKey: todayKey, calendar: calendar)) },
                                   onInfo: { showsInfo = true },
                                   style: .roomy)
                dayDetail
            }
            .padding(NoopMetrics.cardInnerPadding)
        }
        // The button lives in a bottom inset, so the scroll content stops above it and its last row is never
        // covered, at any text size.
        .safeAreaInset(edge: .bottom, spacing: 0) { showInTodayBar }
        .background(StrandPalette.surfaceBase)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Choose a day", tableName: "Fork"))
        .noopSheetPresentation(largeFirst: true)
        .sheet(isPresented: $showsInfo) { CalendarInfoSheet(context: .today) }
        .task(id: repo.refreshSeq) { await load() }
    }

    /// The detail card and its "Show in Today" button, drawn once the day's row has been resolved.
    @ViewBuilder
    private var dayDetail: some View {
        if let resolved, resolved.key == previewKey {
            let title = CalendarMonthBuilder.dayTitle(dayKey: previewKey, calendar: calendar, locale: locale)
            CalendarDayDetail(
                model: CalendarDayDetailModel.build(values: index.values(for: previewKey), daily: resolved.daily,
                                                    metric: metric, isToday: previewKey == todayKey),
                dayKey: previewKey, title: title, effortScale: effortScale, locale: locale,
                typeSize: typeSize)
                .equatable()
        }
    }

    /// The pinned "Show in Today" button, hidden while the previewed day is the one Today already shows.
    @ViewBuilder
    private var showInTodayBar: some View {
        if let resolved, resolved.key == previewKey, previewKey != shownKey {
            let title = CalendarMonthBuilder.dayTitle(dayKey: previewKey, calendar: calendar, locale: locale)
            Button {
                choose(CalendarMonthBuilder.pickerDate(forDayKey: previewKey, calendar: calendar))
            } label: {
                Text("Show in Today", tableName: "Fork")
                    .frame(minHeight: NoopMetrics.minTouchTarget)
            }
            .buttonStyle(NoopPrimaryButtonStyle())
            .accessibilityLabel(Text("Show \(title) in Today", tableName: "Fork"))
            .padding(.horizontal, NoopMetrics.cardInnerPadding)
            .padding(.vertical, NoopMetrics.space3)
            .frame(maxWidth: .infinity)
            .background(StrandPalette.surfaceBase)
            .overlay(alignment: .top) { Rectangle().fill(StrandPalette.hairline).frame(height: 1) }
        }
    }

    private func pick(_ cell: CalendarCell) {
        guard CalendarMonthBuilder.isSelectable(cell) else { return }
        previewKey = cell.dayKey
        resolveDaily()
    }

    /// An in-memory lookup in `repo.days`; today's key follows the row Today itself resolves.
    private func resolveDaily() {
        let key = previewKey
        let row = key == todayKey
            ? (repo.today ?? repo.days.last(where: { $0.day == key }))
            : repo.days.last(where: { $0.day == key })
        resolved = ResolvedDay(key: key, daily: row)
    }

    private func choose(_ date: Date?) {
        guard let date else { return }
        selection = date
    }

    /// Charge and Effort show at once from `repo.days`; Rest joins when the shared index is ready.
    private func load() async {
        calendar = CalendarMonthBuilder.calendar()
        todayKey = Repository.logicalDayKey(Date())
        resolveDaily()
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

/// The selected day's scores, sleep and workout count. Static rows: nothing here navigates. `Equatable`
/// so a re-render of the sheet that changes none of its inputs leaves it alone.
private struct CalendarDayDetail: View, Equatable {
    let model: CalendarDayDetailModel
    let dayKey: String
    let title: String
    let effortScale: EffortScale
    let locale: Locale
    /// Passed in (not read from the environment) so it takes part in `==` and a size change redraws.
    let typeSize: DynamicTypeSize

    var body: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                Text(title)
                    .font(StrandFont.title2)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if model.isEmpty {
                    Text("No data for this day", tableName: "Fork")
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textTertiary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(model.metrics.enumerated()), id: \.element) { offset, metric in
                            if offset > 0 { Divider().overlay(StrandPalette.hairline) }
                            scoreRow(metric)
                        }
                        if let minutes = model.sleepMinutes {
                            Divider().overlay(StrandPalette.hairline)
                            plainRow(Text("Sleep"), value: CalendarDayDetailModel.sleepText(minutes: minutes))
                        }
                        if let count = model.workoutCount {
                            Divider().overlay(StrandPalette.hairline)
                            // A plural-varied string ("1 workout" / "%lld workouts"); VoiceOver reads it as drawn.
                            Text("\(count) workouts", tableName: "Fork")
                                .font(StrandFont.headline)
                                .foregroundStyle(StrandPalette.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, NoopMetrics.space3)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func scoreRow(_ metric: CalendarMetric) -> some View {
        let value = model.values.value(for: metric)
        let cell = CalendarCell(dayKey: dayKey, dayNumber: Int(dayKey.suffix(2)) ?? 0, values: model.values,
                                isToday: model.isToday, isFuture: false)
        let isMuted = value == nil && !(metric == .effort && model.isToday)
        return detailRow(
            lead: {
                CalendarRing(fraction: value.map { CalendarMonthBuilder.fraction($0, metric: metric) },
                             color: CalendarCellMark.color(metric, value: value))
            },
            name: Text(CalendarView.title(metric)),
            value: Text(CalendarMonthBuilder.valueText(metric, value: value, isToday: model.isToday,
                                                       effortScale: effortScale, locale: locale)),
            valueColor: isMuted ? StrandPalette.textTertiary : StrandPalette.textPrimary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(CalendarMonthBuilder.valuePhrase(metric, cell: cell, effortScale: effortScale)
            ?? "\(CalendarView.title(metric)), \(String(localized: "No data", table: "Fork"))"))
    }

    private func plainRow(_ name: Text, value: String) -> some View {
        detailRow(lead: { EmptyView() }, name: name, value: Text(value), valueColor: StrandPalette.textPrimary)
            .accessibilityElement(children: .combine)
    }

    /// One row: mark, name, value on a line; at accessibility text sizes the value drops under the name,
    /// so nothing truncates or overlaps. The score rows and the Sleep row share it.
    private func detailRow<Lead: View>(@ViewBuilder lead: () -> Lead, name: Text, value: Text,
                                       valueColor: Color) -> some View {
        let nameText = name
            .font(StrandFont.headline)
            .foregroundStyle(StrandPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
        let valueText = value
            .font(StrandFont.bodyNumber)
            .foregroundStyle(valueColor)
            .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
            .fixedSize(horizontal: false, vertical: true)
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                    HStack(spacing: NoopMetrics.space3) { lead(); nameText }
                    valueText
                }
            } else {
                HStack(spacing: NoopMetrics.space3) {
                    lead()
                    nameText
                    Spacer(minLength: NoopMetrics.space2)
                    valueText
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, NoopMetrics.space3)
    }

    static func == (lhs: CalendarDayDetail, rhs: CalendarDayDetail) -> Bool {
        lhs.model == rhs.model && lhs.dayKey == rhs.dayKey && lhs.title == rhs.title
            && lhs.effortScale == rhs.effortScale && lhs.locale == rhs.locale && lhs.typeSize == rhs.typeSize
    }
}
#endif
