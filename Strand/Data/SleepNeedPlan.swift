import Foundation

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
        return SleepNeedPlan(baseMin: base, effortExtraMin: effortExtra, debtExtraMin: debtExtra, totalMin: total,
                             latencyMin: latency,
                             bedtime: NightSummary.recommendedBedtime(latestWake: latestWake,
                                                                      sleepNeedMinutes: total + latency, now: now))
    }

    static func effortShare(_ effort: Double?) -> Int {
        guard let effort, effort.isFinite else { return 0 }
        let raw = max(0, min(100, effort) - effortThreshold) * effortMinutesPerPoint
        return min(maximumEffortExtraMin, Int(raw.rounded()))
    }

    private static func clamp(_ minutes: Int) -> Int { min(maximumNeedMin, max(minimumNeedMin, minutes)) }
}
