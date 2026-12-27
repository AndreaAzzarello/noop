import Foundation
import StrandAnalytics
import WhoopStore

/// fork: the app side of the ghost run: which earlier runs can be raced, their distance over time, and the one
/// chosen for the workout in progress.
enum ForkGhost {

    /// The Experimental switch; absent means off.
    static let enabledKey = "noop.fork.ghostRun"
    static let referenceKey = "noop.fork.ghostRun.reference"
    static let sportKey = "running"

    struct Reference: Codable, Equatable {
        var refStartTs: Int
        var run: ForkGhostRun
    }

    /// An earlier run with timed points, and where those points are.
    struct Candidate: Identifiable {
        let row: WorkoutRow
        let pointsKey: String
        /// Recorded by NOOP on this phone, so already spaced as the live recorder spaces fixes.
        let isPhoneTrack: Bool
        /// The points belong to a longer Watch workout and are cut to the row's window.
        let clip: Bool
        var id: String { "\(row.startTs)|\(pointsKey)" }
    }

    static func candidates(rows: [WorkoutRow], healthRows: [WorkoutRow],
                           hasPoints: (String) -> Bool) -> [Candidate] {
        rows.compactMap { row in
            guard WorkoutSource.sportKey(row.sport) == sportKey else { return nil }
            let kind = WorkoutSource.classify(row.source)
            let own = RouteStore.key(startTs: row.startTs, sport: row.sport)
            if hasPoints(own) {
                return Candidate(row: row, pointsKey: own, isPhoneTrack: kind == .manual || kind == .detected,
                                 clip: false)
            }
            guard kind != .apple, let watch = ForkRouteAnalysis.bestWatchRow(for: row, among: healthRows)
            else { return nil }
            let key = RouteStore.key(startTs: watch.startTs, sport: watch.sport)
            return hasPoints(key) ? Candidate(row: row, pointsKey: key, isPhoneTrack: false, clip: true) : nil
        }
    }

    /// Distance over time, measured as the live recorder measures it: its `TrackFilter`, then Haversine legs.
    /// `thin` adds its 5 m distance filter, for tracks denser than the phone's (the Watch's).
    /// `startMs` and `endMs` are the workout's window: a cached fix from before the start counts from the start,
    /// as on the live side.
    static func profile(_ points: [WorkoutRoutePoint], thin: Bool, pauseSeconds: Double,
                        startMs: Int64 = 0, endMs: Int64? = nil) -> ForkGhostRun? {
        var kept: [WorkoutRoutePoint] = []
        var meters: [Double] = []
        for point in ForkRouteAnalysis.clean(points) {
            guard let last = kept.last, let total = meters.last else {
                kept.append(point)
                meters.append(0)
                continue
            }
            let leg = RouteMath.haversineMeters(.init(last.lat, last.lon), .init(point.lat, point.lon))
            if thin && leg < 5 { continue }
            kept.append(point)
            meters.append(total + leg)
        }
        return ForkGhostRun(cumulativeMeters: meters, timesMs: kept.map { max($0.tMs, startMs) },
                            pauseSeconds: pauseSeconds, endMs: endMs)
    }

    static func reference(for candidate: Candidate, defaults: UserDefaults = .standard) -> Reference? {
        let row = candidate.row
        var points = RoutePointStore.load(for: candidate.pointsKey, from: defaults) ?? []
        if candidate.clip { points = ForkRouteAnalysis.clip(points, startTs: row.startTs, endTs: row.endTs) }
        let pause = row.durationS.map { max(0, Double(row.endTs - row.startTs) - $0) } ?? 0
        return profile(points, thin: !candidate.isPhoneTrack, pauseSeconds: pause,
                       startMs: Int64(row.startTs) * 1000, endMs: Int64(row.endTs) * 1000)
            .map { Reference(refStartTs: row.startTs, run: $0) }
    }

    // MARK: The chosen reference

    /// Stored with the start of the workout it was chosen for, so no other workout can show it.
    private struct Bound: Codable {
        var workoutStartSec: Int
        var reference: Reference
    }

    /// Chosen on the start screen, taken by the next workout.
    @MainActor static var pending: Reference?
    /// The last decode, so the live screen does not parse thousands of points every second.
    @MainActor private static var decoded: (data: Data, bound: Bound)?

    @MainActor static func bind(workoutStartSec: Int, sport: String, defaults: UserDefaults = .standard) {
        clear(defaults)
        defer { pending = nil }
        guard let pending, defaults.bool(forKey: enabledKey), WorkoutSource.sportKey(sport) == sportKey,
              let data = try? JSONEncoder().encode(Bound(workoutStartSec: workoutStartSec, reference: pending))
        else { return }
        defaults.set(data, forKey: referenceKey)
    }

    @MainActor static func reference(workoutStartSec: Int, defaults: UserDefaults = .standard) -> Reference? {
        guard defaults.bool(forKey: enabledKey), let data = defaults.data(forKey: referenceKey) else { return nil }
        if decoded?.data != data {
            guard let bound = try? JSONDecoder().decode(Bound.self, from: data) else { return nil }
            decoded = (data, bound)
        }
        return decoded?.bound.workoutStartSec == workoutStartSec ? decoded?.bound.reference : nil
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: referenceKey)
    }
}
