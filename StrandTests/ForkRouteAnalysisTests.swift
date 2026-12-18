import XCTest
import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics
@testable import Strand

/// Pins the fork's pure route analysis: cleaning, pace, elevation, zone segmentation, simplification and the
/// Watch/NOOP overlap rules. `TrackFilter` and `RouteMath` have their own tests in `GpsRouteMathTests`.
final class ForkRouteAnalysisTests: XCTestCase {

    // ~1.11 m per 1e-5 degree of latitude.
    private func pt(_ i: Int, lat: Double? = nil, lon: Double = 9.0, acc: Double = 5, tS: Int? = nil) -> WorkoutRoutePoint {
        WorkoutRoutePoint(lat: lat ?? 45.0 + Double(i) * 0.00005, lon: lon, accuracyM: acc,
                          tMs: Int64((tS ?? 1_000_000 + i * 5) * 1000))
    }

    private func row(_ start: Int, _ end: Int, sport: String = "Running", source: String = "manual") -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: sport, source: source, durationS: Double(end - start),
                   energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil,
                   zonesJSON: nil, notes: nil, steps: nil)
    }

    private func epoch(_ iso: String) -> Int {
        Int(ISO8601DateFormatter().date(from: iso)!.timeIntervalSince1970)
    }

    // MARK: Empty and tiny routes

    func testEmptyAndSinglePoint() {
        XCTAssertEqual(ForkRouteAnalysis.stats([]).distanceM, 0)
        XCTAssertNil(ForkRouteAnalysis.stats([]).paceSecPerKm)
        XCTAssertEqual(ForkRouteAnalysis.stats([pt(0)]).distanceM, 0)
        XCTAssertNil(ForkRouteAnalysis.stats([pt(0)]).paceSecPerKm)
        XCTAssertNil(ForkRouteAnalysis.elevationGain([]))
        XCTAssertNil(ForkRouteAnalysis.elevationGain([10]))
        XCTAssertTrue(ForkRouteAnalysis.segments(points: [], zones: []).isEmpty)
        XCTAssertTrue(ForkRouteAnalysis.segments(points: [.init(45, 9)], zones: [1]).isEmpty)
        XCTAssertEqual(ForkRouteAnalysis.simplify([]).count, 0)
        XCTAssertEqual(ForkRouteAnalysis.simplify([.init(45, 9)]).count, 1)
        XCTAssertTrue(ForkRouteAnalysis.clean([]).isEmpty)
    }

    // MARK: Cleaning

    func testCleanDropsPoorAccuracyAndNegativeAccuracy() {
        let pts = [pt(0), pt(1, acc: 80), pt(2, acc: -1), pt(3)]
        XCTAssertEqual(ForkRouteAnalysis.clean(pts).count, 2)
    }

    // MARK: Pace

    func testPaceOverSmoothedDistanceNotPointByPoint() {
        // 100 legs of ~5.56 m every 5 s = 1.11 m/s: 900 s/km whatever one leg looks like.
        let pts = (0...100).map { pt($0) }
        let s = ForkRouteAnalysis.stats(pts)
        XCTAssertEqual(s.distanceM, 556, accuracy: 5)
        XCTAssertEqual(s.paceSecPerKm!, 900, accuracy: 10)
    }

    func testPaceExcludesAFiveMinutePause() {
        var pts = (0...50).map { pt($0) }
        // A 5-minute stop with no fixes, then the same pace again, one leg apart.
        pts += (51...100).map { pt($0, tS: 1_000_000 + $0 * 5 + 300) }
        let s = ForkRouteAnalysis.stats(pts)
        XCTAssertEqual(s.paceSecPerKm!, 900, accuracy: 15)
        XCTAssertEqual(s.movingSeconds, 99 * 5, accuracy: 0.5)   // 100 legs, the one across the stop excluded
    }

    // MARK: Elevation

    func testElevationRampWithNoiseCountsTheRampNotTheNoise() {
        // +50 m over 200 points with seeded +-5 m noise (a fixed LCG, so the run is repeatable).
        var noise = SeededNoise(seed: 42)
        let alts = (0..<200).map { 50.0 * Double($0) / 199.0 + noise.next(amplitude: 5) }
        let rawRises = zip(alts, alts.dropFirst()).reduce(0.0) { $0 + max(0, $1.1 - $1.0) }
        XCTAssertGreaterThan(rawRises, 300)
        let gain = ForkRouteAnalysis.elevationGain(alts)!
        XCTAssertEqual(gain, 50, accuracy: 15)
    }

    func testElevationFlatNoisyGroundIsAboutZero() {
        var noise = SeededNoise(seed: 7)
        let small = (0..<400).map { _ in 100.0 + noise.next(amplitude: 2) }
        XCTAssertEqual(ForkRouteAnalysis.elevationGain(small)!, 0, accuracy: 0.5)
        // +-5 m is the worst consumer GPS case: a little residual climb, nowhere near the raw sum of rises.
        let big = (0..<400).map { _ in 100.0 + noise.next(amplitude: 5) }
        let rawRises = zip(big, big.dropFirst()).reduce(0.0) { $0 + max(0, $1.1 - $1.0) }
        XCTAssertGreaterThan(rawRises, 500)
        XCTAssertLessThan(ForkRouteAnalysis.elevationGain(big)!, 25)
    }

    /// A fixed LCG so the noisy cases repeat run to run.
    private struct SeededNoise {
        var seed: UInt64
        mutating func next(amplitude: Double) -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 33) / Double(1 << 31) * 2 * amplitude - amplitude
        }
    }

    func testElevationSingleSpikeIsMedianedOut() {
        var alts = [Double](repeating: 100, count: 40)
        alts[20] = 160
        XCTAssertEqual(ForkRouteAnalysis.elevationGain(alts)!, 0, accuracy: 0.5)
    }

    // MARK: Altitude on stored points

    func testUsableAltitudeNeedsValidAndTightVerticalAccuracy() {
        XCTAssertEqual(ForkRouteAnalysis.usableAltitude(120, verticalAccuracy: 4), 120)
        XCTAssertEqual(ForkRouteAnalysis.usableAltitude(120, verticalAccuracy: 15), 120)
        XCTAssertNil(ForkRouteAnalysis.usableAltitude(120, verticalAccuracy: 15.1))
        XCTAssertNil(ForkRouteAnalysis.usableAltitude(120, verticalAccuracy: -1))
        XCTAssertNil(ForkRouteAnalysis.usableAltitude(.nan, verticalAccuracy: 3))
        XCTAssertNil(ForkRouteAnalysis.usableAltitude(.infinity, verticalAccuracy: 3))
    }

    func testPointSavedBeforeAltitudeExistedDecodesAsNil() throws {
        let old = #"{"lat":45.0,"lon":9.0,"accuracyM":5.0,"tMs":1000}"#.data(using: .utf8)!
        let p = try JSONDecoder().decode(WorkoutRoutePoint.self, from: old)
        XCTAssertNil(p.altitudeM)
        XCTAssertEqual(p.tMs, 1000)
    }

    func testAltitudeSurvivesTheRoutePointStoreRoundTrip() throws {
        let suite = "ForkRouteAnalysisTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let pts = [pt(0), pt(1)].enumerated().map { i, p -> WorkoutRoutePoint in
            var q = p
            q.altitudeM = i == 0 ? 231.5 : nil
            return q
        }
        let route = WorkoutRoute(polyline: RouteMath.encode(pts.map { .init($0.lat, $0.lon) }), distanceM: 5, points: pts)
        RouteStore.store(route, startTs: 1_000_000, sport: "Running", into: defaults)
        let loaded = RouteStore.loadWithPoints(startTs: 1_000_000, sport: "Running", from: defaults)
        XCTAssertEqual(loaded?.points?.map(\.altitudeM), [231.5, nil])
    }

    // MARK: Zones

    private let zoneSet = HRZones.zones(maxHR: 200, customLowerBounds: [100, 120, 140, 160, 180])

    func testZonesPickTheNearestSampleWithinTolerance() {
        let pts = (0..<5).map { pt($0, tS: 1_000_000 + $0 * 60) }
        let hr = [110, 130, 150, 170, 190].enumerated().map { HRSample(ts: 1_000_000 + $0.offset * 60 + 2, bpm: $0.element) }
        let z = ForkRouteAnalysis.zones(for: pts, hr: hr, zoneSet: zoneSet)
        XCTAssertEqual(z, [1, 2, 3, 4, 5])
    }

    func testZonesNilWhenNoHrWithinTolerance() {
        let pts = [pt(0, tS: 1_000_000)]
        let far = [HRSample(ts: 1_000_000 + 11, bpm: 150)]
        XCTAssertEqual(ForkRouteAnalysis.zones(for: pts, hr: far, zoneSet: zoneSet), [nil])
        XCTAssertEqual(ForkRouteAnalysis.zones(for: pts, hr: [], zoneSet: zoneSet), [nil])
    }

    func testSegmentsShareTheirBoundaryPoint() {
        let p = (0..<5).map { RouteMath.LatLng(45 + Double($0) * 0.001, 9) }
        let segs = ForkRouteAnalysis.segments(points: p, zones: [1, 1, 3, 3, nil])
        XCTAssertEqual(segs.map(\.zone), [1, 3, nil])
        XCTAssertEqual(segs[0].points, [p[0], p[1]])
        XCTAssertEqual(segs[1].points, [p[1], p[2], p[3]])
        XCTAssertEqual(segs[2].points, [p[3], p[4]])
        // Every leg is in exactly one segment: nothing dropped, nothing doubled.
        XCTAssertEqual(segs.reduce(0) { $0 + $1.points.count - 1 }, p.count - 1)
    }

    func testElevationNeedsAltitudeOnHalfOfThePoints() {
        func track(withAltitude count: Int) -> [WorkoutRoutePoint] {
            (0..<100).map { i in
                var p = pt(i)
                if i < count { p.altitudeM = Double(i) } // a steady 1 m per point climb
                return p
            }
        }
        XCTAssertNil(ForkRouteAnalysis.elevationGain(of: track(withAltitude: 2)))
        XCTAssertNil(ForkRouteAnalysis.elevationGain(of: track(withAltitude: 49)))
        XCTAssertNotNil(ForkRouteAnalysis.elevationGain(of: track(withAltitude: 50)))
        XCTAssertNil(ForkRouteAnalysis.elevationGain(of: track(withAltitude: 0)))
    }

    // MARK: Source choice and render segments

    func testPickSourceWatchWinsThenPhoneThenNil() {
        let two = [pt(0), pt(1)], one = [pt(0)]
        XCTAssertEqual(ForkRouteAnalysis.pickSource(watch: two, phone: two)?.origin, .watch)
        // A Watch route that clipped down to one point falls to the phone track, never drawn as is.
        XCTAssertEqual(ForkRouteAnalysis.pickSource(watch: one, phone: two)?.origin, .phone)
        XCTAssertEqual(ForkRouteAnalysis.pickSource(watch: [], phone: two)?.points, two)
        XCTAssertNil(ForkRouteAnalysis.pickSource(watch: one, phone: one))
        XCTAssertNil(ForkRouteAnalysis.pickSource(watch: [], phone: []))
    }

    func testRenderSegmentsWithoutHrIsOneUncolouredPiece() {
        let p = (0..<50).map { RouteMath.LatLng(45 + Double($0) * 0.0001, 9) }
        let segs = ForkRouteAnalysis.renderSegments(points: p, zones: p.map { _ in nil })
        XCTAssertEqual(segs.count, 1)
        XCTAssertNil(segs[0].zone)
        XCTAssertEqual(segs[0].points, [p.first!, p.last!])
    }

    func testRenderSegmentsKeepsZoneChangesAndSharedBoundary() {
        let p = (0..<10).map { RouteMath.LatLng(45 + Double($0) * 0.0001, 9) }
        let zones: [Int?] = [2, 2, 2, 2, 2, 4, 4, 4, 4, 4]
        let segs = ForkRouteAnalysis.renderSegments(points: p, zones: zones)
        XCTAssertEqual(segs.map(\.zone), [2, 4])
        XCTAssertEqual(segs[0].points.last, segs[1].points.first)
        XCTAssertEqual(segs[0].points.first, p.first)
        XCTAssertEqual(segs[1].points.last, p.last)
    }

    func testRenderSegmentsFoldsZoneZeroIntoZoneOne() {
        let p = (0..<4).map { RouteMath.LatLng(45 + Double($0) * 0.0001, 9) }
        XCTAssertEqual(ForkRouteAnalysis.renderSegments(points: p, zones: [0, 1, 0, 1]).map(\.zone), [1])
    }

    // MARK: Simplification

    func testSimplifyStraightLineKeepsTwoPoints() {
        let line = (0..<100).map { RouteMath.LatLng(45 + Double($0) * 0.0001, 9) }
        XCTAssertEqual(ForkRouteAnalysis.simplify(line), [line.first!, line.last!])
    }

    func testSimplifyKeepsACorner() {
        var path = (0..<20).map { RouteMath.LatLng(45 + Double($0) * 0.0001, 9) }
        path += (1..<20).map { RouteMath.LatLng(45.0019, 9 + Double($0) * 0.0001) }
        let out = ForkRouteAnalysis.simplify(path)
        XCTAssertEqual(out.count, 3)
        XCTAssertTrue(out.contains(RouteMath.LatLng(45.0019, 9)))
    }

    func testSimplifyDoesNotChangeTheDistanceTakenFromTheOriginals() {
        let pts = (0..<100).map { pt($0, lon: 9 + sin(Double($0) / 8) * 0.00005) }
        let before = ForkRouteAnalysis.stats(pts).distanceM
        _ = ForkRouteAnalysis.simplify(pts.map { RouteMath.LatLng($0.lat, $0.lon) })
        XCTAssertEqual(ForkRouteAnalysis.stats(pts).distanceM, before)
    }

    // MARK: Watch / NOOP matching

    func testSportCompatibility() {
        XCTAssertTrue(ForkRouteAnalysis.compatible(noopSport: "Running", watchSport: "Running"))
        XCTAssertTrue(ForkRouteAnalysis.compatible(noopSport: "Walking", watchSport: "Hiking"))
        XCTAssertTrue(ForkRouteAnalysis.compatible(noopSport: "Hiking", watchSport: "Walking"))
        XCTAssertFalse(ForkRouteAnalysis.compatible(noopSport: "Running", watchSport: "Cycling"))
        // A generic detected row takes an outdoor Watch sport, but never an indoor one.
        XCTAssertTrue(ForkRouteAnalysis.compatible(noopSport: "detected", watchSport: "Running"))
        XCTAssertFalse(ForkRouteAnalysis.compatible(noopSport: "detected", watchSport: "Yoga"))
        XCTAssertFalse(ForkRouteAnalysis.compatible(noopSport: "Yoga", watchSport: "Yoga"))
    }

    func testOverlapNeedsMoreThanHalfOfTheShorter() {
        let noop = row(1000, 2000)
        XCTAssertNotNil(ForkRouteAnalysis.bestWatchRow(for: noop, among: [row(1000, 3000, source: "apple-health")]))
        // Shorter row is 500 s; 260 s overlap is 52%, 240 s is 48%.
        let short = row(1000, 1500)
        XCTAssertNotNil(ForkRouteAnalysis.bestWatchRow(for: short, among: [row(1240, 4000, source: "apple-health")]))
        XCTAssertNil(ForkRouteAnalysis.bestWatchRow(for: short, among: [row(1260, 4000, source: "apple-health")]))
        XCTAssertNil(ForkRouteAnalysis.bestWatchRow(for: noop, among: []))
    }

    func testBestWatchRowPrefersTheLongestOverlap() {
        let noop = row(1000, 2000)
        let weak = row(1600, 3000, source: "apple-health")
        let strong = row(900, 2100, source: "apple-health")
        XCTAssertEqual(ForkRouteAnalysis.bestWatchRow(for: noop, among: [weak, strong]), strong)
    }

    func testClipKeepsOnlyThePointsInsideTheSession() {
        let pts = (0..<10).map { pt($0, tS: 1000 + $0 * 100) }
        let clipped = ForkRouteAnalysis.clip(pts, startTs: 1300, endTs: 1600)
        XCTAssertEqual(clipped.map { Int($0.tMs / 1000) }, [1300, 1400, 1500, 1600])
    }

    func testTwoNoopSessionsInsideOneWatchWorkoutGetDisjointPoints() {
        let pts = (0..<20).map { pt($0, tS: 1000 + $0 * 100) }
        let a = ForkRouteAnalysis.clip(pts, startTs: 1000, endTs: 1900)
        let b = ForkRouteAnalysis.clip(pts, startTs: 2000, endTs: 2900)
        XCTAssertEqual(a.count, 10)
        XCTAssertEqual(b.count, 10)
        XCTAssertTrue(Set(a.map(\.tMs)).isDisjoint(with: Set(b.map(\.tMs))))
    }

    // Europe/Rome: 2026-03-29 02:00 CET jumps to 03:00 CEST; 2026-10-25 03:00 CEST falls back to 02:00 CET.
    func testSpringForwardOverlapIsDecidedOnEpochNotWallClock() {
        let noop = row(epoch("2026-03-29T01:30:00+01:00"), epoch("2026-03-29T03:30:00+02:00"))   // 60 real minutes
        XCTAssertEqual(noop.endTs - noop.startTs, 3600)
        let inside = row(epoch("2026-03-29T01:45:00+01:00"), epoch("2026-03-29T03:15:00+02:00"), source: "apple-health")
        let after = row(epoch("2026-03-29T03:30:00+02:00"), epoch("2026-03-29T04:00:00+02:00"), source: "apple-health")
        XCTAssertEqual(ForkRouteAnalysis.bestWatchRow(for: noop, among: [after, inside]), inside)
        XCTAssertNil(ForkRouteAnalysis.bestWatchRow(for: noop, among: [after]))
    }

    func testFallBackRepeatedHourDoesNotFakeAnOverlap() {
        // 02:30 happens twice. The session runs from the first 02:30 CEST to the second 02:30 CET (60 min);
        // a Watch workout at the second 02:35 CET starts after it ends, though its wall clock reads "inside".
        let noop = row(epoch("2026-10-25T02:30:00+02:00"), epoch("2026-10-25T02:30:00+01:00"))
        XCTAssertEqual(noop.endTs - noop.startTs, 3600)
        let later = row(epoch("2026-10-25T02:35:00+01:00"), epoch("2026-10-25T03:05:00+01:00"), source: "apple-health")
        let during = row(epoch("2026-10-25T02:40:00+02:00"), epoch("2026-10-25T02:10:00+01:00"), source: "apple-health")
        XCTAssertNil(ForkRouteAnalysis.bestWatchRow(for: noop, among: [later]))
        XCTAssertEqual(ForkRouteAnalysis.bestWatchRow(for: noop, among: [later, during]), during)
    }
}
