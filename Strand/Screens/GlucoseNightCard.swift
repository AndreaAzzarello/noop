#if os(iOS)
import SwiftUI
import StrandDesign
import WhoopStore

/// fork: last night's Dexcom glucose on Today (informational only), shown right after the glucose card: the share of
/// readings in the target range, the lowest and highest real reading, and how much the readings swung (the coefficient
/// of variation). The night is the one the Night card shows (`NightSummary.lastNightSpan`), so the two cannot disagree.
///
/// Reads the on-device archive, never Dexcom. Coverage is always stated, a night with fewer than 12 readings shows no
/// figures, and one under 70% of the expected readings is flagged incomplete. Nothing is interpolated or scored.
struct GlucoseNightCard: View {

    @EnvironmentObject private var repo: Repository
    @ObservedObject private var store = DexcomGlucoseStore.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ScopedAppStorage(DexcomPrefs.unitKey) private var unitRaw = GlucoseUnit.mgdl.rawValue
    @ScopedAppStorage(DexcomPrefs.targetLowKey) private var targetLow = DexcomPrefs.defaultTargetLow
    @ScopedAppStorage(DexcomPrefs.targetHighKey) private var targetHigh = DexcomPrefs.defaultTargetHigh

    @ScaledMetric(relativeTo: .largeTitle) private var valueSize: CGFloat = 36

    @State private var analysis: GlucoseContextModel.NightAnalysis?
    @State private var readings: [GlucoseReading] = []
    @State private var showVariabilityInfo = false

    private struct LoadKey: Hashable {
        let newestEnd: Int?
        let sessions: Int
        let figuresDay: String?
        let fetch: Date?
    }

    private var loadKey: LoadKey {
        LoadKey(newestEnd: repo.sleeps.map(\.endTs).max(), sessions: repo.sleeps.count,
                figuresDay: repo.today?.day, fetch: store.lastFetch)
    }

    var body: some View {
        // Not a Group: empty, it has no child to carry the `.task`, so nothing would load.
        VStack(spacing: 0) {
            if let analysis { card(analysis) }
        }
        .task(id: loadKey) { await load() }
    }

    private var unit: GlucoseUnit { GlucoseUnit(rawValue: unitRaw) ?? .mgdl }
    private var targets: ClosedRange<Int> { DexcomPrefs.clampedTargets(low: targetLow, high: targetHigh) }

    private func load() async {
        let now = Date()
        let nowTs = Int(now.timeIntervalSince1970)
        let recent = await repo.allSleepSessions(days: 2).filter { $0.endTs > nowTs - 36 * 3600 }
        let habitual = await repo.habitualMidsleepSec()
        guard !Task.isCancelled else { return }
        guard let span = NightSummary.lastNightSpan(recent: recent, habitualMidsleepSec: habitual, now: now) else {
            analysis = nil
            return
        }
        let wakeDay = Repository.dayString(Date(timeIntervalSince1970: Double(span.end)))
        // The same rule as the Night card: a sleep that did not end today is not "last night".
        guard NightSummary.sleepCountsToday(wakeTs: span.end, wakeDay: wakeDay, figuresDay: repo.today?.day, now: now) else {
            analysis = nil
            return
        }
        let archived = await store.archivedReadings(from: Date(timeIntervalSince1970: Double(span.start)),
                                                    to: Date(timeIntervalSince1970: Double(span.end)))
        guard !Task.isCancelled else { return }
        readings = archived
        analysis = GlucoseContextModel.analyseNight(readings: archived, startTs: span.start, endTs: span.end, targets: targets)
    }

    // MARK: Card

    private func card(_ a: GlucoseContextModel.NightAnalysis) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                header(a)
                Text(verbatim: Self.spanLine(a))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let stats = a.stats {
                    summary(a, stats)
                } else {
                    Text("Not enough data: \(a.readingCount) readings between \(Self.time(a.span.lowerBound)) and \(Self.time(a.span.upperBound)), at least \(GlucoseContextModel.nightMinimumReadings) are needed.", tableName: "Fork")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(Text(verbatim: Self.spokenInsufficient(a)))
                }
                if a.readingCount > 0 {
                    GlucoseChart(points: GlucoseChartModel.points(readings, in: a.span), window: a.span, band: nil,
                                 targets: targets, unit: unit, accessibilityLabel: Self.spokenChart(a, unit: unit))
                    Text("Based on \(a.coveragePercent)% of the expected readings. Gaps stay empty, nothing is filled in.", tableName: "Fork")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Informational only: confirm in the Dexcom app before any treatment decision.", tableName: "Fork")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .alert(String(localized: "What is variability?", table: "Fork"), isPresented: $showVariabilityInfo) {
            Button(String(localized: "Close", table: "Fork"), role: .cancel) {}
        } message: {
            Text("Variability is how much the readings swing compared with their average: the standard deviation divided by the mean, as a percentage. It does not depend on the unit or on the average level, so nights can be compared. It is not a score and carries no advice.", tableName: "Fork")
        }
    }

    private func header(_ a: GlucoseContextModel.NightAnalysis) -> some View {
        HStack(alignment: .center, spacing: NoopMetrics.space2) {
            Text("Glucose last night", tableName: "Fork")
                .textCase(.uppercase)
                .font(StrandFont.overline).tracking(1.6)
                .foregroundStyle(StrandPalette.textTertiary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: NoopMetrics.space2)
            if a.isIncomplete && a.readingCount > 0 {
                StatePill(LocalizedStringKey(String(localized: "Incomplete data (\(a.coveragePercent)%)", table: "Fork",
                                                    comment: "Glucose last night: fewer than 70 percent of the expected readings.")),
                          tone: .warning)
            }
        }
    }

    private func summary(_ a: GlucoseContextModel.NightAnalysis, _ s: GlucoseContextModel.NightStats) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: NoopMetrics.space3))
            : AnyLayout(HStackLayout(alignment: .top, spacing: NoopMetrics.space3))
        return VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space2) {
                    Text(verbatim: "\(s.inRangePercent)%")
                        .font(StrandFont.number(valueSize))
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("in range", tableName: "Fork")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
                layout {
                    stat(title: "Minimum", value: Self.value(s.minimum, unit: unit))
                    stat(title: "Maximum", value: Self.value(s.maximum, unit: unit))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: Self.spokenSummary(a, s, unit: unit)))
            HStack(alignment: .center, spacing: NoopMetrics.space2) {
                stat(title: "Variability", value: "\(Int(s.variabilityPercent.rounded()))%")
                Button { showVariabilityInfo = true } label: {
                    Image(systemName: "info.circle")
                        .font(StrandFont.body)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("What is variability?", tableName: "Fork"))
            }
        }
    }

    private func stat(title: String.LocalizationValue, value: String) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            Text(verbatim: String(localized: title, table: "Fork"))
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
            Text(verbatim: value)
                .font(StrandFont.bodyNumber)
                .foregroundStyle(StrandPalette.textPrimary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Wording

    private static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    static func spanLine(_ a: GlucoseContextModel.NightAnalysis) -> String {
        "\(time(a.span.lowerBound))–\(time(a.span.upperBound))"
    }

    /// "142 mg/dL", or "Low" / "High" beyond the sensor's numeric range.
    static func value(_ r: GlucoseReading, unit: GlucoseUnit) -> String {
        let v = GlucoseChartModel.displayValue(r.mgdl, unit: unit)
        return GlucoseChartModel.isNumeric(r.mgdl) ? "\(v) \(unit.symbol)" : v
    }

    private static func spoken(_ r: GlucoseReading, unit: GlucoseUnit) -> String {
        let v = GlucoseChartModel.displayValue(r.mgdl, unit: unit)
        return GlucoseChartModel.isNumeric(r.mgdl) ? "\(v) \(GlucoseChartModel.spokenUnit(unit))" : v
    }

    /// "Last night 23:40 to 07:10: 84% in range, minimum 70, maximum 150, variability 18%, data 92%".
    static func spokenSummary(_ a: GlucoseContextModel.NightAnalysis, _ s: GlucoseContextModel.NightStats, unit: GlucoseUnit) -> String {
        String(localized: "Last night \(time(a.span.lowerBound)) to \(time(a.span.upperBound)): \(s.inRangePercent)% in range, minimum \(spoken(s.minimum, unit: unit)), maximum \(spoken(s.maximum, unit: unit)), variability \(Int(s.variabilityPercent.rounded()))%, data \(a.coveragePercent)%",
               table: "Fork", comment: "VoiceOver: last night's glucose summary. Span start and end, share in range, lowest and highest value, variability, share of expected readings present.")
    }

    static func spokenInsufficient(_ a: GlucoseContextModel.NightAnalysis) -> String {
        String(localized: "Last night \(time(a.span.lowerBound)) to \(time(a.span.upperBound)): not enough data, \(a.readingCount) readings",
               table: "Fork", comment: "VoiceOver: last night's glucose has too few readings for any figure.")
    }

    static func spokenChart(_ a: GlucoseContextModel.NightAnalysis, unit: GlucoseUnit) -> String {
        String(localized: "Glucose chart, last night \(time(a.span.lowerBound)) to \(time(a.span.upperBound)), data \(a.coveragePercent)%",
               table: "Fork", comment: "VoiceOver: the chart of last night's glucose. Span start and end, share of expected readings present.")
    }
}
#endif
