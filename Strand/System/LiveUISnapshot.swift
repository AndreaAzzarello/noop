import Foundation
import Combine
import StrandAnalytics
import OuraProtocol

// fork-perf: a LiveState projection for the Today rows that show strap status.
//
// Four Today rows (`LiquidLiveHR`, `LiquidBatteryButton`, `LiquidSyncStatusRow`, `LiquidStrapBatteryRow`) observed the whole
// `LiveState`, so every non-gated `@Published` that emitted (about 110 to 240 an hour in the background, mostly an equal
// value written again) re-evaluated all four, ~6,900 bodies a day. They observe this object instead: it mirrors only the
// handful of properties those rows read, drops an emission that does not change the value, and sends its change notice
// through `LiveUIGate`, so in the background it is held until the app is active again. `LiveState` itself is unchanged and
// every other subscriber of it (Smart Wake, the Live Activity, widgets, the other screens) sees what it saw before.

/// The properties the four rows read, with the same names and types as on `LiveState`.
@MainActor
final class LiveUISnapshot: ObservableObject {

    @UIGated private(set) var connected: Bool
    @UIGated private(set) var heartRate: Int?
    @UIGated private(set) var backfilling: Bool
    @UIGated private(set) var activeIsWhoop: Bool
    @UIGated private(set) var batteryPct: Double?
    @UIGated private(set) var charging: Bool?
    @UIGated private(set) var ouraBatteryPct: Int?
    @UIGated private(set) var ouraWearState: OuraWearState?
    @UIGated private(set) var syncChunksThisSession: Int
    @UIGated private(set) var pagesBehindAtConnect: Int?
    @UIGated private(set) var lastSyncedAt: TimeInterval?
    /// Whether `LiveState.lastSyncError` is set. The Sleep banner reads only that, not the message.
    @UIGated private(set) var hasSyncError: Bool
    /// `LiveState.batteryEstimate`, recomputed when its inputs (the banked samples, the rated hours) change.
    @UIGated private(set) var batteryEstimate: BatteryEstimator.Estimate?

    private weak var source: LiveState?

    /// Append a line to the strap log without observing `LiveState`: for a leaf that only writes to it (the Sleep marks).
    func appendLog(_ line: String) { source?.append(log: line) }
    private var subscriptions: [AnyCancellable] = []

    /// The snapshot for `live`: one per `LiveState` instance, kept for the life of the app (the app has one).
    private static var current: LiveUISnapshot?
    static func shared(for live: LiveState) -> LiveUISnapshot {
        if let current, current.source === live { return current }
        let made = LiveUISnapshot(live: live)
        current = made
        return made
    }

    init(live: LiveState) {
        source = live
        _connected = UIGated(wrappedValue: live.connected)
        _heartRate = UIGated(wrappedValue: live.heartRate)
        _backfilling = UIGated(wrappedValue: live.backfilling)
        _activeIsWhoop = UIGated(wrappedValue: live.activeIsWhoop)
        _batteryPct = UIGated(wrappedValue: live.batteryPct)
        _charging = UIGated(wrappedValue: live.charging)
        _ouraBatteryPct = UIGated(wrappedValue: live.ouraBatteryPct)
        _ouraWearState = UIGated(wrappedValue: live.ouraWearState)
        _syncChunksThisSession = UIGated(wrappedValue: live.syncChunksThisSession)
        _pagesBehindAtConnect = UIGated(wrappedValue: live.pagesBehindAtConnect)
        _lastSyncedAt = UIGated(wrappedValue: live.lastSyncedAt)
        _hasSyncError = UIGated(wrappedValue: live.lastSyncError != nil)
        _batteryEstimate = UIGated(wrappedValue: live.batteryEstimate)

        // `$x` publishes in `willSet`, so each sink takes the NEW value from its argument, never from `live`. The
        // current value `$x` replays on subscribe is dropped: it was read above.
        subscriptions = [
            live.$connected.dropFirst().removeDuplicates().sink { [weak self] in self?.connected = $0 },
            live.$heartRate.dropFirst().removeDuplicates().sink { [weak self] in self?.heartRate = $0 },
            live.$backfilling.dropFirst().removeDuplicates().sink { [weak self] in self?.backfilling = $0 },
            live.$activeIsWhoop.dropFirst().removeDuplicates().sink { [weak self] in self?.activeIsWhoop = $0 },
            live.$batteryPct.dropFirst().removeDuplicates().sink { [weak self] in self?.batteryPct = $0 },
            live.$charging.dropFirst().removeDuplicates().sink { [weak self] in self?.charging = $0 },
            live.$ouraBatteryPct.dropFirst().removeDuplicates().sink { [weak self] in self?.ouraBatteryPct = $0 },
            live.$ouraWearState.dropFirst().removeDuplicates().sink { [weak self] in self?.ouraWearState = $0 },
            live.$syncChunksThisSession.dropFirst().removeDuplicates().sink { [weak self] in self?.syncChunksThisSession = $0 },
            live.$pagesBehindAtConnect.dropFirst().removeDuplicates().sink { [weak self] in self?.pagesBehindAtConnect = $0 },
            live.$lastSyncedAt.dropFirst().removeDuplicates().sink { [weak self] in self?.lastSyncedAt = $0 },
            live.$lastSyncError.dropFirst().map { $0 != nil }.removeDuplicates().sink { [weak self] in self?.hasSyncError = $0 },
            Publishers.CombineLatest(live.$batterySamples, live.$batteryRatedHours)
                .dropFirst()
                .map { BatteryEstimator.estimate(samples: $0, ratedHours: $1) }
                .removeDuplicates()
                .sink { [weak self] in self?.batteryEstimate = $0 },
        ]
    }
}
