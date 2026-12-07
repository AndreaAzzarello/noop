import Foundation
@preconcurrency import WhoopStore

// fork-perf: TEMP. Measure-only: nothing here feeds a score or a cache decision.

/// The part of a scored night that is written to the store, projected so two passes can be compared exactly.
///
/// At local midnight the learned sleep traits (`sleepConsistency`, `habitualMidsleep`) move because the night that just
/// finished joins their window, the whole day cache is dropped and all 21 nights are re-scored. Those traits feed every
/// night's main-night pick and Rest composite, so whether an OLD night really changes is a question about data, not
/// something to assume. This is the comparison that answers it, with exact (bitwise-equal) values.
public struct PersistedDayOutputs: Equatable, Sendable {
    public let daily: DailyMetric
    public let cachedSleep: [CachedSleepSession]
    public let restScore: Double?

    public init(daily: DailyMetric, cachedSleep: [CachedSleepSession], restScore: Double?) {
        self.daily = daily; self.cachedSleep = cachedSleep; self.restScore = restScore
    }
}

public enum HabitualDropMeasure {
    /// The config-signature fields the learned sleep traits account for.
    static let habitualFields: Set<String> = ["sleepNeedHours", "sleepConsistency", "habitualMidsleep"]

    /// True when `moved` (the `changedConfigField` string, fields joined by "+") names only learned sleep traits.
    /// "first", "none", "unknown" and an empty string are not attributable and return false.
    public static func isHabitualOnly(moved: String) -> Bool {
        let parts = moved.split(separator: "+").map(String.init)
        return !parts.isEmpty && parts.allSatisfy { habitualFields.contains($0) }
    }

    public enum Verdict: Equatable, Sendable {
        /// The raw inputs are identical and the stored outputs are identical: this night never needed the re-score.
        case same
        /// The raw inputs are identical and the outputs differ: the learned traits really changed this night.
        case changed
        /// The per-day key differs (new data landed, or no earlier entry): a difference could not be put on the traits.
        case unattributable
    }

    /// Compare a night re-scored after a drop with the entry the dropped cache held for it.
    /// Only a night whose per-day key (its raw stream fingerprints) is unchanged is attributable.
    public static func verdict(priorKey: String?, priorOutputs: PersistedDayOutputs?,
                               freshKey: String?, freshOutputs: PersistedDayOutputs) -> Verdict {
        guard let priorKey, let priorOutputs, let freshKey, priorKey == freshKey else { return .unattributable }
        return priorOutputs == freshOutputs ? .same : .changed
    }

    /// The log line for one drop, days newest first as given. nil when nothing was measured.
    public static func logLine(same: Int, changed: Int, unattributable: Int, changedDays: [String]) -> String? {
        guard same + changed + unattributable > 0 else { return nil }
        let days = changedDays.isEmpty ? "" : " changedDays=" + changedDays.joined(separator: ",")
        return "analyzeRecent habitualDrop same=\(same) changed=\(changed) unattributable=\(unattributable)\(days)"
    }
}
