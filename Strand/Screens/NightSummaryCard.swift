import SwiftUI
import StrandDesign
import WhoopStore

/// fork: the Today "Night" card: last night's sleep, the next alarm and tonight's latest bedtime.
///
/// Every figure comes from the app (`repo.today`, the main-night span, the early-wake record, the alarm
/// settings) through `NightSummary`, which holds all the rules. Loading happens in `.task`, never in `body`,
/// and only when the night's figures, the hour or an alarm setting change (see `NightKey`).
struct NightSummaryCard: View {
    #if os(iOS) && canImport(AlarmKit)
    @ObservedObject private var alarmStore = SmartWakeAlarmStore.shared   // fork: reload when the alarm list changes
    #endif
    #if os(iOS)
    @StateObject private var glucoseKeys = DefaultsKeys([DexcomPrefs.enabledKey, DexcomPrefs.nightCardKey])
    #endif

    typealias Style = TodayFeatureStack.NightStyle

    let style: Style
    /// Preview only: a fixed summary that is never reloaded.
    private let frozen: Bool

    init(style: Style, onLoaded: (() -> Void)? = nil) {
        self.style = style
        self.frozen = false
        self.onLoaded = onLoaded
    }

    /// fork: called after every completed load. Lets a test prove the load starts at all.
    private let onLoaded: (() -> Void)?

    #if DEBUG
    init(style: Style, previewSummary: NightSummary) {
        self.style = style
        self.frozen = true
        self.onLoaded = nil
        _summary = State(initialValue: previewSummary)
        _loaded = State(initialValue: true)
    }
    #endif

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var behavior: BehaviorStore
    @State private var summary: NightSummary?
    @State private var loaded = false
    /// fork: the style actually drawn; `style` is only what the clock asks for (see `NightCardStyle`).
    @State private var shownStyle: Style?

    /// fork: what a load reads of the night. Replaces `refreshSeq`, which moves on every data refresh (44 loads a day
    /// for a card that was shown twice): the card reloads when the night's own figures change, when the hour turns
    /// (the bedtime and the next alarm age) or when an alarm setting changes.
    private struct NightKey: Equatable {
        let day: String
        let total: Double?
        let efficiency: Double?
        let deep: Double?
        let rem: Double?
        let light: Double?
        let disturbances: Int?
        let restingHr: Int?
        let avgHrv: Double?
        let sleepSessions: Int
        /// The ends of both ends of the (sorted) session list: whichever is the newest, a new night moves one of them.
        let sleepEnds: [Int?]
        /// The newest end of any session: a night that arrives after the card loaded moves this, so it loads again.
        let newestEnd: Int?
    }

    private struct LoadKey: Equatable {
        let night: NightKey
        let hour: Int
        let smartWake: Bool
        let strapAlarm: Bool
        let minutes: Int
        let window: Int
        /// Changes whenever the Smart Wake alarm list does (iOS; always 0 elsewhere).
        let alarms: Int
        /// The strap alarm's day set and per-day times: a change to either moves the next alarm the card names.
        let weekdays: Set<Int>
        let overrides: [Int: Int]
        /// fork: G02. The adaptive toggle, the stored need and the cheap in-memory figures the plan is made from.
        let need: TonightSleepNeed.LoadKey
        /// The local day, so a card left open across midnight reloads for the new night.
        let day: String
    }

    private var alarmListRevision: Int {
        #if os(iOS) && canImport(AlarmKit)
        return alarmStore.revision
        #else
        return 0
        #endif
    }

    private var nightKey: NightKey {
        let t = repo.today
        return NightKey(day: t?.day ?? "", total: t?.totalSleepMin, efficiency: t?.efficiency, deep: t?.deepMin,
                        rem: t?.remMin, light: t?.lightMin, disturbances: t?.disturbances, restingHr: t?.restingHr,
                        avgHrv: t?.avgHrv, sleepSessions: repo.sleeps.count, sleepEnds: [repo.sleeps.first?.endTs, repo.sleeps.last?.endTs],
                        newestEnd: repo.sleeps.map(\.endTs).max())
    }

    private var loadKey: LoadKey {
        LoadKey(night: nightKey, hour: Int(Date().timeIntervalSince1970 / 3600), smartWake: behavior.smartWakeEnabled,
                strapAlarm: behavior.smartAlarmEnabled, minutes: behavior.smartAlarmMinutes,
                window: behavior.smartWakeWindowMinutes, alarms: alarmListRevision,
                weekdays: behavior.smartAlarmWeekdays, overrides: WindDownNudge.perDayWakeOverrides,
                need: TonightSleepNeed.loadKey(repo),
                day: Repository.dayString(Date()))
    }

    var body: some View {
        let _ = ForkBgBodies.note("NightSummaryCard") // fork-perf: TEMP
        // fork: the root exists before the first load, so `.task` never hangs off an empty `Group`. A hardening only:
        // hosting the card on macOS starts the load with either root, so this is not the proven cause of a card that
        // failed to show. The energy counters (`nightCard*`) tell on a device where it stops.
        ZStack {
            Color.clear.frame(height: 0).accessibilityHidden(true)
            if loaded, let summary {
                Group {
                    switch shownStyle ?? style {
                    case .full: fullCard(summary)
                    case .compact: compactCard(summary)
                    }
                }
                .onAppear { ForkEnergyCounters.shared.note(.nightCardShown) } // fork-perf: TEMP
            }
        }
        .task(id: loadKey) {
            ForkEnergyCounters.shared.note(.nightCardTask) // fork-perf: TEMP
            if !frozen {
                seed()
                await load()
            }
        }
    }

    // MARK: Full

    /// fork: whether the card carries last night's glucose. The Keychain-backed store is read only with the toggle on.
    private var showsGlucose: Bool {
        #if os(iOS)
        return glucoseKeys.bool(DexcomPrefs.nightCardKey, default: true)
            && DexcomPrefs.showsCard(enabled: glucoseKeys.bool(DexcomPrefs.enabledKey, default: false),
                                     linked: DexcomGlucoseStore.shared.isLinked)
        #else
        return false
        #endif
    }

    @ViewBuilder
    private func fullCard(_ s: NightSummary) -> some View {
        let showsAlarm = s.nextAlarm != nil || s.bedtime != nil || !s.hasSleep
        if showsGlucose {
            // fork: the sleep and alarm parts open Sleep, the glucose between them does not. The stack has no spacing
            // of its own, so a glucose section with nothing to show leaves no gap.
            NoopCard(tint: StrandPalette.restColor) {
                VStack(alignment: .leading, spacing: 0) {
                    TodayFeatureStackView.sleepLink { nightPart(s).frame(maxWidth: .infinity, alignment: .leading) }
                    #if os(iOS)
                    GlucoseNightCard(style: .full, trailingDivider: showsAlarm && !s.hasSleep)
                    #endif
                    if showsAlarm {
                        TodayFeatureStackView.sleepLink {
                            alarmPart(s)
                                .padding(.top, NoopMetrics.space3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
        } else {
            TodayFeatureStackView.sleepLink {
                NoopCard(tint: StrandPalette.restColor) {
                    VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                        nightPart(s)
                        if showsAlarm { alarmPart(s) }
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
    }

    private func nightPart(_ s: NightSummary) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            Text("Last night", tableName: "Fork")
                .font(StrandFont.overline).tracking(1.6)
                .foregroundStyle(StrandPalette.textTertiary)
            if let minutes = s.sleepMinutes {
                sleepBlock(s, minutes: minutes)
            } else {
                Text("No sleep recorded last night", tableName: "Fork")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }

    private func alarmPart(_ s: NightSummary) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            if s.hasSleep { Divider().overlay(StrandPalette.hairline) }
            alarmBlock(s)
        }
    }

    private func sleepBlock(_ s: NightSummary, minutes: Int) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: CoupledView.hoursMinutes(Double(minutes)))
                    .font(StrandFont.number(30))
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: NoopMetrics.space2)
                if let range = bedWakeText(s) {
                    Text(verbatim: range)
                        .font(StrandFont.captionNumber)
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
            if let shares = s.stageShares, let stages = s.stages {
                stageBar(shares)
                stageLegend(stages, awake: s.awakeMinutes)
            }
            if let line = Self.qualityLine(s) { detailLine(line) }
            detailLine(Self.needLine(s))
            if let line = Self.vitalsLine(s) { detailLine(line) }
            if let outcome = s.outcome {
                Label {
                    Text(verbatim: Self.outcomeText(outcome))
                } icon: {
                    Image(systemName: "alarm")
                }
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
            }
        }
    }

    private func detailLine(_ text: String) -> some View {
        Text(verbatim: text)
            .font(StrandFont.footnote)
            .foregroundStyle(StrandPalette.textSecondary)
    }

    /// A Fork-table string as a `String`; the key is the interpolated literal, so catalog keys carry `%lld` / `%@`.
    private static func fork(_ resource: LocalizedStringResource) -> String { String(localized: resource) }

    /// "Efficiency 94% · Wake-ups: 3"; nil when neither is known.
    static func qualityLine(_ s: NightSummary) -> String? {
        var parts: [String] = []
        if let eff = s.efficiencyPct { parts.append(Self.fork(LocalizedStringResource("Efficiency \(eff)%", table: "Fork"))) }
        if let wakings = s.wakings { parts.append(Self.fork(LocalizedStringResource("Wake-ups: \(wakings)", table: "Fork"))) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Last night next to the BASE need. With the adaptive toggle off the base is the need that drives the bedtime below;
    /// with it on, tonight's need adds Effort and debt shares to this base and is shown with its parts beside the bedtime.
    static func needLine(_ s: NightSummary) -> String {
        let need = CoupledView.hoursMinutes(Double(s.sleepNeedMinutes))
        guard let delta = s.needDelta, abs(delta) >= 5 else {
            return Self.fork(LocalizedStringResource("Need \(need) · met", table: "Fork"))
        }
        let amount = CoupledView.hoursMinutes(Double(abs(delta)))
        return delta < 0 ? Self.fork(LocalizedStringResource("Need \(need) · \(amount) short", table: "Fork"))
                         : Self.fork(LocalizedStringResource("Need \(need) · \(amount) over", table: "Fork"))
    }

    static func vitalsLine(_ s: NightSummary) -> String? {
        var parts: [String] = []
        if let hr = s.restingHr { parts.append(Self.fork(LocalizedStringResource("Lowest HR \(hr) bpm", table: "Fork"))) }
        if let hrv = s.hrvMs { parts.append(Self.fork(LocalizedStringResource("HRV \(hrv) ms", table: "Fork"))) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func outcomeText(_ outcome: NightSummary.WakeOutcome) -> String {
        switch outcome {
        case let .early(at, minutes?):
            return Self.fork(LocalizedStringResource("Woke at \(timeText(at)), \(minutes) min early", table: "Fork"))
        case let .early(at, nil):
            return String(format: String(localized: "Early wake at %@", table: "Fork"), timeText(at))
        case let .maximum(at):
            return Self.fork(LocalizedStringResource("Woke at the maximum time, \(timeText(at))", table: "Fork"))
        }
    }

    private func stageBar(_ shares: [(stage: String, fraction: Double)]) -> some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(Array(shares.enumerated()), id: \.offset) { _, share in
                    if share.fraction > 0 {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(StrandPalette.sleepStageColor(Self.stage(share.stage)))
                            .frame(width: max(3, geo.size.width * share.fraction - 2))
                    }
                }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    /// One row of four, else two rows of two, else one column: the first layout that fits, so no entry is ever cut.
    private func stageLegend(_ stages: NightSummary.Stages, awake: Int?) -> some View {
        let items = legendEntries(stages, awake: awake)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: NoopMetrics.space3) {
                ForEach(items.indices, id: \.self) { legendItem(items[$0]) }
            }
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                ForEach(stride(from: 0, to: items.count, by: 2).map { $0 }, id: \.self) { start in
                    HStack(spacing: NoopMetrics.space3) {
                        ForEach(start..<min(start + 2, items.count), id: \.self) { legendItem(items[$0]) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: NoopMetrics.space2) {
                ForEach(items.indices, id: \.self) { legendItem(items[$0]) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private struct LegendEntry {
        let stage: SleepStage
        let name: Text
        let minutes: Int
    }

    private func legendEntries(_ stages: NightSummary.Stages, awake: Int?) -> [LegendEntry] {
        var items = [
            LegendEntry(stage: .deep, name: Text("Deep", tableName: "Fork"), minutes: stages.deepMin),
            LegendEntry(stage: .rem, name: Text("REM", tableName: "Fork"), minutes: stages.remMin),
            LegendEntry(stage: .light, name: Text("Light", tableName: "Fork"), minutes: stages.lightMin),
        ]
        if let awake {   // fork: time in bed not asleep
            items.append(LegendEntry(stage: .awake, name: Text("Awake", tableName: "Fork"), minutes: awake))
        }
        return items
    }

    private func legendItem(_ entry: LegendEntry) -> some View {
        HStack(spacing: 4) {
            Circle().fill(StrandPalette.sleepStageColor(entry.stage)).frame(width: 7, height: 7).accessibilityHidden(true)
            entry.name.font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            Text(verbatim: Self.shortDuration(entry.minutes))
                .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textPrimary)
        }
        .lineLimit(1)
        .fixedSize()
    }

    /// "16m", "2h", "2h 4m": the legend's compact duration (the headline total keeps `hoursMinutes`).
    static func shortDuration(_ minutes: Int) -> String {
        let total = max(0, minutes)
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    @ViewBuilder
    private func alarmBlock(_ s: NightSummary) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            if let next = s.nextAlarm {
                row(Text("Next alarm", tableName: "Fork"), value: Self.alarmText(next))
            } else {
                Text("No alarm set", tableName: "Fork")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            }
            if let bedtime = s.bedtime {
                row(Text("Bedtime tonight", tableName: "Fork"), value: Self.timeText(bedtime))
                if let line = Self.needTonightLine(s.plan) { needTonightBlock(line, parts: Self.needTonightParts(s.plan)) }
            } else if s.nextAlarm == nil {
                Text("Turn on an alarm to get a bedtime", tableName: "Fork")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
            }
        }
    }

    /// fork: G02. "Need tonight 8h 58m" with its parts beneath; one VoiceOver element, no line limit (large Dynamic Type wraps).
    private func needTonightBlock(_ line: String, parts: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            detailLine(line)
            Text(verbatim: parts.joined(separator: " · "))
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: ([line] + parts).joined(separator: ", ")))
    }

    /// fork: G02. Tonight's need; nil with the adaptive toggle off (the card then shows no new line).
    static func needTonightLine(_ plan: SleepNeedPlan) -> String? {
        guard plan.isAdaptive else { return nil }
        let need = CoupledView.hoursMinutes(Double(plan.totalMin))
        return Self.fork(LocalizedStringResource("Need tonight \(need)", table: "Fork"))
    }

    /// fork: G02. What the need is made of, so the line can be read: base, the Effort and debt shares when above zero, and the
    /// falling-asleep margin the bedtime also allows for.
    static func needTonightParts(_ plan: SleepNeedPlan) -> [String] {
        guard plan.isAdaptive else { return [] }
        var parts = [Self.fork(LocalizedStringResource("Base \(CoupledView.hoursMinutes(Double(plan.baseMin)))", table: "Fork"))]
        if plan.effortExtraMin > 0 {
            parts.append(Self.fork(LocalizedStringResource("Effort +\(Self.shortDuration(plan.effortExtraMin))", table: "Fork")))
        }
        if plan.debtExtraMin > 0 {
            parts.append(Self.fork(LocalizedStringResource("Debt +\(Self.shortDuration(plan.debtExtraMin))", table: "Fork")))
        }
        parts.append(Self.fork(LocalizedStringResource("Falling asleep +\(Self.shortDuration(plan.latencyMin))", table: "Fork")))
        return parts
    }

    private func row(_ label: Text, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            label.font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            Spacer(minLength: NoopMetrics.space2)
            Text(verbatim: value).font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Compact (afternoon and evening)

    @ViewBuilder
    private func compactCard(_ s: NightSummary) -> some View {
        if showsGlucose {
            NoopCard(tint: StrandPalette.restColor) {
                VStack(alignment: .leading, spacing: 0) {
                    TodayFeatureStackView.sleepLink {
                        compactRow(s).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    #if os(iOS)
                    GlucoseNightCard(style: .compact)
                    #endif
                }
            }
        } else {
            TodayFeatureStackView.sleepLink {
                NoopCard(tint: StrandPalette.restColor) { compactRow(s) }
            }
        }
    }

    private func compactRow(_ s: NightSummary) -> some View {
        HStack(spacing: NoopMetrics.space2) {
            Image(systemName: "moon.stars")
                .foregroundStyle(StrandPalette.restColor)
                .accessibilityHidden(true)
            Text(verbatim: compactLine(s))
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
    }

    private func compactLine(_ s: NightSummary) -> String {
        var parts: [String] = []
        if let bedtime = s.bedtime {
            parts.append(String(format: String(localized: "Tonight in bed by %@", table: "Fork"), Self.timeText(bedtime)))
        }
        if let next = s.nextAlarm { parts.append(Self.alarmText(next)) }
        if let minutes = s.sleepMinutes { parts.append(CoupledView.hoursMinutes(Double(minutes))) }
        if parts.isEmpty { return String(localized: "Turn on an alarm to get a bedtime", table: "Fork") }
        return parts.joined(separator: " · ")
    }

    // MARK: Formatting

    private func bedWakeText(_ s: NightSummary) -> String? {
        guard let bed = s.bedTs, let wake = s.wakeTs else { return nil }
        return "\(Self.timeText(Date(timeIntervalSince1970: Double(bed)))) → \(Self.timeText(Date(timeIntervalSince1970: Double(wake))))"
    }

    private static func timeText(_ date: Date) -> String { AppClock.hourMinuteFormatter().string(from: date) }

    /// "07:15", with the weekday ahead of it when it is not today; a Smart Wake window reads "06:45–07:15".
    private static func alarmText(_ next: NightSummary.NextAlarm) -> String {
        var time = timeText(next.latest)
        if let start = next.windowStart { time = "\(timeText(start))–\(time)" }
        guard !Calendar.current.isDateInToday(next.latest) else { return time }
        return "\(ForkFormatters.dateFormatter(template: "EEE").string(from: next.latest)) \(time)"
    }

    private static func stage(_ key: String) -> SleepStage {
        switch key {
        case "deep": return .deep
        case "rem": return .rem
        default: return .light
        }
    }

    // MARK: Load

    private static let seenDayKey = "fork.nightCard.seenDay"
    private static let seenAtKey = "fork.nightCard.seenAt"

    private static func loadSeen() -> NightCardStyle.Seen? {
        let d = UserDefaults.standard
        guard let day = d.string(forKey: seenDayKey), d.object(forKey: seenAtKey) != nil else { return nil }
        return NightCardStyle.Seen(nightDay: day, firstSeenAt: Date(timeIntervalSince1970: d.double(forKey: seenAtKey)))
    }

    private static func saveSeen(_ seen: NightCardStyle.Seen) {
        let d = UserDefaults.standard
        d.set(seen.nightDay, forKey: seenDayKey)
        d.set(seen.firstSeenAt.timeIntervalSince1970, forKey: seenAtKey)
    }

    /// fork: the card and the day its figures belong to, from the sessions given.
    private func resolve(recent: [CachedSleepSession], habitualMidsleepSec: Int?, adaptive: NightSummary.AdaptiveNeed?,
                         now: Date) -> (summary: NightSummary, nightDay: String?) {
        let today = repo.today
        let span = NightSummary.lastNightSpan(recent: recent, habitualMidsleepSec: habitualMidsleepSec, now: now)
        let alarms = NightAlarmResolver.resolve(behavior: behavior, now: now)
        let wakeDay = span.map { Repository.dayString(Date(timeIntervalSince1970: Double($0.end))) }
        var inputs = NightSummary.Inputs(
            totalSleepMin: today?.totalSleepMin, efficiency: today?.efficiency,
            deepMin: today?.deepMin, remMin: today?.remMin, lightMin: today?.lightMin,
            bedTs: span?.start, wakeTs: span?.end,
            earlyWakeAt: SmartWakeEarlyWakeRecord.firedAt(inNight: span?.start, wakeTs: span?.end),
            smartWake: alarms.smartWake, strapAlarm: alarms.strapAlarm,
            sleepNeedMinutes: WindDownNudge.sleepNeedMinutes, now: now,
            disturbances: today?.disturbances, restingHr: today?.restingHr, avgHrv: today?.avgHrv,
            earlyWakeMaximum: SmartWakeEarlyWakeRecord.maximumWake(inNight: span?.start, wakeTs: span?.end),
            maximumTimeAt: SmartWakeEarlyWakeRecord.maximumTimeAt(inNight: span?.start, wakeTs: span?.end))
        inputs.adaptive = adaptive   // fork: G02
        inputs.sleepIsToday = NightSummary.sleepCountsToday(wakeTs: span?.end, wakeDay: wakeDay, figuresDay: today?.day, now: now)
        // Always on (rare event): the store has tonight's span but the cached day has no total, so the card would read empty.
        if let end = span?.end, Calendar.current.isDate(Date(timeIntervalSince1970: Double(end)), inSameDayAs: now),
           today?.totalSleepMin == nil {
            ForkEnergyCounters.shared.note(.nightCardSpanWithoutFigures)
            let pass = IntelligenceEngine.passDiagnostic
            NSLog("NightSummaryCard: span ends today but repo.today has no total (day=\(today?.day ?? "nil"), phase=\(pass.phase), computing=\(pass.computing))")
        }
        // fork-perf: TEMP: a span exists, yet it does not count as today's while `repo.today` holds a total. Split by cause:
        // a span that ended before today is the expected case (the card hides yesterday's night); a span that ended today
        // against figures of another day would hide a real night, so it is logged always-on (rare event).
        if let end = span?.end, !inputs.sleepIsToday, today?.totalSleepMin != nil {
            if Calendar.current.isDate(Date(timeIntervalSince1970: Double(end)), inSameDayAs: now) {
                ForkEnergyCounters.shared.note(.nightCardFiguresDayMismatch)
                let pass = IntelligenceEngine.passDiagnostic
                NSLog("NightSummaryCard: span ends today but figures belong to another day (figures=\(today?.day ?? "nil"), wake=\(wakeDay ?? "nil"), phase=\(pass.phase), computing=\(pass.computing))")
            } else {
                ForkEnergyCounters.shared.note(.nightCardNoTodaySpan)
            }
        }
        return (NightSummary.make(inputs), wakeDay)
    }

    private func publish(_ made: (summary: NightSummary, nightDay: String?), now: Date) {
        let resolution = NightCardStyle.resolve(requested: style, hasSleep: made.summary.sleepMinutes != nil,
                                                nightDay: made.nightDay, seen: Self.loadSeen(), now: now)
        if let record = resolution.record { Self.saveSeen(record) }
        shownStyle = resolution.style
        summary = made.summary
        loaded = true
    }

    /// fork: draws the card from what the app already holds in memory (`repo.today`, `repo.sleeps`) before any store read, so
    /// it does not wait, blank, behind an offload or a re-score on the store. The full load then refines it. Skipped while
    /// the app holds nothing yet (a cold start before the first refresh), and once a card has loaded: a later reload
    /// keeps showing the last card until the new one is ready.
    private func seed() {
        guard !loaded, repo.today != nil || !repo.sleeps.isEmpty else { return }
        // fork: G02. With the toggle on and no figures computed yet, drawing now would show the stored need for a moment
        // and then change it: wait for the load instead.
        let adaptive = TonightSleepNeed.cachedAdaptive(repo: repo)
        guard adaptive != nil || !TonightSleepNeed.isEnabled else { return }
        let now = Date()
        let nowTs = Int(now.timeIntervalSince1970)
        publish(resolve(recent: repo.sleeps.filter { $0.endTs > nowTs - 36 * 3600 }, habitualMidsleepSec: nil,
                        adaptive: adaptive, now: now), now: now)
        ForkEnergyCounters.shared.note(.nightCardSeeded) // fork-perf: TEMP
    }

    private func load() async {
        let now = Date()
        let nowTs = Int(now.timeIntervalSince1970)
        let recent = await repo.allSleepSessions(days: 2).filter { $0.endTs > nowTs - 36 * 3600 }
        let habitual = await repo.habitualMidsleepSec()
        // fork: G02. nil with the toggle off (nothing read); else the memoized base and debt, 15 days read only on a data change.
        let adaptive = await TonightSleepNeed.adaptive(repo: repo)
        // fork: a superseded load (the key changed while it awaited) must not overwrite the newer one with older data.
        guard !Task.isCancelled else { return }
        publish(resolve(recent: recent, habitualMidsleepSec: habitual, adaptive: adaptive, now: now), now: now)
        ForkEnergyCounters.shared.note(.nightCardLoaded) // fork-perf: TEMP
        onLoaded?()
    }
}

/// fork: the next wake-up, resolved through the SAME paths the alarms themselves use: Smart Wake from
/// `SmartWakeLiveWiring.makeSchedule` (the schedule the detector and the AlarmKit fallbacks are armed from),
/// the strap alarm from `AppModel.nextSmartAlarmDate` with the arguments `applySmartAlarm` passes. Both start
/// from the firmware-skip instant, read without deleting it. Smart Wake exists on iOS only.
@MainActor
enum NightAlarmResolver {
    static func resolve(behavior: BehaviorStore, now: Date) -> (smartWake: NightSummary.NextAlarm?, strapAlarm: Date?) {
        let from = NightSkipPeek.searchStart(now: now, smartWakeEnabled: SmartWakeScheduleOwner.listActive)
        var smartWake: NightSummary.NextAlarm?
        #if os(iOS)
        if SmartWakeScheduleOwner.listActive {
            if let schedule = SmartWakeLiveWiring.makeSchedule(from: behavior),
               let latest = schedule.nextMaximumWakeTime(after: from, calendar: .current) {
                let window = schedule.windowDuration(for: latest, calendar: .current)   // fork: that alarm's own window
                smartWake = NightSummary.NextAlarm(latest: latest,
                                                   windowStart: window > 0 ? latest.addingTimeInterval(-window) : nil)
            }
        }
        #endif
        var strapAlarm: Date?
        if behavior.smartAlarmEnabled {
            strapAlarm = AppModel.nextSmartAlarmDate(minutes: behavior.smartAlarmMinutes,
                                                     weekdays: behavior.smartAlarmWeekdays,
                                                     overrides: WindDownNudge.perDayWakeOverrides,
                                                     from: from)
        }
        return (smartWake, strapAlarm)
    }
}

#if DEBUG
#Preview("Night card (fake data)") {
    let now = Date()
    let cal = Calendar.current
    let wake = cal.date(bySettingHour: 7, minute: 15, second: 0, of: now.addingTimeInterval(86_400)) ?? now
    let full = NightSummary.make(.init(
        totalSleepMin: 452, efficiency: 91, deepMin: 80, remMin: 105, lightMin: 267,
        bedTs: Int(now.addingTimeInterval(-9 * 3600).timeIntervalSince1970),
        wakeTs: Int(now.addingTimeInterval(-3600).timeIntervalSince1970),
        earlyWakeAt: now.addingTimeInterval(-3700),
        smartWake: .init(latest: wake, windowStart: wake.addingTimeInterval(-1800)), strapAlarm: nil,
        sleepNeedMinutes: 480, now: now))
    let empty = NightSummary.make(.init(
        totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil, bedTs: nil, wakeTs: nil,
        earlyWakeAt: nil, smartWake: nil, strapAlarm: nil, sleepNeedMinutes: 480, now: now))
    return ScrollView {
        VStack(spacing: 16) {
            NightSummaryCard(style: .full, previewSummary: full)
            NightSummaryCard(style: .compact, previewSummary: full)
            NightSummaryCard(style: .full, previewSummary: empty)
        }.padding()
    }
}
#endif
