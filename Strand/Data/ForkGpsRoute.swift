import Foundation

/// fork: the switch for recording a GPS route during a workout started in NOOP. On by default, which is what
/// upstream already did, so turning the fork on changes nothing until the user opts out.
///
/// With it off NOOP never touches CoreLocation (so no permission prompt either); a route the Apple Watch saved to
/// Apple Health is still shown, because reading it needs no location access.
enum ForkGpsRoute {

    /// UserDefaults key of the switch; absent means on.
    static let recordingKey = "noop.fork.gpsRouteRecording"

    static func recordingEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: recordingKey) as? Bool ?? true
    }

    /// Whether a session of `sport` arms the GPS recorder: a distance sport, and the switch on.
    static func shouldRecord(sport: String, defaults: UserDefaults = .standard) -> Bool {
        (WorkoutCatalog.sport(named: sport)?.isDistanceSport ?? false) && recordingEnabled(defaults)
    }
}
