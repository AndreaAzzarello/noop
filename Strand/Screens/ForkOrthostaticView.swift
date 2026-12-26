import SwiftUI
import Foundation
import StrandDesign
import StrandAnalytics
import WhoopStore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// fork: names, keys and small helpers of the orthostatic test (Experimental, off by default).
/// The maths lives in `StrandAnalytics/OrthostaticTest.swift`; this file is only the guided screen.
enum ForkOrthostatic {
    static let enabledKey = "noop.fork.orthostatic"
    /// Own source id, like "manual-hrv" for the spot reading.
    static let sourceId = "fork-orthostatic"
    static let keyPrefix = "ortho_"
    static let hrLying = "ortho_hr_lying"
    static let hrStanding = "ortho_hr_standing"
    static let hrDelta = "ortho_hr_delta"
    static let rmssdLying = "ortho_rmssd_lying"
    static let rmssdStanding = "ortho_rmssd_standing"

    static func points(_ r: OrthostaticTest.Result, day: String) -> [MetricPoint] {
        [MetricPoint(day: day, key: hrLying, value: r.hrLying),
         MetricPoint(day: day, key: hrStanding, value: r.hrStanding),
         MetricPoint(day: day, key: hrDelta, value: r.hrDelta),
         MetricPoint(day: day, key: rmssdLying, value: r.rmssdLying),
         MetricPoint(day: day, key: rmssdStanding, value: r.rmssdStanding)]
    }

    /// "m:ss" for a whole number of seconds.
    static func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", max(0, seconds) / 60, max(0, seconds) % 60)
    }

    /// Spoken by VoiceOver without moving focus. No-op where there is no screen reader to hear it.
    @MainActor static func announce(_ text: String) {
        #if os(iOS)
        UIAccessibility.post(notification: .announcement, argument: text)
        #elseif os(macOS)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        #endif
    }
}

/// fork: the entry card in Live. Draws nothing while the Experimental switch is off. Owns its sheet.
struct ForkOrthostaticEntry: View {
    let source: SpotHrvReading.Source
    let connected: Bool
    @AppStorage(ForkOrthostatic.enabledKey) private var enabled = false
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @State private var show = false

    var body: some View {
        if enabled {
            StrandCard(padding: NoopMetrics.space4) {
                VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                    Text("Orthostatic test", tableName: "Fork")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text("Lie down, then stand up, and see how your heart responds. Our own estimate, not a medical measure.",
                         tableName: "Fork")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { show = true } label: {
                        Label { Text("Start test", tableName: "Fork") } icon: { Image(systemName: "figure.stand") }
                    }
                    .buttonStyle(.bordered)
                    .tint(StrandPalette.accent)
                    .disabled(!connected)
                    if !connected {
                        Text("Connect your strap to take the test.", tableName: "Fork")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .sheet(isPresented: $show) {
                ForkOrthostaticView(onClose: { show = false }, source: source)
                    .environmentObject(model)
                    .environmentObject(live)
            }
        }
    }
}

/// fork: the guided test. 2 min lying, a cue, 3 min standing; every R-R packet is stamped with a monotonic time
/// and evaluated at the end by `OrthostaticTest.evaluate`. Any interruption (strap lost, app left, cancel, sheet
/// closed) ends the test with no number.
struct ForkOrthostaticView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @Environment(\.scenePhase) private var scenePhase

    var onClose: (() -> Void)? = nil
    var source: SpotHrvReading.Source = .unknown

    private enum Phase: Equatable { case intro, lying, standing, finished }
    private enum Stop: Equatable { case disconnected, background }

    @State private var phase: Phase = .intro
    @State private var packets: [OrthostaticTest.Packet] = []
    @State private var start: ContinuousClock.Instant? = nil
    @State private var elapsedMs = 0
    @State private var outcome: OrthostaticTest.Outcome? = nil
    @State private var stopped: Stop? = nil
    @State private var saved = false
    /// Earlier saved values by metric key, today's left out. Loaded once a valid result is on screen.
    @State private var history: [String: [Double]] = [:]

    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var bonded: Bool { live.bonded }
    private var running: Bool { phase == .lying || phase == .standing }

    var body: some View {
        ScreenScaffold(title: nil) {
            header
            switch phase {
            case .intro: introCard
            case .lying, .standing: runCard
            case .finished: finishedContent
            }
            controlRow
            methodologyCard
        }
        .onRRPackets(live) { rr in ingest(rr) }
        .onReceive(timer) { _ in tick() }
        .onChange(of: live.bonded) { now in if !now { stop(.disconnected) } }
        .onChange(of: scenePhase) { now in if now == .background { stop(.background) } }
        .onDisappear { if running { cancel() } }
        .task(id: outcome) { await loadHistory() }
    }

    // MARK: - Header and cards

    private var header: some View {
        HStack(spacing: 10) {
            Text("Orthostatic test", tableName: "Fork")
                .font(StrandFont.title2)
                .foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let close = onClose {
                Button { if running { cancel() }; close() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(StrandPalette.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Close orthostatic test", table: "Fork"))
            }
        }
    }

    private var introCard: some View {
        StrandCard(padding: 18, tint: StrandPalette.restColor) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Do it on waking, before getting up. Lie on your back before you start, keep the strap snug, and do not talk or move. If you feel dizzy, sit down and stop the test.",
                     tableName: "Fork")
                Text("It takes 5 minutes: 2 lying, then 3 standing. You will feel the strap and the phone vibrate when it is time to stand up.",
                     tableName: "Fork")
                Text("Not a medical measure and not a diagnosis. It only compares you with your own earlier tests.",
                     tableName: "Fork")
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .font(StrandFont.subhead)
            .foregroundStyle(StrandPalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var runCard: some View {
        let lying = phase == .lying
        let remaining = ((lying ? OrthostaticTest.lyingTotalMs : OrthostaticTest.totalMs) - elapsedMs + 999) / 1000
        let title = lying ? String(localized: "Lie still", table: "Fork")
                          : String(localized: "Stand up and stay still", table: "Fork")
        let tint = lying ? StrandPalette.restColor : StrandPalette.accent
        return StrandCard(padding: 24, tint: tint) {
            VStack(spacing: 16) {
                ZStack {
                    Circle().strokeBorder(tint.opacity(0.20), lineWidth: 10)
                    Circle()
                        .trim(from: 0, to: min(1, CGFloat(elapsedMs) / CGFloat(OrthostaticTest.totalMs)))
                        .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 4) {
                        Text(title)
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.6)
                        Text(ForkOrthostatic.clock(remaining))
                            .font(StrandFont.number(44))
                            .monospacedDigit()
                            .foregroundStyle(tint)
                    }
                    .padding(28)
                }
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 240)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(localized: "\(title), \(ForkOrthostatic.clock(remaining)) left", table: "Fork"))
                .accessibilityAddTraits(.updatesFrequently)

                Text(lying ? String(localized: "Breathe normally. The first minute lets your heart rate settle.", table: "Fork")
                           : String(localized: "The first minute after standing is not counted.", table: "Fork"))
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var finishedContent: some View {
        if let stopped {
            noticeCard(stopped == .disconnected
                       ? String(localized: "The strap disconnected, so the test was stopped.", table: "Fork")
                       : String(localized: "NOOP left the screen, so the test was stopped.", table: "Fork"))
        } else if let outcome {
            switch outcome {
            case .result(let r): resultCard(r)
            case .invalid(let p, let reason): noticeCard(reasonText(p, reason))
            }
        }
    }

    private func noticeCard(_ text: String) -> some View {
        StrandCard(padding: 18, tint: StrandPalette.restColor) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StrandPalette.statusWarning)
                        .accessibilityHidden(true)
                    Text(text)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("No result was saved. Check that the strap is snug and try again.", tableName: "Fork")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func reasonText(_ p: OrthostaticTest.Phase, _ r: OrthostaticTest.Reason) -> String {
        let why: String
        switch r {
        case .tooFewBeats: why = String(localized: "not enough clean beats were captured.", table: "Fork")
        case .tooNoisy:    why = String(localized: "the signal was too noisy, too many beats had to be discarded.", table: "Fork")
        case .signalGap:   why = String(localized: "the signal dropped out for too long.", table: "Fork")
        case .overCounted: why = String(localized: "the beats did not add up to the time that passed.", table: "Fork")
        }
        return p == .lying ? String(localized: "While lying: \(why)", table: "Fork")
                           : String(localized: "While standing: \(why)", table: "Fork")
    }

    private func resultCard(_ r: OrthostaticTest.Result) -> some View {
        StrandCard(padding: 18, tint: StrandPalette.restColor) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Test complete", tableName: "Fork").strandOverline()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: NoopMetrics.gap)], spacing: NoopMetrics.gap) {
                    tile(String(localized: "Heart rate lying", table: "Fork"), r.hrLying, ForkOrthostatic.hrLying, "%.0f", "bpm", StrandPalette.metricRose)
                    tile(String(localized: "Heart rate standing", table: "Fork"), r.hrStanding, ForkOrthostatic.hrStanding, "%.0f", "bpm", StrandPalette.metricRose)
                    tile(String(localized: "Difference", table: "Fork"), r.hrDelta, ForkOrthostatic.hrDelta, "%+.0f", "bpm", StrandPalette.metricCyan)
                    tile(String(localized: "HRV lying (RMSSD)", table: "Fork"), r.rmssdLying, ForkOrthostatic.rmssdLying, "%.0f", "ms", StrandPalette.metricPurple)
                    tile(String(localized: "HRV standing (RMSSD)", table: "Fork"), r.rmssdStanding, ForkOrthostatic.rmssdStanding, "%.0f", "ms", StrandPalette.metricPurple)
                }
                Text("Beats used: \(r.beatsLying) lying, \(r.beatsStanding) standing", tableName: "Fork")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                if OrthostaticTest.baseline(previous: history[ForkOrthostatic.hrLying] ?? []) == nil {
                    Text("Days with a test still needed for the comparison with your own mean: \(OrthostaticTest.minTestsForComparison - (history[ForkOrthostatic.hrLying]?.count ?? 0) - 1), within \(OrthostaticTest.historyDays) days.", tableName: "Fork")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func tile(_ label: String, _ value: Double, _ key: String, _ fmt: String, _ unit: String, _ accent: Color) -> some View {
        let mean = OrthostaticTest.baseline(previous: history[key] ?? [])
        return VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).strandOverline()
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: fmt, value))
                    .font(StrandFont.number(24))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(unit).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
            }
            if let mean {
                Text("Your mean: \(String(format: fmt, mean)) \(unit)", tableName: "Fork")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(NoopPanelSurface(tint: accent, cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Controls

    private var controlRow: some View {
        HStack(spacing: 12) {
            Button {
                running ? cancel() : begin()
            } label: {
                Label(running ? String(localized: "Cancel", table: "Fork")
                              : phase == .finished ? String(localized: "Take another test", table: "Fork")
                                                   : String(localized: "Start test", table: "Fork"),
                      systemImage: running ? "stop.fill" : "figure.stand")
                    .font(StrandFont.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(running ? StrandPalette.statusCritical : StrandPalette.accent)
            .disabled(!bonded && !running)

            if phase == .finished, case .result(let r)? = outcome {
                Button { save(r) } label: {
                    Label(saved ? String(localized: "Saved", table: "Fork") : String(localized: "Save", table: "Fork"),
                          systemImage: saved ? "checkmark.circle.fill" : "square.and.arrow.down")
                        .font(StrandFont.body)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.bordered)
                .tint(StrandPalette.accent)
                .disabled(saved)
            }
        }
    }

    private var methodologyCard: some View {
        StrandCard(tint: StrandPalette.restColor) {
            VStack(alignment: .leading, spacing: 8) {
                Text("How this is measured", tableName: "Fork").strandOverline()
                Text("Averages and RMSSD over the clean beats from 60 to 120 s lying and from 60 to 180 s after standing up. The first minute after standing is skipped, and the peak right after standing is not shown: the strap's optical signal cannot follow it reliably. If the signal is poor, there is no result.",
                     tableName: "Fork")
                    .font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                if source == .opticalPPG {
                    Text("On a WHOOP 5.0/MG the beat-to-beat intervals come from the optical pulse signal, which is noisier than a chest strap: treat the numbers as rough estimates.",
                         tableName: "Fork")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Test control

    private func ms(since start: ContinuousClock.Instant) -> Int {
        let c = (ContinuousClock().now - start).components
        return Int(c.seconds) * 1000 + Int(c.attoseconds / 1_000_000_000_000_000)
    }

    private func begin() {
        guard bonded else { return }
        packets.removeAll()
        outcome = nil
        stopped = nil
        saved = false
        history = [:]
        elapsedMs = 0
        start = ContinuousClock().now
        phase = .lying
        ScreenIdle.keepAwake(true)      // the screen must not lock mid-test (no-op on macOS)
        ForkOrthostatic.announce(String(localized: "Lie still and breathe normally.", table: "Fork"))
    }

    private func cancel() {
        phase = .intro
        start = nil
        packets.removeAll()
        ScreenIdle.keepAwake(false)
    }

    private func stop(_ reason: Stop) {
        guard running else { return }
        ScreenIdle.keepAwake(false)
        start = nil
        stopped = reason
        phase = .finished
        log("stopped (\(reason))")
        ForkOrthostatic.announce(String(localized: "Test stopped", table: "Fork"))
    }

    private func tick() {
        guard running, let start else { return }
        elapsedMs = ms(since: start)
        if phase == .lying, elapsedMs >= OrthostaticTest.lyingTotalMs {
            phase = .standing
            // The one cue that matters: the acknowledged strap buzz (#921), the phone haptic and VoiceOver.
            model.buzzStrapOnce()
            StrandHaptic.warning.play()
            ForkOrthostatic.announce(String(localized: "Stand up now and stay still.", table: "Fork"))
        }
        if elapsedMs >= OrthostaticTest.totalMs { finish() }
    }

    private func finish() {
        ScreenIdle.keepAwake(false)
        start = nil
        let o = OrthostaticTest.evaluate(packets)
        outcome = o
        phase = .finished
        log("\(o)")
        if case .result = o { ForkOrthostatic.announce(String(localized: "Test complete", table: "Fork")) }
        else { ForkOrthostatic.announce(String(localized: "Test stopped", table: "Fork")) }
    }

    private func ingest(_ rr: [Int]) {
        guard running, !rr.isEmpty, let start else { return }
        let t = ms(since: start)
        guard t < OrthostaticTest.totalMs else { return }
        packets.append(OrthostaticTest.Packet(elapsedMs: t, rr: rr))
    }

    /// How a test ended, logged only while the Test Centre HRV domain is on (it costs nothing when off).
    private func log(_ what: String) {
        if TestCentre.active(.hrv) { live.append(log: "Orthostatic test: \(what)", domain: .hrv) }
    }

    // MARK: - Storage

    private func save(_ r: OrthostaticTest.Result) {
        let points = ForkOrthostatic.points(r, day: Repository.dayString(Date()))
        saved = true                    // optimistic: the write is local and idempotent per day
        Task {
            guard let store = await model.repo.storeHandle() else { saved = false; return }
            do {
                try await store.upsertMetricSeries(points, deviceId: ForkOrthostatic.sourceId)
            } catch {
                saved = false
            }
        }
    }

    private func loadHistory() async {
        guard case .result? = outcome, let store = await model.repo.storeHandle() else { return }
        let cal = Calendar.current
        let to = Repository.dayString(cal.date(byAdding: .day, value: -1, to: Date()) ?? Date())
        let from = Repository.dayString(cal.date(byAdding: .day, value: -OrthostaticTest.historyDays, to: Date()) ?? Date())
        let rows = (try? await store.metricSeriesPrefix(deviceId: ForkOrthostatic.sourceId,
                                                        keyPrefix: ForkOrthostatic.keyPrefix,
                                                        from: from, to: to)) ?? []
        history = Dictionary(grouping: rows, by: \.key).mapValues { $0.map(\.value) }
    }
}
