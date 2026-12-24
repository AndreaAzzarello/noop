import Foundation
import StrandAnalytics
import WhoopProtocol
import WhoopStore

/// fork: reads what `AlertnessForecast.forecast` needs and answers with a state the card can draw.
///
/// Nothing is stored and no timer runs: the card asks when Sleep appears and when history refreshes
/// (`repo.refreshSeq`). The model is a few hundred multiplications, so there is no memo either.
/// The wake, the naps and the pause rule are the energy battery's (`ForkEnergyBankDay.nightAndNaps`), and
/// the bedtime is the Night card's (`SleepNeedPlan` over the same alarms), so the screens cannot disagree.
@MainActor
enum ForkAlertnessDay {

    /// UserDefaults key of the Experimental switch (Settings > Experimental). Off by default.
    nonisolated static let enabledKey = "noop.fork.alertness"

    /// Ours: with no readable body clock, the temperature minimum is put this long after the habitual
    /// midsleep (04:30 for a 23:00-07:00 sleeper, the same 04:30 the engine's reference uses).
    static let midsleepToTempMinHours = 1.5

    /// Where the temperature minimum came from, so the card can say how much to trust the windows.
    enum PhaseSource: Equatable {
        case measured       // a solid fit of the last two weeks
        case approximate    // a thin but readable fit
        case fromSleep      // no readable body clock: estimated from the usual sleep times
    }

    struct Ready {
        let forecast: AlertnessForecast.Result
        let phase: PhaseSource
        /// The curve ends at the plan's bedtime; false = at the wake plus the day not spent asleep.
        let endIsBedtime: Bool
        let endTs: Int
        let wake: Int
    }

    enum State {
        case ready(Ready)
        case noNight
        /// The last wake is more than a day old, or the last night began 40 h ago: the curve stops rather than guess.
        case paused
        /// No readable body clock and no usual sleep times to fall back on.
        case noPhase
    }

    static func today(repo: Repository, behavior: BehaviorStore, phase: CircadianEngine.PhaseEstimate?,
                      now: Date = Date()) async -> State {
        let nowTs = Int(now.timeIntervalSince1970)
        let sessions = await repo.allSleepSessions(days: 4)
        guard let latest = SleepModel.navDays(navSessions: sessions).first else { return .noNight }
        let habitual = await repo.habitualMidsleepSec()
        guard let night = ForkEnergyBankDay.nightAndNaps(latest, habitualMidsleepSec: habitual),
              night.wake < nowTs else { return .noNight }
        if nowTs - night.wake > 86_400 || EnergyBank.isPaused(now: nowTs, nightOnset: night.onset) { return .paused }
        guard let tempMin = tempMin(phase: phase, habitualMidsleepSec: habitual) else { return .noPhase }

        // Tonight's bedtime exactly as the Night card resolves it.
        let alarms = NightAlarmResolver.resolve(behavior: behavior, now: now)
        let next = NightSummary.resolveNextAlarm(smartWake: alarms.smartWake, strapAlarm: alarms.strapAlarm, now: now)
        let stored = WindDownNudge.sleepNeedMinutes
        let adaptive = await TonightSleepNeed.adaptive(repo: repo)
        let plan = SleepNeedPlan.make(
            adaptive: adaptive != nil, storedNeedMin: stored,
            personalBaseMin: adaptive?.personalBaseMin ?? Double(stored),
            effort: adaptive?.effort, debtMin: adaptive?.debtMin ?? 0, latestWake: next?.latest, now: now)
        let end = curveEnd(wake: night.wake, bedtime: plan.bedtime, needMin: plan.totalMin)

        let blocks = sessions.filter { $0.endTs <= nowTs }
            .map { AlertnessForecast.Block(start: $0.effectiveStartTs, end: $0.endTs) }
        let tz = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(night.wake)))
        guard let forecast = AlertnessForecast.forecast(sleeps: blocks, wake: night.wake, end: end.ts,
                                                        tempMinHour: tempMin.hour, tzOffsetSeconds: tz) else {
            return .noNight
        }
        return .ready(Ready(forecast: forecast, phase: tempMin.source, endIsBedtime: end.isBedtime,
                            endTs: end.ts, wake: night.wake))
    }

    /// A readable fit wins (`.unreadable` still carries a `tempMinHour`, which is never used); otherwise the usual
    /// midsleep gives a declared estimate; nil when neither exists. Pure, so the rule is testable.
    static func tempMin(phase: CircadianEngine.PhaseEstimate?, habitualMidsleepSec: Int?)
        -> (hour: Double, source: PhaseSource)? {
        if let phase, phase.confidence != .unreadable, phase.tempMinHour.isFinite {
            return (phase.tempMinHour, phase.confidence == .solid ? .measured : .approximate)
        }
        guard let mid = habitualMidsleepSec else { return nil }
        let hour = (Double(mid) / 3_600 + midsleepToTempMinHours).truncatingRemainder(dividingBy: 24)
        return (hour < 0 ? hour + 24 : hour, .fromSleep)
    }

    /// The plan's bedtime when it falls within a day after the wake; else the wake plus the day not spent asleep (24 h
    /// minus the need). A bedtime further out (the next alarm is days away, say Monday's on a Friday) is NOT clamped
    /// and called a bedtime: that would print a time the Night card does not show. Pure.
    static func curveEnd(wake: Int, bedtime: Date?, needMin: Int) -> (ts: Int, isBedtime: Bool) {
        if let bedtime {
            let ts = Int(bedtime.timeIntervalSince1970)
            if ts > wake, ts <= wake + 86_400 { return (ts, true) }
        }
        return (wake + 86_400 - needMin * 60, false)
    }
}
