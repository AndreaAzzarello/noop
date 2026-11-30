import Foundation

/// fork: decides whether a changed widget snapshot also asks WidgetKit for a new timeline.
///
/// The heart rate and the strap battery change almost every minute, and each change used to reload every widget:
/// 152 reloads in a day, measured. Those two "live" fields now reload at most once per `liveInterval`; the snapshot is
/// still saved every time, so the next timeline WidgetKit builds on its own reads fresh values. Anything else that
/// changed (a score, the connection, the alarm, the day) reloads at once, and so does a strap battery that crosses the
/// low line in either direction, so the widget never keeps showing a low (or recovered) battery for half an hour.
///
/// Pure value logic, no WidgetKit: the table of cases runs in `StrandTests`.
enum WidgetReloadThrottle {

    /// Longest a live-only change may wait for its reload.
    static let liveInterval: TimeInterval = 30 * 60

    /// The strap's low-battery line, the one `BatteryAlertPolicy` warns at.
    static let lowBatteryThreshold = OffloadWidgetPublishGate.lowBatteryThreshold

    static func crossesLowBattery(previous: Int?, next: Int?, threshold: Int = lowBatteryThreshold) -> Bool {
        guard let previous, let next else { return false }
        return (previous <= threshold) != (next <= threshold)
    }

    /// - `onlyLiveFieldsChanged`: the heart rate and/or the battery moved and nothing else the widget renders did.
    /// - `lastReload`: when this process last asked WidgetKit for a reload (nil: never, so reload).
    static func shouldReload(onlyLiveFieldsChanged: Bool, previousBattery: Int?, nextBattery: Int?,
                             lastReload: Date?, now: Date, interval: TimeInterval = liveInterval) -> Bool {
        guard onlyLiveFieldsChanged else { return true }
        if crossesLowBattery(previous: previousBattery, next: nextBattery) { return true }
        guard let lastReload else { return true }
        return now.timeIntervalSince(lastReload) >= interval || now < lastReload   // a clock that moved back reloads
    }

    /// What a change confined to the background may reload for. The snapshot is saved either way, and the widget's own
    /// 15-minute timeline (`NOOPWidget.getTimeline`) reads it, so a reload here only buys speed, and a background reload
    /// is budgeted by WidgetKit. Only what the wearer would act on, or what would read as wrong, is worth it:
    /// the very first snapshot, the strap battery crossing the low line either way, the connection flipping, the Charge
    /// score changing, and the local day rolling over. Everything else (heart rate, Effort creeping up, a new stress
    /// hour, HRV) waits for the timeline or for the app's next foreground, which reloads once (`reloadOwed`).
    static func backgroundReloadWarranted(firstPublish: Bool, previousBattery: Int?, nextBattery: Int?,
                                          bondedChanged: Bool, chargeChanged: Bool, dayRolled: Bool) -> Bool {
        firstPublish || crossesLowBattery(previous: previousBattery, next: nextBattery)
            || bondedChanged || chargeChanged || dayRolled
    }
}

/// fork-perf: decides how much of a widget snapshot a BACKGROUND publish rebuilds.
///
/// A full build reads the Rest series, then up to 600k heart-rate rows for today's stress curve (~0.9 s of CPU, 167 times a
/// day after offloads). Two cuts, both background-only: a publish whose score inputs equal the last full build's, and whose
/// stress curve is not yet due, skips the build and only refreshes the live fields; and the stress curve is re-scored at
/// most every `stressBackgroundInterval` (a stale curve is carried forward, as for an unscorable one). The foreground always
/// builds in full.
///
/// Pure value logic: the table of cases runs in `StrandTests`.
enum WidgetBuildGate {

    /// Longest a background publish keeps the stored stress curve.
    static let stressBackgroundInterval: TimeInterval = 30 * 60

    /// Everything a full build derives its score fields from, taken BEFORE the build: the anchor day and its row's figures,
    /// the repository refresh counter (it moves with every cache change, Rest included) and the Effort scale.
    static func contentKey(anchorDay: String?, recovery: Double?, strain: Double?, hrv: Double?, restingHr: Int?,
                           refreshSeq: Int, effortScale: String) -> String {
        func f(_ v: Double?) -> String { v.map { String($0) } ?? "-" }
        return [anchorDay ?? "-", f(recovery), f(strain), f(hrv), restingHr.map(String.init) ?? "-",
                String(refreshSeq), effortScale].joined(separator: "|")
    }

    static func stressDue(background: Bool, lastScored: Date?, now: Date,
                          interval: TimeInterval = stressBackgroundInterval) -> Bool {
        guard background else { return true }
        guard let lastScored else { return true }
        let elapsed = now.timeIntervalSince(lastScored)
        return elapsed < 0 || elapsed >= interval
    }

    /// True when the build can be skipped: a background publish, the same key as the last full build, no stress curve due.
    static func canSkipBuild(background: Bool, key: String, lastKey: String?, stressDue: Bool) -> Bool {
        background && !stressDue && lastKey == key
    }
}
