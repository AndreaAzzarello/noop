import XCTest
import CoreLocation
import StrandAnalytics
import WhoopStore
@testable import Strand

@MainActor
final class ForkGhostReferenceTests: XCTestCase {

    private let t0: Int64 = 1_700_000_000_000

    /// A straight run north: about 11 m every 4 s, with a little sideways scatter.
    private func track(_ n: Int, stepDegrees: Double = 0.0001, stepMs: Int64 = 4000) -> [WorkoutRoutePoint] {
        (0..<n).map { i in
            WorkoutRoutePoint(lat: 45 + Double(i) * stepDegrees, lon: 9 + Double(i % 3) * 0.00001,
                              accuracyM: 8, tMs: t0 + Int64(i) * stepMs)
        }
    }

    private func location(_ p: WorkoutRoutePoint) -> CLLocation {
        CLLocation(coordinate: .init(latitude: p.lat, longitude: p.lon), altitude: 0,
                   horizontalAccuracy: p.accuracyM, verticalAccuracy: -1,
                   timestamp: Date(timeIntervalSince1970: Double(p.tMs) / 1000))
    }

    /// The reference and the live run are one track, so the gap must stay zero all the way.
    func testReplayingTheReferenceThroughTheRecorderGivesNoGap() throws {
        let points = track(120)
        let reference = try XCTUnwrap(ForkGhost.profile(points, thin: false, pauseSeconds: 0))
        let recorder = GpsWorkoutRecorder()
        recorder.start(startMs: t0 - 30_000)   // GPS takes 30 s to lock: not part of the comparison
        defer { recorder.stop() }
        for (i, point) in points.enumerated() {
            recorder.locationManager(CLLocationManager(), didUpdateLocations: [location(point)])
            guard i > 0 else { continue }
            let clock = try XCTUnwrap(recorder.ghostClock)
            XCTAssertEqual(recorder.distanceM, reference.meters[i], accuracy: 1e-6)
            XCTAssertEqual(try XCTUnwrap(reference.delta(liveSeconds: clock.seconds, atMeters: recorder.distanceM)),
                           0, accuracy: 1e-6)
        }
    }

    func testACachedFixFromBeforeTheStartCountsFromTheStartOnBothSides() throws {
        var points = track(30)
        points[0].tMs = t0 - 60_000
        let reference = try XCTUnwrap(ForkGhost.profile(points, thin: false, pauseSeconds: 0, startMs: t0))
        let recorder = GpsWorkoutRecorder()
        recorder.start(startMs: t0)
        defer { recorder.stop() }
        recorder.locationManager(CLLocationManager(), didUpdateLocations: points.map(location))
        let clock = try XCTUnwrap(recorder.ghostClock)
        XCTAssertEqual(clock.seconds, 29 * 4, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(reference.delta(liveSeconds: clock.seconds, atMeters: recorder.distanceM)),
                       0, accuracy: 1e-6)
    }

    /// Pause and Resume read the wall clock, so the fixes are built around now.
    func testAPauseShowsNoFigureUntilTheNextFixAndIsNotRunningTime() throws {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        func fix(_ i: Int, _ tMs: Int64) -> CLLocation {
            location(WorkoutRoutePoint(lat: 45 + Double(i) * 0.0001, lon: 9, accuracyM: 8, tMs: tMs))
        }
        let recorder = GpsWorkoutRecorder()
        recorder.start(startMs: now - 100_000)
        defer { recorder.stop() }
        recorder.locationManager(CLLocationManager(), didUpdateLocations: [fix(0, now - 90_000), fix(1, now - 60_000)])
        XCTAssertEqual(try XCTUnwrap(recorder.ghostClock).seconds, 30, accuracy: 1e-6)

        recorder.pause()
        Thread.sleep(forTimeInterval: 1.5)
        recorder.resume()
        XCTAssertNil(recorder.ghostClock)

        recorder.locationManager(CLLocationManager(), didUpdateLocations: [fix(2, now + 10_000)])
        XCTAssertEqual(try XCTUnwrap(recorder.ghostClock).seconds, 100 - 1.5, accuracy: 0.4)
    }

    func testDenseWatchPointsAreSpacedLikeThePhoneTrack() throws {
        // About 1.1 m between points: the Watch logs one a second.
        let dense = track(400, stepDegrees: 0.00001, stepMs: 400)
        let thinned = try XCTUnwrap(ForkGhost.profile(dense, thin: true, pauseSeconds: 0))
        XCTAssertTrue(zip(thinned.meters.dropFirst(), thinned.meters).allSatisfy { $0 - $1 >= 5 })
        let raw = try XCTUnwrap(ForkGhost.profile(dense, thin: false, pauseSeconds: 0))
        XCTAssertLessThan(thinned.totalMeters, raw.totalMeters)
        XCTAssertNil(ForkGhost.profile([], thin: true, pauseSeconds: 0))
    }

    private func row(_ start: Int, sport: String = "Running", source: String = "manual") -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: start + 600, sport: sport, source: source, durationS: 600,
                   energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil,
                   zonesJSON: nil, notes: nil, steps: nil)
    }

    func testOnlyRunsWithTimedPointsAreOffered() {
        let rows = [row(1000), row(2000, sport: "Cycling"), row(3000), row(5000)]
        let watch = row(5000, source: "apple-health")
        let withPoints: Set<String> = ["1000|Running", "2000|Cycling", "5000|Running"]
        let found = ForkGhost.candidates(rows: rows, healthRows: [watch]) { withPoints.contains($0) }
        XCTAssertEqual(found.map(\.row.startTs), [1000, 5000])
        XCTAssertEqual(found.map(\.clip), [false, false])
    }

    func testTheReferenceBelongsToOneWorkout() throws {
        let suite = "ForkGhost.\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        let reference = ForkGhost.Reference(
            refStartTs: 1, run: try XCTUnwrap(ForkGhost.profile(track(10), thin: false, pauseSeconds: 0)))

        // Off by default: nothing is stored.
        ForkGhost.pending = reference
        ForkGhost.bind(workoutStartSec: 100, sport: "Running", defaults: d)
        XCTAssertNil(d.data(forKey: ForkGhost.referenceKey))

        d.set(true, forKey: ForkGhost.enabledKey)
        ForkGhost.pending = reference
        ForkGhost.bind(workoutStartSec: 100, sport: "Running", defaults: d)
        XCTAssertEqual(ForkGhost.reference(workoutStartSec: 100, defaults: d), reference)
        XCTAssertNil(ForkGhost.reference(workoutStartSec: 200, defaults: d))

        // Ended or discarded.
        ForkGhost.clear(d)
        XCTAssertNil(ForkGhost.reference(workoutStartSec: 100, defaults: d))

        // The choice was used up: the next workout gets none, and neither does another sport.
        ForkGhost.bind(workoutStartSec: 300, sport: "Running", defaults: d)
        XCTAssertNil(ForkGhost.reference(workoutStartSec: 300, defaults: d))
        ForkGhost.pending = reference
        ForkGhost.bind(workoutStartSec: 400, sport: "Cycling", defaults: d)
        XCTAssertNil(ForkGhost.reference(workoutStartSec: 400, defaults: d))
        XCTAssertNil(ForkGhost.pending)
    }
}
