#if os(iOS)
import SwiftUI
import StrandDesign

/// fork: live Dexcom G7 glucose on Today (informational only). The first item of the Today feature stack, shown only
/// while viewing today and only when an account is linked and "Show on Today" is on (`DexcomPrefs.showsCard`).
///
/// The card owns the refresh: its `.task` runs `DexcomGlucoseStore.run()` only while the scene is active, so the
/// store asks Dexcom nothing in the background or while Today is off screen.
struct GlucoseTodayCard: View {

    @ObservedObject private var store = DexcomGlucoseStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // fork-perf: each wakes this view only for its own key; `@AppStorage` woke it on every UserDefaults write (~55 bodies an
    // hour overnight, see ScopedAppStorage.swift).
    @ScopedAppStorage(DexcomPrefs.enabledKey) private var enabled = false
    @ScopedAppStorage(DexcomPrefs.chartHoursKey) private var chartHours = DexcomPrefs.defaultChartHours
    @ScopedAppStorage(DexcomPrefs.unitKey) private var unitRaw = GlucoseUnit.mgdl.rawValue
    @ScopedAppStorage(DexcomPrefs.targetLowKey) private var targetLow = DexcomPrefs.defaultTargetLow
    @ScopedAppStorage(DexcomPrefs.targetHighKey) private var targetHigh = DexcomPrefs.defaultTargetHigh

    /// The big number follows Dynamic Type: `StrandFont.number` is a fixed size on its own.
    @ScaledMetric(relativeTo: .largeTitle) private var valueSize: CGFloat = 44
    @ScaledMetric(relativeTo: .title) private var arrowSize: CGFloat = 24

    var body: some View {
        let _ = ForkBgBodies.note("GlucoseTodayCard") // fork-perf: TEMP
        if DexcomPrefs.showsCard(enabled: enabled, linked: store.isLinked) {
            // fork-perf: the 30 s timeline only runs while the scene is active. The app stays alive in the background
            // (BLE), and a periodic TimelineView kept ticking there: 120 bodies an hour, all night. Inactive, one static
            // frame is drawn (the `LiquidSky` pattern) and the timeline restarts when the scene becomes active again.
            Group {
                if scenePhase == .active {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        let _ = ForkBgBodies.note("GlucoseTodayCard.timeline") // fork-perf: TEMP
                        content(now: context.date)
                    }
                } else {
                    content(now: Date())
                }
            }
            .task(id: scenePhase == .active) {
                guard scenePhase == .active else { return }
                await store.run()
            }
        }
    }

    private var unit: GlucoseUnit { GlucoseUnit(rawValue: unitRaw) ?? .mgdl }
    private var targets: ClosedRange<Int> { DexcomPrefs.clampedTargets(low: targetLow, high: targetHigh) }
    private var hours: Int { DexcomPrefs.chartHoursOptions.contains(chartHours) ? chartHours : DexcomPrefs.defaultChartHours }

    private func content(now: Date) -> some View {
        let status = store.status(at: now)
        let points = GlucoseChartModel.points(store.readings, hours: hours, now: now)
        return NoopCard {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                header(status)
                if let latest = store.readings.last {
                    valueBlock(latest, now: now, dimmed: status != .fresh)
                }
                if let message = Self.message(for: status) {
                    Text(message)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                hoursPicker
                if !points.isEmpty {
                    GlucoseChart(points: points, hours: hours, now: now, targets: targets, unit: unit)
                }
                Text("Informational only: confirm in the Dexcom app before any treatment decision.", tableName: "Fork")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func header(_ status: DexcomCardStatus) -> some View {
        HStack(alignment: .center, spacing: NoopMetrics.space2) {
            Text("Glucose", tableName: "Fork")
                .textCase(.uppercase)
                .font(StrandFont.overline).tracking(1.6)
                .foregroundStyle(StrandPalette.textTertiary)
            Spacer(minLength: NoopMetrics.space2)
            let pill = Self.pill(for: status)
            // StatePill looks its title up in the default table: hand it the already-localized Fork string.
            StatePill(LocalizedStringKey(pill.title), tone: pill.tone)
        }
    }

    private func valueBlock(_ latest: GlucoseReading, now: Date, dimmed: Bool) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space1) {
            // At accessibility text sizes value, arrows and unit no longer fit one line: the unit drops below,
            // value and arrow stay together.
            let rowLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: NoopMetrics.space1))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: NoopMetrics.space2))
            rowLayout {
                HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space2) {
                    Text(verbatim: GlucoseChartModel.displayValue(latest.mgdl, unit: unit))
                        .font(StrandFont.number(valueSize))
                        .foregroundStyle(valueColor(latest.mgdl))
                    if let symbol = latest.trend.symbolName {
                        HStack(spacing: 0) {
                            ForEach(0..<latest.trend.symbolCount, id: \.self) { _ in
                                Image(systemName: symbol)
                            }
                        }
                        .font(StrandFont.number(arrowSize))
                        .foregroundStyle(valueColor(latest.mgdl))
                    }
                }
                if GlucoseChartModel.isNumeric(latest.mgdl) {
                    Text(verbatim: unit.symbol)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
            Text(verbatim: Self.timeLine(latest.date, now: now))
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
        }
        .opacity(dimmed ? 0.6 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: GlucoseChartModel.valueAccessibilityLabel(latest, unit: unit, now: now)))
    }

    private var hoursPicker: some View {
        Picker(selection: $chartHours) {
            ForEach(DexcomPrefs.chartHoursOptions, id: \.self) { h in
                Text("\(h) h", tableName: "Fork").tag(h)
            }
        } label: {
            Text("Chart window", tableName: "Fork")
        }
        .pickerStyle(.segmented)
    }

    private func valueColor(_ mgdl: Int) -> Color {
        if mgdl < targets.lowerBound { return StrandPalette.statusCritical }
        if mgdl > targets.upperBound { return StrandPalette.statusWarning }
        return StrandPalette.textPrimary
    }

    // MARK: Wording

    /// "at 14:05 · 3 min ago".
    static func timeLine(_ date: Date, now: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let age = GlucoseChartModel.age(of: date, now: now, style: .abbreviated)
        return String(localized: "at \(time) · \(age)", table: "Fork", comment: "Glucose card: reading time, then how long ago. Example: at 14:05 · 3 min ago.")
    }

    static func pill(for status: DexcomCardStatus) -> (title: String, tone: StrandTone) {
        switch status {
        case .fresh:
            return (String(localized: "Updated", table: "Fork", comment: "Glucose card status: the newest reading is current."), .positive)
        case .delayed:
            return (String(localized: "Delayed", table: "Fork", comment: "Glucose card status: the newest reading is over 10 minutes old."), .warning)
        case .unavailable, .notLinked:
            return (String(localized: "Unavailable", table: "Fork", comment: "Glucose card status: no current reading can be shown."), .neutral)
        }
    }

    static func message(for status: DexcomCardStatus) -> String? {
        guard case .unavailable(let reason) = status else { return nil }
        switch reason {
        case .invalidCredentials:
            return String(localized: "Dexcom credentials are not valid. Link the account again in Settings.", table: "Fork")
        case .accountLocked:
            return String(localized: "Too many sign-in attempts. Try again later from Settings.", table: "Fork")
        case .offline:
            return String(localized: "Network unavailable.", table: "Fork")
        case .noRecentData:
            return String(localized: "No recent readings: the sensor may be warming up, no follower may be active on Dexcom Share, or the phone may not be uploading.", table: "Fork")
        case .serviceError:
            return String(localized: "Dexcom service unavailable.", table: "Fork")
        case .signInRefused:
            return String(localized: "Dexcom refused the sign-in. Link the account again in Settings.", table: "Fork")
        }
    }
}
#endif
