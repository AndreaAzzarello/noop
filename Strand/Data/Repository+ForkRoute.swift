#if os(iOS)
import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics

// MARK: - Route for the workout detail (fork-only, iOS)
//
// Picks the route to draw for one workout row and does all the arithmetic off the main actor. Rule: a row from
// Apple Health uses its own route; a NOOP row uses the route of an overlapping, compatible Apple Health workout
// (the Watch) clipped to its own window, and falls back to the track the phone recorded. Read-time only: nothing
// is copied or written, and every comparison is on epoch values.

/// Everything `ForkRouteCard` shows, computed once.
struct ForkRouteData {
    /// The cleaned points, for export. Empty for a legacy route saved as a polyline only.
    var points: [WorkoutRoutePoint]
    /// Zone-coloured, simplified pieces to draw.
    var segments: [ForkRouteAnalysis.Segment]
    /// Seconds per km over the moving legs; for a legacy route, the row's own distance over its duration.
    var paceSecPerKm: Double?
    /// Distance of the drawn track, shown only when the row carries none.
    var trackDistanceM: Double
    /// Positive elevation gain; nil when the altitude is missing or untrusted (the card hides the tile).
    var elevationGainM: Double?
    var origin: ForkRouteAnalysis.Origin
}

extension Repository {

    func forkRoute(for row: WorkoutRow, zoneSet: HRZoneSet) async -> ForkRouteData? {
        // Main-actor reads first; everything after this is captured values and statics.
        let activeId = deviceId, importedIds = importedReadIds
        let kind = WorkoutSource.classify(row.source)
        let isHealth = kind == .apple
        // A track NOOP itself recorded is "on device"; one that arrived from a file or another service is "imported".
        let ownOrigin: ForkRouteAnalysis.Origin = (kind == .detected || kind == .manual) ? .phone : .imported
        var watchRows: [WorkoutRow] = []
        if !isHealth, let store = await storeHandle() {
            watchRows = (try? await store.workouts(deviceId: WorkoutSource.appleHealthSource,
                                                   from: row.startTs - 12 * 3600, to: row.endTs, limit: 50)) ?? []
        }

        struct Chosen {
            var points: [WorkoutRoutePoint]
            var legacy: [RouteMath.LatLng]
            var legacyDistanceM: Double
            var origin: ForkRouteAnalysis.Origin
        }
        let chosen: Chosen? = await Task.detached(priority: .userInitiated) { () -> Chosen? in
            let own = RouteStore.loadWithPoints(startTs: row.startTs, sport: row.sport)
            let ownPoints = ForkRouteAnalysis.clean(own?.points ?? [])
            if isHealth {
                if ownPoints.count >= 2 { return Chosen(points: ownPoints, legacy: [], legacyDistanceM: 0, origin: .imported) }
            } else {
                var watchPoints: [WorkoutRoutePoint] = []
                if let w = ForkRouteAnalysis.bestWatchRow(for: row, among: watchRows),
                   let wr = RouteStore.loadWithPoints(startTs: w.startTs, sport: w.sport) {
                    watchPoints = ForkRouteAnalysis.clean(
                        ForkRouteAnalysis.clip(wr.points ?? [], startTs: row.startTs, endTs: row.endTs))
                }
                if let p = ForkRouteAnalysis.pickSource(watch: watchPoints, phone: ownPoints) {
                    return Chosen(points: p.points, legacy: [], legacyDistanceM: 0,
                                  origin: p.origin == .phone ? ownOrigin : p.origin)
                }
            }
            // A route saved before points were kept: drawable from its polyline, in one colour.
            if let own {
                let pts = RouteMath.decode(own.polyline)
                if pts.count >= 2 {
                    return Chosen(points: [], legacy: pts, legacyDistanceM: own.distanceM,
                                  origin: ownOrigin)
                }
            }
            return nil
        }.value
        guard let chosen else { return nil }

        var hr: [HRSample] = []
        if !chosen.points.isEmpty {
            let ids = Self.workoutHrDeviceIds(source: row.source, activeStrapId: activeId, importedIds: importedIds)
            // About one sample a second: the default 8000 cap would leave a workout past ~2 h 13 min uncoloured.
            hr = await hrSamples(deviceIds: ids, from: row.startTs, to: row.endTs,
                                 limit: max(8000, row.endTs - row.startTs + 60))
        }
        let samples = hr
        return await Task.detached(priority: .userInitiated) { () -> ForkRouteData in
            if chosen.points.isEmpty {
                let secs = row.durationS ?? Double(row.endTs - row.startTs)
                let pace = RouteMath.paceSecPerKm(meters: chosen.legacyDistanceM, seconds: secs)
                return ForkRouteData(
                    points: [], segments: [.init(zone: nil, points: ForkRouteAnalysis.simplify(chosen.legacy))],
                    paceSecPerKm: pace, trackDistanceM: chosen.legacyDistanceM,
                    elevationGainM: nil, origin: chosen.origin)
            }
            let pts = chosen.points
            let stats = ForkRouteAnalysis.stats(pts)
            let zones = ForkRouteAnalysis.zones(for: pts, hr: samples.sorted { $0.ts < $1.ts }, zoneSet: zoneSet)
            let latLngs = pts.map { RouteMath.LatLng($0.lat, $0.lon) }
            return ForkRouteData(
                points: pts, segments: ForkRouteAnalysis.renderSegments(points: latLngs, zones: zones),
                paceSecPerKm: stats.paceSecPerKm, trackDistanceM: stats.distanceM,
                elevationGainM: ForkRouteAnalysis.elevationGain(of: pts),
                origin: chosen.origin)
        }.value
    }
}
#endif
