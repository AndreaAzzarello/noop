import SwiftUI
import Charts
import StrandAnalytics
import StrandDesign

/// fork: the energy battery card hosted in Today (`HostedCard.energyBank`). Loads itself, only while the
/// Experimental switch is on and the card is hosted, and again whenever Today refreshes (`repo.refreshSeq`,
/// bumped after each history offload). A tap opens the day's curve with the term totals.
struct ForkEnergyBankCard: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(ForkEnergyBankDay.enabledKey) private var enabled = false
    @State private var state: ForkEnergyBankDay.State?
    @State private var showCurve = false

    var body: some View {
        if enabled {
            Button { if case .ready = state { showCurve = true } } label: { card }
                .buttonStyle(.plain)
                .task(id: repo.refreshSeq) {
                    state = await ForkEnergyBankDay.today(repo: repo, profile: profile)
                }
                .sheet(isPresented: $showCurve) {
                    if case .ready(let result) = state { ForkEnergyBankSheet(result: result) }
                }
        }
    }

    private var card: some View {
        NoopCard(tint: StrandPalette.chargeColor) {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                Text("Energy battery", tableName: "Fork")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                switch state {
                case .ready(let r): ready(r)
                case .noNight: energyLine("No night recorded yet")
                case .paused: energyLine("No new night: estimate paused")
                case .noCharge:
                    energyLine("No Charge for this night yet. History not synced, strap not worn overnight, or the baseline is still calibrating.")
                case nil: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func energyLine(_ key: LocalizedStringKey) -> some View {
        Text(key, tableName: "Fork")
            .font(StrandFont.subhead)
            .foregroundStyle(StrandPalette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func ready(_ r: EnergyBank.Result) -> some View {
        let value = Int(r.value.rounded())
        HStack(alignment: .firstTextBaseline, spacing: NoopMetrics.space2) {
            Text("\(value)")
                .font(StrandFont.title1)
                .foregroundStyle(StrandPalette.textPrimary)
            Image(systemName: r.lastDelta > 0.25 ? "arrow.up.right" : r.lastDelta < -0.25 ? "arrow.down.right" : "arrow.right")
                .foregroundStyle(r.lastDelta > 0.25 ? StrandPalette.chargeColor : StrandPalette.textSecondary)
                .accessibilityHidden(true)
        }
        Text(ForkEnergyBankText.phrase(r.points.last?.cause ?? .none), tableName: "Fork")
            .font(StrandFont.subhead)
            .foregroundStyle(StrandPalette.textSecondary)
        ForkEnergyBankText.coverage(r)
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.textTertiary)
        if !r.stressUsed {
            energyLine("Stress and rest are left out until your personal baseline is ready.")
        }
        energyLine("Our own estimate from your heart rate. Not a medical measure.")
            .font(StrandFont.footnote)
    }
}

/// Shared wording for the card and the sheet.
enum ForkEnergyBankText {
    static func phrase(_ cause: EnergyBank.Cause) -> LocalizedStringKey {
        switch cause {
        case .recharge: return "Recharging"
        case .effort: return "Draining with effort"
        case .stress: return "Draining with stress"
        case .base: return "Draining slowly"
        case .none: return "Steady"
        }
    }

    /// "Worn X of Y h", so a flat stretch reads as missing data, not as rest.
    static func coverage(_ r: EnergyBank.Result) -> Text {
        let worn = (Double(r.wornSeconds) / 3_600).formatted(.number.precision(.fractionLength(1)))
        let span = (Double(r.spanSeconds) / 3_600).formatted(.number.precision(.fractionLength(1)))
        return Text("Worn \(worn) of \(span) h", tableName: "Fork")
    }
}

/// The day's curve and the five term totals, so the constants can be tuned against real days.
struct ForkEnergyBankSheet: View {
    let result: EnergyBank.Result
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                    chart
                    Text("Dashed: no heart-rate data", tableName: "Fork")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                    ForkEnergyBankText.coverage(result)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                    totals
                    hourList
                    Text("Our own estimate from your heart rate. Not a medical measure.", tableName: "Fork")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(NoopMetrics.space4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(Text("Energy battery", tableName: "Fork"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private var chart: some View {
        let pts = result.points
        return Chart {
            ForEach(1..<max(pts.count, 1), id: \.self) { i in
                let a = pts[i - 1], b = pts[i]
                let color = b.value > a.value + 0.01 ? StrandPalette.chargeColor
                    : b.value < a.value - 0.01 ? StrandPalette.effortColor : StrandPalette.textTertiary
                ForEach([a, b], id: \.ts) { p in
                    LineMark(x: .value("Time", Date(timeIntervalSince1970: TimeInterval(p.ts))),
                             y: .value("Level", p.value), series: .value("Segment", i))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, dash: b.dashed ? [4, 3] : []))
                }
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis { AxisMarks(values: [0, 50, 100]) }
        .frame(height: 180)
        .accessibilityLabel(Text("Energy battery from \(Int((pts.first?.value ?? 0).rounded())) to \(Int(result.value.rounded()))",
                                 tableName: "Fork"))
    }

    private var totals: some View {
        let t = result.totals
        return VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Text("Totals so far today", tableName: "Fork").strandOverline()
            row("Nap recharge", t.nap, StrandPalette.chargeColor)
            row("Rest recharge", t.rest, StrandPalette.chargeColor)
            row("Effort drain", -t.effort, StrandPalette.effortColor)
            row("Stress drain", -t.stress, StrandPalette.stressColor)
            row("Base drain", -t.base, StrandPalette.textSecondary)
        }
        .accessibilityElement(children: .contain)
    }

    /// One row per segment: where it ended, what moved it, and the level then.
    private var hourList: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            Text("Hour by hour", tableName: "Fork").strandOverline()
            ForEach(Array(result.points.dropFirst()), id: \.ts) { p in
                HStack {
                    Text(Date(timeIntervalSince1970: TimeInterval(p.ts)), format: .dateTime.hour().minute())
                        .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textTertiary)
                    Text(ForkEnergyBankText.phrase(p.cause), tableName: "Fork")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    Spacer()
                    Text(Int(p.value.rounded()), format: .number)
                        .font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func row(_ key: LocalizedStringKey, _ points: Double, _ color: Color) -> some View {
        HStack {
            Text(key, tableName: "Fork").font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
            Spacer()
            Text(points, format: .number.precision(.fractionLength(1)).sign(strategy: .always()))
                .font(StrandFont.bodyNumber).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }
}
