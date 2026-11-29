import Foundation
import Combine

// fork-perf: TEMP — which `LiveState` properties still emit while the app is in the background. Remove with the TEMP commit.

/// Counts, per property and per hour, the emissions of every non-gated `@Published` property of `LiveState` while the app
/// is `.background`. Those are the ones that still send `objectWillChange` through the gate (`@UIGated` ones are held), so
/// the sum is what is left of `rlWillChange` in the background, and the names say which writer to look at.
///
/// An emission is counted whether or not the value changed: `@Published` publishes on every assignment, and an assignment
/// of an equal value is exactly the kind of writer this is meant to find. Names and counts only, no values.
enum ForkBgPublishes {

    static let label = "bg publishes"

    @discardableResult
    static func note(_ name: String) -> Bool {
        guard LiveUIGate.current.state == .background else { return true }
        store.add(name, hour: ForkEnergyCounters.bucket(for: Date(), timeZone: .current))
        return true
    }

    /// One subscription per property. The current value that `$x` replays on subscribe is dropped.
    @MainActor
    static func observe(_ live: LiveState) -> [AnyCancellable] {
        func watch<T>(_ name: String, _ publisher: Published<T>.Publisher) -> AnyCancellable {
            publisher.dropFirst().sink { _ in note(name) }
        }
        return [
            watch("connected", live.$connected), watch("bonded", live.$bonded),
            watch("encryptedBond", live.$encryptedBond), watch("historyReady", live.$historyReady),
            watch("connectSettled", live.$connectSettled), watch("streamingLiveHR", live.$streamingLiveHR),
            watch("liveFeedActive", live.$liveFeedActive), watch("ouraWearState", live.$ouraWearState),
            watch("activeIsWhoop", live.$activeIsWhoop), watch("batteryRatedHours", live.$batteryRatedHours),
            watch("strapRange", live.$strapRange), watch("rrTransport", live.$rrTransport),
            watch("advertisingName", live.$advertisingName), watch("strapFirmware", live.$strapFirmware),
            watch("rebootInProgress", live.$rebootInProgress), watch("renameStatus", live.$renameStatus),
            watch("extendedBatteryProbe", live.$extendedBatteryProbe), watch("bodyLocationProbe", live.$bodyLocationProbe),
            watch("featureFlagProbe", live.$featureFlagProbe), watch("ecgProbe", live.$ecgProbe),
            watch("whoop5Variant", live.$whoop5Variant), watch("deviceConfigProbe", live.$deviceConfigProbe),
            watch("r22DisableReport", live.$r22DisableReport), watch("ecgRawDataGate", live.$ecgRawDataGate),
            watch("worn", live.$worn), watch("historySyncExperimental", live.$historySyncExperimental),
            watch("pagesBehindAtConnect", live.$pagesBehindAtConnect), watch("sustainedEmptyOffload", live.$sustainedEmptyOffload),
            watch("strapNeedsReboot", live.$strapNeedsReboot), watch("lastSyncedAt", live.$lastSyncedAt),
            watch("lastSyncError", live.$lastSyncError), watch("backfilling", live.$backfilling),
            watch("historyPendingSync", live.$historyPendingSync), watch("rejectedFramesUnarchived", live.$rejectedFramesUnarchived),
            watch("r22FlagsAccepted", live.$r22FlagsAccepted), watch("puffinCaptureCount", live.$puffinCaptureCount),
            watch("puffinCaptureURL", live.$puffinCaptureURL), watch("pairingHint", live.$pairingHint),
            watch("reconnectGuide", live.$reconnectGuide), watch("standardHRMode", live.$standardHRMode),
        ]
    }

    /// "<day> bg publishes: total=N | 1) lastSyncError=n | …" and the per-hour line. Empty with nothing counted that day.
    static func reportLines(day: String) -> [String] {
        ForkBgBodies.lines(day: day, hours: store.snapshot(), label: label)
    }

    /// Writes the file now (app going to background, report being exported).
    static func flush() { store.persist() }

    static let store = ForkBgBodies.Store(fileURL: ForkEnergyCounters.defaultFileURL()?
        .deletingLastPathComponent().appendingPathComponent("bg-publishes.json"))
}
