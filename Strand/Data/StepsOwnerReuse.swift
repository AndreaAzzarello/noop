import Foundation

// fork-perf: carries each calibration day's resolved owner and gravity witness from one re-score pass to the next, so a
// closed day does not repeat its owner queries and gravity fingerprint.

/// What the steps-calibration fold may skip, and the proof it needs to skip it.
///
/// A day's owner comes from the registry (`dayOwnership`, the device rows' id / sourceKind / status / order, the active
/// id) and, with several devices, from which of them has heart rate in the day's window (`hrSample`, `ppgHrSample`). Its
/// gravity witness is a COUNT/MAX over `gravitySample` in that window for that owner. So a remembered `(owner, key)` is
/// still the answer when (1) the registry's owner epoch and the active / fallback ids are unchanged, (2) the store
/// instance and its UPDATE/DELETE epoch are unchanged and no row was inserted into a scored stream at or before the day's
/// window end (`scoringLowWater`), and (3) the window itself is the same. Anything else, including a failed read when the
/// entry was made, falls back to the full queries.
struct StepsOwnerReuse: Sendable {

    /// Pass-wide inputs an entry is only valid under. `ownerEpoch` must be read BEFORE the registry rows the pass uses.
    struct Witness: Equatable, Sendable {
        var ownerEpoch: Int
        var activeId: String
        var fallbackId: String
    }

    struct Entry: Equatable, Sendable {
        var owner: String
        /// `StepsMotionCache.cacheKey` of the day's gravity witness. Entries without one are never made.
        var key: String
        var from: Int
        var to: Int
    }

    var witness: Witness?
    var entries: [String: Entry] = [:]

    /// The entry for `day` when it may be reused for the window `[from, to]`, else nil.
    func entry(day: String, from: Int, to: Int, witness current: Witness, lowWater: Int?) -> Entry? {
        guard witness == current, let lowWater, to < lowWater,
              let entry = entries[day], entry.from == from, entry.to == to else { return nil }
        return entry
    }
}
