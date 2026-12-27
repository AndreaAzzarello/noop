import SwiftUI
import Charts
import StrandAnalytics
import StrandDesign

/// fork: the alertness forecast under the body-clock dial in Sleep. A leaf of its own, like `BodyClockDialSection`:
/// it reads `circadianPhase` from `AppModel`, so a 1 Hz heart-rate tick re-renders only this view, and the card
/// below gets value-type inputs that do not change with the tick. Draws nothing while the Experimental switch is off.
struct ForkAlertnessSection: View {
    @EnvironmentObject private var appModel: AppModel
    @AppStorage(ForkAlertnessDay.enabledKey) private var enabled = false

    var body: some View {
        if enabled { ForkAlertnessCard(phase: appModel.circadianPhase) }
    }
}

/// Loads itself when Sleep appears and again whenever history refreshes (`repo.refreshSeq`) or the body-clock
/// estimate changes. No timer, nothing stored.
struct ForkAlertnessCard: View {
    let phase: CircadianEngine.PhaseEstimate?
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var behavior: BehaviorStore
    @Environment(\.locale) private var locale
    @State private var state: ForkAlertnessDay.State?

    private struct LoadKey: Equatable {
        let seq: Int
        let phase: CircadianEngine.PhaseEstimate?
    }

    var body: some View {
        NoopCard(tint: StrandPalette.restLine) {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                Text("Alertness forecast", tableName: "Fork")
                    .font(StrandFont.headline)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                switch state {
                case .ready(let r): ready(r)
                case .noNight: line("No night recorded yet")
                case .paused: line("No new night: estimate paused")
                case .noPhase:
                    line("No body clock estimate and no usual sleep times yet. Keep wearing the strap.")
                case nil: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: LoadKey(seq: repo.refreshSeq, phase: phase)) {
            state = await ForkAlertnessDay.today(repo: repo, behavior: behavior, phase: phase)
        }
    }

    private func line(_ key: LocalizedStringKey, font: Font = StrandFont.subhead) -> some View {
        Text(key, tableName: "Fork")
            .font(font)
            .foregroundStyle(StrandPalette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func time(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.dateTime.hour().minute().locale(locale))
    }

    @ViewBuilder private func ready(_ r: ForkAlertnessDay.Ready) -> some View {
        let f = r.forecast
        let best = f.peaks.max { $0.end - $0.start < $1.end - $1.start }
        // What the chart says to VoiceOver: the sharpest and slower windows in words.
        let spoken = ([best.map {
            String(localized: "Alertness forecast. Sharpest from \(time($0.start)) to \(time($0.end)).", table: "Fork")
        }] + f.lows.map { String(localized: "Slower from \(time($0.start)) to \(time($0.end))", table: "Fork") })
            .compactMap { $0 }.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
        // The card has no timer of its own: the "now" line follows the clock through this schedule.
        TimelineView(.everyMinute) { context in
            let nowTs = Int(context.date.timeIntervalSince1970)
            let now = (r.wake...max(r.wake, r.endTs)).contains(nowTs) ? nowTs : nil
            chart(f, now: now, labelAfter: Self.nowLabelTrailsLine(now: nowTs, wake: r.wake, end: r.endTs),
                  label: now.map {
                spoken + " " + String(localized: "Now \(time($0)).", table: "Fork")
            } ?? spoken)
        }
        HStack(spacing: NoopMetrics.space3) {
            if !f.peaks.isEmpty { legend(Text("Sharper", tableName: "Fork"), StrandPalette.chargeColor) }
            if !f.lows.isEmpty { legend(Text("Slower", tableName: "Fork"), StrandPalette.stressColor) }
        }
        .accessibilityElement(children: .combine)
        if let best {
            Text("Sharpest from \(time(best.start)) to \(time(best.end))", tableName: "Fork")
                .font(StrandFont.title2)
                .foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if f.lows.isEmpty {
            line("No slow stretch expected")
        } else {
            ForEach(Array(f.lows.enumerated()), id: \.offset) { _, w in
                Text("Slower from \(time(w.start)) to \(time(w.end))", tableName: "Fork")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
            }
        }
        if f.recentSleepLow { line("Recent sleep is weighing on the day.") }
        switch r.phase {
        case .measured: EmptyView()
        case .approximate: line("Approximate: your body clock is still being learned.")
        case .fromSleep: line("Body clock not readable yet: estimated from your usual sleep times.")
        }
        if r.endIsBedtime {
            Text("Until your planned bedtime, \(time(r.endTs))", tableName: "Fork")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        } else {
            Text("Until about \(time(r.endTs)), \(Int((Double(r.endTs - r.wake) / 3_600).rounded())) h after waking",
                 tableName: "Fork")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        }
        line("Unlike the energy battery, which tracks what the day has used so far, this looks ahead from your body clock and recent sleep.",
             font: StrandFont.footnote)
        line("Our own estimate, adapted from a published sleepiness model. Not a medical or safety measure: don't use it to decide whether to drive.",
             font: StrandFont.footnote)
    }

    /// The "Now" label sits after its line in the first half of the curve and before it in the second.
    static func nowLabelTrailsLine(now: Int, wake: Int, end: Int) -> Bool {
        now - wake < end - now
    }

    /// The key of one of the chart's two bands, at the band's own tint.
    private func legend(_ label: Text, _ color: Color) -> some View {
        HStack(spacing: NoopMetrics.space1) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color.opacity(0.55))
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            label
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
        }
    }

    /// The curve with the peak and slow windows behind it. No y-axis: the level is not a score. A nap breaks the line.
    private func chart(_ f: AlertnessForecast.Result, now: Int?, labelAfter: Bool, label: String) -> some View {
        func date(_ ts: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
        var segments: [[AlertnessForecast.Point]] = []
        for p in f.points {
            if let last = segments.last?.last, p.ts - last.ts <= AlertnessForecast.stepSeconds {
                segments[segments.count - 1].append(p)
            } else { segments.append([p]) }
        }
        return Chart {
            ForEach(Array(f.peaks.enumerated()), id: \.offset) { _, w in
                RectangleMark(xStart: .value("From", date(w.start)), xEnd: .value("To", date(w.end)))
                    .foregroundStyle(StrandPalette.chargeColor.opacity(0.18))
            }
            ForEach(Array(f.lows.enumerated()), id: \.offset) { _, w in
                RectangleMark(xStart: .value("From", date(w.start)), xEnd: .value("To", date(w.end)))
                    .foregroundStyle(StrandPalette.stressColor.opacity(0.18))
            }
            ForEach(segments.indices, id: \.self) { i in
                ForEach(segments[i], id: \.ts) { p in
                    LineMark(x: .value("Time", date(p.ts)), y: .value("Level", p.value), series: .value("Segment", i))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                }
            }
            if let now {
                RuleMark(x: .value("Time", date(now)))
                    .foregroundStyle(StrandPalette.accent)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    // Beside the line, inside the plot: centred on top it ran over the card title near the edges.
                    .annotation(position: labelAfter ? .trailing : .leading, alignment: .top) {
                        Text("Now", tableName: "Fork")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
            }
        }
        .chartYScale(domain: 2...15)
        .chartYAxis(.hidden)
        .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 3)) { _ in AxisValueLabel(format: .dateTime.hour()) } }
        .frame(height: 140)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
    }
}
