import Foundation
import WhoopStore

/// fork: G02/G03. Tonight's sleep need and the bedtime derived from it, as ONE pure function.
///
/// Nothing here reads a store, a clock or UserDefaults: the caller passes every figure, so the Night card and the
/// wind-down nudge cannot end up with two different numbers for the same concept.
///
/// - Adaptive off (the default): the need is the stored one (480 min today), no extras, no falling-asleep margin.
///   The result reproduces `NightSummary.recommendedBedtime` as it was before this type existed.
/// - Adaptive on: personal base + an Effort share + the accumulated debt, clamped, plus a falling-asleep margin.
///   The Effort share is a PLANNING ESTIMATE, not a measurement: nothing in the codebase or the literature
///   validates a minutes-per-Effort mapping, so it is small, capped and documented as such.
struct SleepNeedPlan: Equatable {

    /// Hard bounds on the need, the same 5 h…11 h the wind-down nudge has always clamped to.
    static let minimumNeedMin = 300
    static let maximumNeedMin = 660
    /// Effort (0…100) below this adds nothing: an ordinary day does not raise the need.
    static let effortThreshold = 40.0
    /// Minutes of extra need per Effort point above the threshold.
    static let effortMinutesPerPoint = 0.75
    /// Cap on the Effort share.
    static let maximumEffortExtraMin = 45
    /// Cap on the debt share: the ledger can read hours, but one night repays only so much.
    static let maximumDebtExtraMin = 60
    /// Time to fall asleep, added in front of the need when computing the bedtime (adaptive only).
    static let fallingAsleepMarginMin = 15

    /// The personal need the extras are added to (adaptive) or the stored need (not adaptive).
    let baseMin: Int
    let effortExtraMin: Int
    let debtExtraMin: Int
    /// `base + extras`, clamped to `minimumNeedMin...maximumNeedMin`.
    let totalMin: Int
    let latencyMin: Int
    /// Latest bedtime that gives `totalMin + latencyMin` before `latestWake`; nil when the wake is unknown or the
    /// bedtime is already past (advice about the past is not advice).
    let bedtime: Date?

    /// `totalMin + latencyMin`: the span from lying down to the latest wake, the one number the nudge subtracts.
    var inBedMin: Int { totalMin + latencyMin }

    /// True for a plan made with the adaptive toggle on: only those carry the falling-asleep margin.
    var isAdaptive: Bool { latencyMin > 0 }

    /// - Parameters:
    ///   - storedNeedMin: `WindDownNudge.sleepNeedMinutes` (already clamped); the base when `adaptive` is false.
    ///   - personalBaseMin: `SleepModel.debtNeedMin(days:)`; 480 with fewer than seven nights.
    ///   - effort: today's Effort, 0…100; nil (not scored yet) adds nothing.
    ///   - debtMin: magnitude of `SleepModel.debtLedger(...)`, ≥ 0; the ledger already decays it (0.55 carry), windows it
    ///     to 14 nights and skips nights without data.
    static func make(adaptive: Bool, storedNeedMin: Int, personalBaseMin: Double,
                     effort: Double?, debtMin: Double, latestWake: Date?, now: Date) -> SleepNeedPlan {
        let base: Int
        let effortExtra: Int
        let debtExtra: Int
        let latency: Int
        if adaptive {
            base = clamp(personalBaseMin.isFinite ? Int(personalBaseMin.rounded()) : 480)
            effortExtra = effortShare(effort)
            debtExtra = debtMin.isFinite ? min(maximumDebtExtraMin, max(0, Int(debtMin.rounded()))) : 0
            latency = fallingAsleepMarginMin
        } else {
            base = clamp(storedNeedMin)
            effortExtra = 0
            debtExtra = 0
            latency = 0
        }
        let total = clamp(base + effortExtra + debtExtra)
        // Adaptive: the bedtime uses the same 5-minute steps as the nudge, so the card and the reminder name one time.
        // Off: the exact stored need, as before.
        let span = adaptive ? steppedMinutes(total + latency) : total + latency
        return SleepNeedPlan(baseMin: base, effortExtraMin: effortExtra, debtExtraMin: debtExtra, totalMin: total,
                             latencyMin: latency,
                             bedtime: NightSummary.recommendedBedtime(latestWake: latestWake,
                                                                      sleepNeedMinutes: span, now: now))
    }

    /// The nudge and the adaptive bedtime move in steps of this many minutes: a time that drifts by one minute with every
    /// Effort point would re-arm the reminder on nearly every refresh for no benefit the wearer could notice.
    static let nudgeStepMin = 5

    static func steppedMinutes(_ minutes: Int) -> Int {
        Int((Double(minutes) / Double(nudgeStepMin)).rounded()) * nudgeStepMin
    }

    /// The hours and minutes of Smart Alarm's "The nudge fires %lldh %lldm before this." caption. Adaptive off keeps the
    /// pre-G02 pair exactly (the stored need's whole hours, the lead's minutes as typed), for every lead. Adaptive on states
    /// the real gap between the reminder and the wake time: the effective in-bed span plus the lead.
    static func nudgeLeadCaption(adaptive: Bool, storedNeedMin: Int, effectiveNeedMin: Int, leadMin: Int) -> (h: Int, m: Int) {
        guard adaptive else { return (storedNeedMin / 60, leadMin) }
        let gap = effectiveNeedMin + leadMin
        return (gap / 60, gap % 60)
    }

    static func effortShare(_ effort: Double?) -> Int {
        guard let effort, effort.isFinite else { return 0 }
        let raw = max(0, min(100, effort) - effortThreshold) * effortMinutesPerPoint
        return min(maximumEffortExtraMin, Int(raw.rounded()))
    }

    private static func clamp(_ minutes: Int) -> Int { min(maximumNeedMin, max(minimumNeedMin, minutes)) }
}

/// fork: G02/G03. The ONE place that turns app data into `SleepNeedPlan` inputs, shared by the Night card and the
/// wind-down nudge sync, so the two cannot resolve the debt or the base separately.
///
/// The ledger needs 15 days of sessions (naps are credited exactly as on the Sleep tab), so its figures are memoized on
/// an in-memory data key: a refresh that moves neither the days nor the newest session reuses them and reads nothing.
@MainActor
enum TonightSleepNeed {
    /// `Bool`, default off. Not in the `.noopbak` whitelist.
    static let enabledKey = "noop.fork.adaptiveSleepNeed"
    /// `Int`, the last `SleepNeedPlan.inBedMin` the sync computed; read by `WindDownNudge.effectiveNeedMinutes`.
    static let tonightKey = "noop.fork.adaptiveSleepNeed.tonightMin"
    static let sessionDays = 15

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// What the base and the debt were computed from. Cheap and in memory, so a caller can compare it without a read.
    struct DataKey: Equatable {
        let days: Int
        let lastDay: String?
        let lastTotal: Double?
        let newestSessionEnd: Int?
    }

    /// Every input a Night card load depends on, cheap enough to sit in a SwiftUI task key. With the toggle off only
    /// `enabled` and `stored` are set, so a change of data or Effort never restarts the card's load; with it on, `effort`
    /// is the Effort SHARE (minutes), which does not move below the 40 threshold.
    struct LoadKey: Equatable {
        let enabled: Bool
        let stored: Int
        let data: DataKey?
        let effort: Int?
    }

    private static var memo: (key: DataKey, base: Double, debt: Double)?

    static func dataKey(_ repo: Repository) -> DataKey {
        DataKey(days: repo.days.count, lastDay: repo.days.last?.day, lastTotal: repo.days.last?.totalSleepMin,
                newestSessionEnd: repo.sleeps.map(\.endTs).max())
    }

    static func loadKey(_ repo: Repository) -> LoadKey {
        let enabled = isEnabled
        return loadKey(enabled: enabled, stored: WindDownNudge.sleepNeedMinutes,
                       data: enabled ? dataKey(repo) : nil, strain: repo.today?.strain)
    }

    /// The key from primitives, so the rule is testable without a repository.
    static func loadKey(enabled: Bool, stored: Int, data: DataKey?, strain: Double?) -> LoadKey {
        guard enabled else { return LoadKey(enabled: false, stored: stored, data: nil, effort: nil) }
        return LoadKey(enabled: true, stored: stored, data: data, effort: strain.map { SleepNeedPlan.effortShare($0) })
    }

    /// The adaptive figures, or nil with the toggle off (nothing is read then). Reads 15 days of sessions only when the
    /// data key moved since the last call.
    static func adaptive(repo: Repository) async -> NightSummary.AdaptiveNeed? {
        guard isEnabled else { return nil }
        return await figures(repo: repo)
    }

    /// The memoized figures regardless of the toggle (the switch computes them before it turns the flag on).
    private static func figures(repo: Repository) async -> NightSummary.AdaptiveNeed {
        if let memo, memo.key == dataKey(repo) { return fresh(memo.base, memo.debt, repo) }
        let sessions = await repo.allSleepSessions(days: sessionDays)
        let habitual = await repo.habitualMidsleepSec()
        let days = repo.days
        let nav = SleepModel.navDays(navSessions: sessions)
        let naps = SleepModel.napSleepMinutesByDay(navDays: nav, habitualMidsleepSec: habitual)
        let base = SleepModel.debtNeedMin(days: days)
        let debt = SleepModel.debtLedger(days: days, napSleepMinByDay: naps).magnitudeMin
        memo = (dataKey(repo), base, debt)
        return fresh(base, debt, repo)
    }

    private static func fresh(_ base: Double, _ debt: Double, _ repo: Repository) -> NightSummary.AdaptiveNeed {
        NightSummary.AdaptiveNeed(personalBaseMin: base, effort: repo.today?.strain, debtMin: debt)
    }

    /// The last adaptive figures without a read, for a card drawn before its load; nil when none were computed yet.
    static func cachedAdaptive(repo: Repository) -> NightSummary.AdaptiveNeed? {
        guard isEnabled, let memo else { return nil }
        return fresh(memo.base, memo.debt, repo)
    }

    /// Writes tonight's in-bed span for the nudge and reschedules it only when the value changed. Call after a refresh.
    static func syncNudge(repo: Repository, defaults: UserDefaults = .standard,
                          reschedule: @MainActor () -> Void = { WindDownNudge.rescheduleIfEnabled() }) async {
        guard isEnabled, let figures = await adaptive(repo: repo) else { return }
        let plan = SleepNeedPlan.make(adaptive: true, storedNeedMin: WindDownNudge.sleepNeedMinutes,
                                      personalBaseMin: figures.personalBaseMin, effort: figures.effort,
                                      debtMin: figures.debtMin, latestWake: nil, now: Date())
        store(inBedMin: plan.inBedMin, defaults: defaults, reschedule: reschedule)
    }

    static let nudgeStepMin = SleepNeedPlan.nudgeStepMin

    static func steppedMinutes(_ minutes: Int) -> Int { SleepNeedPlan.steppedMinutes(minutes) }

    /// Stores `inBedMin` rounded to `nudgeStepMin` and reschedules only when that rounded value differs from the stored
    /// one. Returns whether it rescheduled.
    @discardableResult
    static func store(inBedMin: Int, defaults: UserDefaults = .standard, reschedule: @MainActor () -> Void) -> Bool {
        let stepped = steppedMinutes(inBedMin)
        guard defaults.object(forKey: tonightKey) as? Int != stepped else { return false }
        defaults.set(stepped, forKey: tonightKey)
        reschedule()
        return true
    }

    /// The settings switch as the card calls it: turning on computes tonight's stepped span first (one read of 15 days at
    /// most, memoized), so the reminder is re-armed once with the right value; turning off needs no read.
    static func setEnabled(_ on: Bool, repo: Repository) async {
        await setEnabled(on, defaults: .standard, reschedule: { WindDownNudge.rescheduleIfEnabled() }) {
            let f = await figures(repo: repo)
            let plan = SleepNeedPlan.make(adaptive: true, storedNeedMin: WindDownNudge.sleepNeedMinutes,
                                          personalBaseMin: f.personalBaseMin, effort: f.effort, debtMin: f.debtMin,
                                          latestWake: nil, now: Date())
            return steppedMinutes(plan.inBedMin)
        }
    }

    /// Bumped by every switch request. Turning ON suspends during the read of 15 days of sessions; an OFF flip in that
    /// window must not be undone when the read resumes, so the resume writes only if no newer request arrived.
    private static var requestGeneration = 0

    /// The switch with its read injected, so the race is testable without a store or a notification center.
    static func setEnabled(_ on: Bool, defaults: UserDefaults, reschedule: @MainActor () -> Void,
                           compute: () async -> Int) async {
        requestGeneration += 1
        let mine = requestGeneration
        guard on else { setEnabled(false, tonightMin: nil, defaults: defaults, reschedule: reschedule); return }
        let minutes = await compute()
        guard mine == requestGeneration else { return }
        setEnabled(true, tonightMin: minutes, defaults: defaults, reschedule: reschedule)
    }

    /// The settings switch. Turning it off drops the stored span, so the nudge is back at the stored need (480) at once;
    /// turning it on stores `tonightMin` first. Either way the nudge is rescheduled now, not at the next refresh.
    static func setEnabled(_ on: Bool, tonightMin: Int?, defaults: UserDefaults = .standard,
                           reschedule: @MainActor () -> Void = { WindDownNudge.rescheduleIfEnabled() }) {
        defaults.set(on, forKey: enabledKey)
        if on, let tonightMin { defaults.set(tonightMin, forKey: tonightKey) } else { defaults.removeObject(forKey: tonightKey) }
        reschedule()
    }
}
