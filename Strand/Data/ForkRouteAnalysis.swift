import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics

// MARK: - Route analysis (fork-only, pure)
//
// Everything the route card needs that is not drawing: cleaning, distance, pace, elevation gain, HR-zone
// segmentation, render simplification and the Watch/NOOP overlap rules. No SwiftUI, no CoreLocation, no
// clock and no Calendar: every comparison is on epoch values, so time zones and DST cannot enter.
// Compiled on macOS too, so `ForkRouteAnalysisTests` pins it without a phone.

enum ForkRouteAnalysis {

    // MARK: Cleaning

    /// The points `TrackFilter` accepts, in order, with their own fields intact. Running it again over points the
    /// recorder already filtered changes nothing; running it over a Watch route drops poor fixes and teleports.
    static func clean(_ points: [WorkoutRoutePoint]) -> [WorkoutRoutePoint] {
        let filter = TrackFilter()
        return points.filter {
            filter.accept(RawFix(lat: $0.lat, lon: $0.lon, accuracyM: $0.accuracyM, tMs: $0.tMs)) != nil
        }
    }

    // MARK: Distance and pace

    /// Distance over every leg, and pace over the legs that were actually being walked or run.
    struct Stats: Equatable {
        /// Sum of all Haversine legs of the cleaned points. The one distance the card shows.
        var distanceM: Double
        /// Seconds spent on legs shorter than `maxLegGapS`. Standing still produces no fixes at a 5 m distance
        /// filter, so a long gap is a stop, not slow movement.
        var movingSeconds: Double
        /// Seconds per km over the moving legs only; nil when there is no moving distance.
        var paceSecPerKm: Double?
    }

    /// A gap between two fixes longer than this is a stop and counts neither time nor distance toward pace.
    static let maxLegGapS = 30.0

    static func stats(_ points: [WorkoutRoutePoint]) -> Stats {
        guard points.count >= 2 else { return Stats(distanceM: 0, movingSeconds: 0, paceSecPerKm: nil) }
        var total = 0.0, movingM = 0.0, movingS = 0.0
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            let leg = RouteMath.haversineMeters(.init(a.lat, a.lon), .init(b.lat, b.lon))
            total += leg
            let dt = Double(b.tMs - a.tMs) / 1000.0
            if dt > 0, dt <= maxLegGapS {
                movingM += leg
                movingS += dt
            }
        }
        return Stats(distanceM: total, movingSeconds: movingS,
                     paceSecPerKm: RouteMath.paceSecPerKm(meters: movingM, seconds: movingS))
    }

    // MARK: Elevation

    /// Minimum climb, in metres, before the running anchor moves. Consumer GPS altitude wanders by 5-10 m and a
    /// barometer by a few metres, so counting every rise would add the noise to the climb.
    static let elevationThresholdM = 5.0

    /// Worst vertical accuracy, in metres, at which a reported altitude is kept.
    static let maxVerticalAccuracyM = 15.0

    /// The altitude to store for one CoreLocation fix: nil when the vertical accuracy is invalid (negative), worse
    /// than `maxVerticalAccuracyM`, or the value is not finite. The one rule for the recorder and the Health import.
    static func usableAltitude(_ altitude: Double, verticalAccuracy: Double) -> Double? {
        guard altitude.isFinite, verticalAccuracy >= 0, verticalAccuracy <= maxVerticalAccuracyM else { return nil }
        return altitude
    }

    /// Median window, in points. 5 left up to 60 m of false climb on 400 flat points of +-5 m noise; 9 with the 5 m
    /// threshold leaves 0 to 21 m there and counts a real 50 m ramp as 45 to 55 m (seeded runs, scratch program).
    static let elevationWindow = 9

    /// Positive elevation gain: a 9-point median filter takes out spikes, then a 5 m hysteresis counts a rise only
    /// once the height clears the last anchor by that much. A fall of the same size moves the anchor down without
    /// counting. nil with fewer than two altitudes: that is "unknown", not zero.
    static func elevationGain(_ altitudes: [Double]) -> Double? {
        let valid = altitudes.filter { $0.isFinite }
        guard valid.count >= 2 else { return nil }
        let smooth = medianSmooth(valid, window: elevationWindow)
        var anchor = smooth[0]
        var gain = 0.0
        for a in smooth.dropFirst() {
            if a - anchor >= elevationThresholdM {
                gain += a - anchor
                anchor = a
            } else if anchor - a >= elevationThresholdM {
                anchor = a
            }
        }
        return gain
    }

    /// Elevation gain of a track, only when at least half of its points carry a trusted altitude; with less, a few
    /// stray fixes would pass for the whole climb, so it is unknown (nil).
    static func elevationGain(of points: [WorkoutRoutePoint]) -> Double? {
        let alts = points.compactMap(\.altitudeM)
        guard alts.count * 2 >= points.count else { return nil }
        return elevationGain(alts)
    }

    /// Centred running median; the window shrinks at both ends.
    static func medianSmooth(_ values: [Double], window: Int) -> [Double] {
        guard window > 1, values.count > 1 else { return values }
        let half = window / 2
        return values.indices.map { i in
            let slice = values[max(0, i - half)...min(values.count - 1, i + half)].sorted()
            return slice[slice.count / 2]
        }
    }

    // MARK: Heart-rate zones

    /// How far a fix may be from the nearest HR sample and still take its zone.
    static let hrToleranceS = 10

    /// The HR zone (0...5, 0 = below zone 1) of each point, from the nearest HR sample within `hrToleranceS`;
    /// nil where no sample is that close. `hr` must be sorted by `ts`. The same `HRZoneSet` the zone bars use.
    static func zones(for points: [WorkoutRoutePoint], hr: [HRSample], zoneSet: HRZoneSet) -> [Int?] {
        guard !hr.isEmpty else { return points.map { _ in nil } }
        return points.map { p in
            let t = Int((Double(p.tMs) / 1000.0).rounded())
            // First sample at or after t.
            var lo = 0, hi = hr.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if hr[mid].ts < t { lo = mid + 1 } else { hi = mid }
            }
            var best: HRSample?
            for idx in [lo - 1, lo] where hr.indices.contains(idx) {
                if best == nil || abs(hr[idx].ts - t) < abs(best!.ts - t) { best = hr[idx] }
            }
            guard let s = best, abs(s.ts - t) <= hrToleranceS else { return nil }
            return zoneSet.zoneNumber(forBPM: Double(s.bpm))
        }
    }

    // MARK: Segments

    /// A run of consecutive legs in one zone (nil = no HR). Adjacent segments share their boundary point so the
    /// drawn line stays continuous.
    struct Segment: Equatable {
        var zone: Int?
        var points: [RouteMath.LatLng]
    }

    /// Group the legs by the zone of the point each leg ends on. `zones` is parallel to `points`.
    static func segments(points: [RouteMath.LatLng], zones: [Int?]) -> [Segment] {
        guard points.count >= 2, zones.count == points.count else { return [] }
        var out: [Segment] = []
        for i in 1..<points.count {
            let z = zones[i]
            if let last = out.last, last.zone == z {
                out[out.count - 1].points.append(points[i])
            } else {
                out.append(Segment(zone: z, points: [points[i - 1], points[i]]))
            }
        }
        return out
    }

    // MARK: Simplification (rendering only)

    /// Ramer-Douglas-Peucker on a local equirectangular projection. Endpoints are always kept. For drawing only:
    /// distance, pace and elevation are computed on the unsimplified points.
    static func simplify(_ points: [RouteMath.LatLng], toleranceM: Double = 3) -> [RouteMath.LatLng] {
        guard points.count > 2 else { return points }
        let lat0 = points[0].lat * .pi / 180
        let mPerDeg = 111_320.0
        let xy = points.map { (x: $0.lon * mPerDeg * cos(lat0), y: $0.lat * mPerDeg) }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack = [(0, points.count - 1)]
        while let (first, last) = stack.popLast() {
            guard last - first > 1 else { continue }
            let a = xy[first], b = xy[last]
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            var worst = 0.0, worstIdx = -1
            for i in (first + 1)..<last {
                let p = xy[i]
                let d: Double
                if len2 == 0 {
                    d = hypot(p.x - a.x, p.y - a.y)
                } else {
                    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
                    d = hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
                }
                if d > worst { worst = d; worstIdx = i }
            }
            if worst > toleranceM, worstIdx >= 0 {
                keep[worstIdx] = true
                stack.append((first, worstIdx))
                stack.append((worstIdx, last))
            }
        }
        return points.indices.filter { keep[$0] }.map { points[$0] }
    }

    // MARK: Watch / NOOP matching

    /// The outdoor sports a route is looked up for (`WorkoutSource.sportKey` values).
    static let outdoorKeys: Set<String> = ["running", "walking", "hiking", "cycling"]

    /// A detected bout carries a generic sport, so it may take any outdoor Watch route.
    private static let genericKeys: Set<String> = ["activity", "workout", "detected"]

    /// Whether a NOOP row and a Watch row can be the same activity. Equal sport, or walking/hiking (the Watch and
    /// the user pick between them freely), or a generic detected row against an outdoor Watch sport. The gate on
    /// "outdoor" looks at the Watch row's sport, never at the generic row's.
    static func compatible(noopSport: String, watchSport: String) -> Bool {
        let n = WorkoutSource.sportKey(noopSport), w = WorkoutSource.sportKey(watchSport)
        guard outdoorKeys.contains(w) else { return false }
        if n == w { return true }
        if Set([n, w]) == ["walking", "hiking"] { return true }
        return genericKeys.contains(n)
    }

    /// Seconds the two rows overlap, 0 when disjoint.
    static func overlapSeconds(_ a: WorkoutRow, _ b: WorkoutRow) -> Int {
        max(0, min(a.endTs, b.endTs) - max(a.startTs, b.startTs))
    }

    /// The Apple Watch workout whose route belongs to `row`: same activity by the rule the dedup uses
    /// (`WorkoutSource.overlapsInTime`, more than half of the shorter), sport-compatible, the longest overlap
    /// winning and the earlier start breaking a tie. nil when none qualifies.
    static func bestWatchRow(for row: WorkoutRow, among candidates: [WorkoutRow]) -> WorkoutRow? {
        candidates
            .filter { compatible(noopSport: row.sport, watchSport: $0.sport) && WorkoutSource.overlapsInTime(row, $0) }
            .min { l, r in
                let lo = overlapSeconds(row, l), ro = overlapSeconds(row, r)
                return lo != ro ? lo > ro : l.startTs < r.startTs
            }
    }

    /// The points inside `[startTs, endTs]` (unix seconds, inclusive), so one long Watch workout feeds each NOOP
    /// session inside it only its own part.
    static func clip(_ points: [WorkoutRoutePoint], startTs: Int, endTs: Int) -> [WorkoutRoutePoint] {
        let lo = Int64(startTs) * 1000, hi = Int64(endTs) * 1000
        return points.filter { $0.tMs >= lo && $0.tMs <= hi }
    }

    // MARK: Source choice and rendering

    /// Where the drawn route came from.
    enum Origin: Equatable { case watch, phone, imported }

    /// The Watch route when it has at least two points, otherwise the phone's own, otherwise nil. A Watch row whose
    /// points are missing or clipped away falls to the phone track; it is never drawn unclipped.
    static func pickSource(watch: [WorkoutRoutePoint], phone: [WorkoutRoutePoint])
        -> (points: [WorkoutRoutePoint], origin: Origin)? {
        if watch.count >= 2 { return (watch, .watch) }
        if phone.count >= 2 { return (phone, .phone) }
        return nil
    }

    /// The coloured pieces to draw: zone 0 folds into zone 1 (same colour), then each piece is simplified. Without
    /// any HR the whole route is one piece with a nil zone.
    static func renderSegments(points: [RouteMath.LatLng], zones: [Int?]) -> [Segment] {
        segments(points: points, zones: zones.map { $0.map { max(1, $0) } })
            .map { Segment(zone: $0.zone, points: simplify($0.points)) }
    }
}
