import Foundation
import WhoopProtocol
@preconcurrency import WhoopStore

// fork-perf: TEMP. Measure-only: nothing here feeds a score, a write or a skip. It answers one question per phase, from the
// inputs the phase already reads: would the result have been identical to the previous pass's?

/// FNV-1a 64 over fixed-width fields. In-process comparison only, but deterministic so tests can pin it.
enum SkipMeasureHash {
    static let offset: UInt64 = 0xcbf29ce484222325
    private static let prime: UInt64 = 0x100000001b3

    static func mix(_ h: inout UInt64, _ value: UInt64) {
        var x = value
        for _ in 0..<8 { h ^= x & 0xff; h = h &* prime; x >>= 8 }
    }
    static func mix(_ h: inout UInt64, _ value: Int) { mix(&h, UInt64(bitPattern: Int64(value))) }
    static func mix(_ h: inout UInt64, _ value: Double?) {
        guard let value else { mix(&h, UInt64(0)); return }
        mix(&h, UInt64(1)); mix(&h, value.bitPattern)
    }
    static func mix(_ h: inout UInt64, _ value: Int?) {
        guard let value else { mix(&h, UInt64(0)); return }
        mix(&h, UInt64(1)); mix(&h, value)
    }
    static func mix(_ h: inout UInt64, _ value: String?) {
        guard let value else { mix(&h, UInt64(0)); return }
        mix(&h, UInt64(1))
        for b in value.utf8 { h ^= UInt64(b); h = h &* prime }
        mix(&h, value.utf8.count)
    }
}

/// Everything the banked-sleep dedup sweep (#899) is a function of: the rows it is handed per device, the bank-recency
/// witness (this pass's kept session starts), the device ids and the day window.
public struct HealInputsSignature: Equatable, Sendable {
    public let sessions: UInt64
    public let witness: UInt64

    /// `sessionsByDevice` are the rows that ENTER the sweep (already filtered to the heal window). Row order does not
    /// matter, a row's every stored field does, except for `openStarts`: a night still being written is rewritten in
    /// place every pass (later end, more stages) from newly synced heart rate, which is new input and not a re-run of
    /// the same one. Those rows are left out of `sessions` so `sessionsChanged` reports closed nights only.
    public static func make(deviceIds: [String], sessionsByDevice: [String: [CachedSleepSession]],
                            keptStarts: Set<Int>, openStarts: Set<Int> = [],
                            oldestDay: String, newestDay: String) -> HealInputsSignature {
        var sessionsHash = SkipMeasureHash.offset
        for id in deviceIds.sorted() {
            SkipMeasureHash.mix(&sessionsHash, id)
            var sum: UInt64 = 0
            let rows = (sessionsByDevice[id] ?? []).filter { !openStarts.contains($0.startTs) }
            for row in rows {
                var h = SkipMeasureHash.offset
                SkipMeasureHash.mix(&h, row.startTs); SkipMeasureHash.mix(&h, row.endTs)
                SkipMeasureHash.mix(&h, row.efficiency); SkipMeasureHash.mix(&h, row.restingHr)
                SkipMeasureHash.mix(&h, row.avgHrv); SkipMeasureHash.mix(&h, row.stagesJSON)
                SkipMeasureHash.mix(&h, row.userEdited ? 1 : 0); SkipMeasureHash.mix(&h, row.startTsAdjusted)
                sum = sum &+ h
            }
            SkipMeasureHash.mix(&sessionsHash, sum); SkipMeasureHash.mix(&sessionsHash, rows.count)
        }
        var witnessHash = SkipMeasureHash.offset
        for start in keptStarts.sorted() { SkipMeasureHash.mix(&witnessHash, start) }
        SkipMeasureHash.mix(&witnessHash, keptStarts.count)
        // The open nights are out of `sessions` (they grow in place), so their identity is kept here: a night opening or
        // closing still shows up as a change.
        for start in openStarts.sorted() { SkipMeasureHash.mix(&witnessHash, start) }
        SkipMeasureHash.mix(&witnessHash, openStarts.count)
        SkipMeasureHash.mix(&witnessHash, oldestDay); SkipMeasureHash.mix(&witnessHash, newestDay)
        for id in deviceIds.sorted() { SkipMeasureHash.mix(&witnessHash, id) }
        return HealInputsSignature(sessions: sessionsHash, witness: witnessHash)
    }
}

public enum HealSkipMeasure {
    public enum Verdict: Equatable, Sendable {
        /// Same inputs as the previous pass and that pass removed nothing: the sweep would remove nothing again.
        case skippable
        /// No earlier pass in this process to compare with.
        case first
        /// The previous sweep removed rows, so the store it left differs from what it read.
        case priorDropped
        /// The stored sessions the sweep reads differ from the previous pass's.
        case sessionsChanged
        /// The sessions are identical but the witness, device ids or day window differ.
        case witnessChanged
        /// A workout was backfilled this pass, so the heal span has other work in it.
        case backfilled
    }

    public static func verdict(previous: HealInputsSignature?, previousDroppedNothing: Bool,
                               current: HealInputsSignature, backfilledIsEmpty: Bool) -> Verdict {
        guard let previous else { return .first }
        guard previousDroppedNothing else { return .priorDropped }
        if previous.sessions != current.sessions { return .sessionsChanged }
        if previous.witness != current.witness { return .witnessChanged }
        return backfilledIsEmpty ? .skippable : .backfilled
    }
}

/// Remembers, per manual workout, the inputs of the last attempt that did NOT improve it, so a repeat of the same attempt
/// (same stored row, same heart rate in its window, same scoring inputs) can be told apart from a new one. The scoring is a
/// pure function of those inputs, so a repeat can only reach the same "no improvement" again.
public struct ManualRescoreRepeatTracker: Sendable {
    public enum Observation: Equatable, Sendable { case repeatAttempt, freshAttempt }

    private var lastNonImproving: [String: UInt64] = [:]
    public init() {}

    public static func rowKey(owner: String, startTs: Int, sport: String) -> String { "\(owner)|\(startTs)|\(sport)" }

    /// Everything `ManualWorkoutRescore.scored` and its `improves` gate read.
    public static func signature(samples: [HRSample], startTs: Int, endTs: Int, energyKcal: Double?, strain: Double?,
                                 restingHR: Double?, hrMax: Double, effortMethod: String, profileKey: String) -> UInt64 {
        var h = SkipMeasureHash.offset
        SkipMeasureHash.mix(&h, startTs); SkipMeasureHash.mix(&h, endTs)
        SkipMeasureHash.mix(&h, energyKcal); SkipMeasureHash.mix(&h, strain)
        SkipMeasureHash.mix(&h, restingHR); SkipMeasureHash.mix(&h, hrMax)
        SkipMeasureHash.mix(&h, effortMethod); SkipMeasureHash.mix(&h, profileKey)
        for s in samples { SkipMeasureHash.mix(&h, s.ts); SkipMeasureHash.mix(&h, s.bpm) }
        SkipMeasureHash.mix(&h, samples.count)
        return h
    }

    /// Record an attempt's outcome and say whether it repeated the last non-improving one.
    public mutating func attempt(rowKey: String, signature: UInt64, improved: Bool) -> Observation {
        let observation: Observation = (!improved && lastNonImproving[rowKey] == signature) ? .repeatAttempt : .freshAttempt
        if improved { lastNonImproving[rowKey] = nil } else { lastNonImproving[rowKey] = signature }
        return observation
    }

    /// Forget rows the pass no longer sees (aged out of the 14-day read, deleted).
    public mutating func prune(keeping keys: Set<String>) {
        lastNonImproving = lastNonImproving.filter { keys.contains($0.key) }
    }

    public var trackedCount: Int { lastNonImproving.count }
}
