import SwiftUI
import StrandDesign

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

    var body: some View {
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
            Spacer(minLength: 0)
        }
        .padding(NoopMetrics.cardInnerPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(StrandPalette.surfaceBase)
        #if os(iOS)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        #else
        .frame(minWidth: NoopMetrics.editorSheetMinWidth)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        #endif
    }

    private var title: String {
        guard let d = CalendarMonthBuilder.date(month, day: cell.dayNumber, calendar: calendar) else { return cell.dayKey }
        let style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar,
                                     timeZone: calendar.timeZone)
        return d.formatted(style.weekday(.wide).day().month(.wide).year())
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
                Text(valueText(metric, value))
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

    private func valueText(_ metric: CalendarMetric, _ value: Double?) -> String {
        if metric == .effort, cell.isToday { return String(localized: "Effort in progress", table: "Fork") }
        guard let value else { return String(localized: "No data", table: "Fork") }
        switch metric {
        case .effort:
            let max = UnitFormatter.effortScaleMax(effortScale)
            return "\(UnitFormatter.effortDisplay(value, scale: effortScale)) \(String(localized: "of \(max)"))"
        default:
            return (value / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
        }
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
                    paragraph(Text("Tap a day to show it in Today.", tableName: "Fork"))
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
