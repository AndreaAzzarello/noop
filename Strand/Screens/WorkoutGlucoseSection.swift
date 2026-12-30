#if os(iOS)
import SwiftUI
import StrandDesign
import WhoopStore

/// fork: Dexcom glucose around one workout (informational only): the hour before the start to two hours after the end,
/// with the workout shaded, the lowest and highest real reading, and when it came back near its pre-workout level.
///
/// Reads the on-device archive once per workout and per fetch; it asks Dexcom nothing. Coverage and gaps are always
/// stated, a missing reading is never interpolated, and the window is stopped at now while the two hours are still running.
struct WorkoutGlucoseSection: View {

    let row: WorkoutRow

    @ObservedObject private var store = DexcomGlucoseStore.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ScopedAppStorage(DexcomPrefs.enabledKey) private var enabled = false
    @ScopedAppStorage(DexcomPrefs.unitKey) private var unitRaw = GlucoseUnit.mgdl.rawValue
    @ScopedAppStorage(DexcomPrefs.targetLowKey) private var targetLow = DexcomPrefs.defaultTargetLow
    @ScopedAppStorage(DexcomPrefs.targetHighKey) private var targetHigh = DexcomPrefs.defaultTargetHigh

    @State private var analysis: GlucoseContextModel.WorkoutAnalysis?

    private struct LoadKey: Hashable {
        let start: Int
        let end: Int
        let fetch: Date?
    }

    var body: some View {
        if DexcomPrefs.showsCard(enabled: enabled, linked: store.isLinked) {
            // Not a Group: empty, it has no child to carry the `.task`, so nothing would load.
            VStack(spacing: 0) {
                if let analysis { card(analysis) }
            }
            .task(id: LoadKey(start: row.startTs, end: row.endTs, fetch: store.lastFetch)) { await load() }
        }
    }

    private var unit: GlucoseUnit { GlucoseUnit(rawValue: unitRaw) ?? .mgdl }
    private var targets: ClosedRange<Int> { DexcomPrefs.clampedTargets(low: targetLow, high: targetHigh) }

    private func load() async {
        let now = Date()
        guard let w = GlucoseContextModel.workoutWindow(startTs: row.startTs, endTs: row.endTs, now: now) else {
            analysis = nil
            return
        }
        let readings = await store.archivedReadings(from: w.window.lowerBound, to: w.window.upperBound)
        guard !Task.isCancelled else { return }
        analysis = GlucoseContextModel.analyseWorkout(startTs: row.startTs, endTs: row.endTs, readings: readings, now: now)
    }

    // MARK: Card

    private func card(_ a: GlucoseContextModel.WorkoutAnalysis) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                Text("Glucose around the workout", tableName: "Fork")
                    .textCase(.uppercase)
                    .font(StrandFont.overline).tracking(1.6)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: Self.windowLine(a))
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if a.readings.isEmpty {
                    Text("No Dexcom readings in this window. NOOP collects them only while the app is open and cannot recover more than 24 hours.", tableName: "Fork")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    let points = GlucoseChartModel.points(a.readings, in: a.window)
                    GlucoseChart(points: points, window: a.window, band: workoutBand(a), targets: targets, unit: unit,
                                 accessibilityLabel: Self.spokenSummary(a, unit: unit))
                    if let coverage = a.coveragePercent, coverage < 100 {
                        Text("Partial data: \(coverage)% of the expected readings. Gaps stay empty, nothing is filled in.", tableName: "Fork")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.statusWarning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    stats(a)
                    Text("Back to baseline: the first time after the end that 3 readings in a row (about 15 min) stay within \(Self.toleranceText(unit)) of the median of the hour before the start.", tableName: "Fork")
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
    }

    private func workoutBand(_ a: GlucoseContextModel.WorkoutAnalysis) -> ClosedRange<Date> {
        let start = Date(timeIntervalSince1970: Double(row.startTs))
        let end = Date(timeIntervalSince1970: Double(row.endTs))
        return max(start, a.window.lowerBound)...min(end, a.window.upperBound)
    }

    private func stats(_ a: GlucoseContextModel.WorkoutAnalysis) -> some View {
        // At accessibility sizes three columns no longer fit: they stack.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: NoopMetrics.space3))
            : AnyLayout(HStackLayout(alignment: .top, spacing: NoopMetrics.space3))
        return layout {
            stat(title: "Minimum", value: a.minimum.map { Self.valueAtTime($0, unit: unit) } ?? "–")
            stat(title: "Maximum", value: a.maximum.map { Self.valueAtTime($0, unit: unit) } ?? "–")
            stat(title: "Back to baseline", value: Self.recoveryText(a.recovery))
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
        .accessibilityElement(children: .combine)
    }

    // MARK: Wording

    private static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    static func windowLine(_ a: GlucoseContextModel.WorkoutAnalysis) -> String {
        let base = String(localized: "\(time(a.window.lowerBound)) to \(time(a.window.upperBound)) · 1 h before the start, 2 h after the end",
                          table: "Fork", comment: "Workout glucose: the window shown. Two clock times.")
        guard a.windowIsOpen else { return base }
        return base + " " + String(localized: "Window still open: readings up to now.", table: "Fork",
                                   comment: "Workout glucose: two hours after the end have not passed yet.")
    }

    /// "142 mg/dL at 18:40", or "Low at 18:40" beyond the sensor's numeric range.
    static func valueAtTime(_ r: GlucoseReading, unit: GlucoseUnit) -> String {
        let value = GlucoseChartModel.displayValue(r.mgdl, unit: unit)
        let amount = GlucoseChartModel.isNumeric(r.mgdl) ? "\(value) \(unit.symbol)" : value
        return String(localized: "\(amount) at \(time(r.date))", table: "Fork",
                      comment: "Glucose value and the clock time it was read. Example: 142 mg/dL at 18:40.")
    }

    static func toleranceText(_ unit: GlucoseUnit) -> String {
        "\(unit.format(Int(GlucoseContextModel.returnToleranceMgdl))) \(unit.symbol)"
    }

    static func recoveryText(_ r: GlucoseContextModel.Recovery) -> String {
        switch r {
        case .returned(let minutes):
            return String(localized: "+\(minutes) min after the end", table: "Fork", comment: "Workout glucose: minutes from the end of the workout to the return to baseline.")
        case .notReturned:
            return String(localized: "Not back within 2 h", table: "Fork", comment: "Workout glucose: no return to baseline within two hours of the end.")
        case .missingData:
            return String(localized: "Not computable (missing data)", table: "Fork", comment: "Workout glucose: gaps hide whether glucose returned to baseline.")
        case .noBaseline:
            return String(localized: "Not computable (needs 6 readings in the hour before)", table: "Fork", comment: "Workout glucose: too few readings before the start for a baseline.")
        case .windowOpen:
            return String(localized: "Still open", table: "Fork", comment: "Workout glucose: the two hours after the end are still running.")
        }
    }

    static func recoverySpoken(_ r: GlucoseContextModel.Recovery) -> String {
        switch r {
        case .returned(let minutes):
            return String(localized: "back to baseline \(minutes) minutes after the end", table: "Fork", comment: "VoiceOver: workout glucose returned to baseline.")
        case .notReturned:
            return String(localized: "not back to baseline within 2 hours", table: "Fork", comment: "VoiceOver: workout glucose did not return to baseline.")
        case .missingData, .noBaseline:
            return String(localized: "return to baseline not computable", table: "Fork", comment: "VoiceOver: workout glucose return to baseline cannot be computed.")
        case .windowOpen:
            return String(localized: "window still open", table: "Fork", comment: "VoiceOver: the two hours after the workout are still running.")
        }
    }

    /// "Glucose from 17:00 to 20:30: minimum 85 at 18:40, maximum 160 at 17:55, back to baseline 25 minutes after the end, data 92%".
    static func spokenSummary(_ a: GlucoseContextModel.WorkoutAnalysis, unit: GlucoseUnit) -> String {
        let from = time(a.window.lowerBound), to = time(a.window.upperBound)
        guard let lo = a.minimum, let hi = a.maximum, let coverage = a.coveragePercent else {
            return String(localized: "Glucose from \(from) to \(to): no readings", table: "Fork", comment: "VoiceOver: workout glucose chart with no readings.")
        }
        func spoken(_ r: GlucoseReading) -> String {
            let v = GlucoseChartModel.displayValue(r.mgdl, unit: unit)
            return GlucoseChartModel.isNumeric(r.mgdl) ? "\(v) \(GlucoseChartModel.spokenUnit(unit))" : v
        }
        return String(localized: "Glucose from \(from) to \(to): minimum \(spoken(lo)) at \(time(lo.date)), maximum \(spoken(hi)) at \(time(hi.date)), \(recoverySpoken(a.recovery)), data \(coverage)%",
                      table: "Fork", comment: "VoiceOver: workout glucose chart summary. Window start and end, lowest value and time, highest value and time, return to baseline, share of expected readings present.")
    }
}
#endif
