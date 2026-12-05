import XCTest
import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics
@testable import Strand

/// The wiring of `Repository.autoDetectCandidates`: detector with no saved spans, split into blocks, per-block
/// exclusion of saved and dismissed windows, gate, oldest first. A synthetic day in an in-memory store; no
/// recorded data. Movement is switched off so the heart-rate shape alone decides.
@MainActor
final class AutoWorkoutBlocksRepositoryTests: XCTestCase {
    private let deviceId = "my-whoop"

    private func withPreferences(_ body: () async throws -> Void) async throws {
        let defaults = UserDefaults.standard
        let keys = [PuffinExperiment.autoDetectWorkoutsKey, AutoWorkoutMotionGate.requireMotionKey,
                    AutoWorkoutMotionGate.minMinutesKey, WorkoutSource.dismissedDefaultsKey,
                    "workouts.autoDetectDismissed"]
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in saved {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        for key in keys { defaults.removeObject(forKey: key) }
        defaults.set(true, forKey: PuffinExperiment.autoDetectWorkoutsKey)
        defaults.set(false, forKey: AutoWorkoutMotionGate.requireMotionKey)
        try await body()
    }

    /// The tournament shape from the splitter tests, lifted so every rest stays above the detector's default
    /// floor (resting 60 + 30 = 90): one all-day span for the upstream detector.
    private struct Plateau { let from: Int; let to: Int; let bpm: Int }
    private let plan = [Plateau(from: 20, to: 40, bpm: 145), Plateau(from: 90, to: 95, bpm: 155),
                        Plateau(from: 130, to: 150, bpm: 112), Plateau(from: 150, to: 156, bpm: 170),
                        Plateau(from: 200, to: 212, bpm: 170), Plateau(from: 212, to: 227, bpm: 140),
                        Plateau(from: 227, to: 235, bpm: 180), Plateau(from: 235, to: 270, bpm: 114),
                        Plateau(from: 275, to: 279, bpm: 165)]
    private let totalMin = 320
    private let base = 100

    private func makeRepo(start: Int) async throws -> (Repository, WhoopStore) {
        var state: UInt64 = 0x9E3779B97F4A7C15
        let hr: [HRSample] = (0..<(totalMin * 60)).map { sec in
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            let minute = sec / 60
            let level = plan.last { minute >= $0.from && minute < $0.to }?.bpm ?? base
            return HRSample(ts: start + sec, bpm: level + Int(state % 7) - 3)
        }
        let store = try await WhoopStore.inMemory()
        _ = try await store.insert(Streams(hr: hr), deviceId: deviceId)
        let repo = Repository(deviceId: deviceId)
        repo.setStoreForTesting(store)
        return (repo, store)
    }

    private func startOfDay() -> Int { Int(Date().timeIntervalSince1970) - (totalMin + 10) * 60 }

    func testAllDaySpanIsOfferedAsItsBlocksOldestFirst() async throws {
        try await withPreferences {
            let start = startOfDay()
            let (repo, _) = try await makeRepo(start: start)
            let offered = await repo.autoDetectCandidates(daysBack: 1)

            XCTAssertEqual(offered.count, 5)
            XCTAssertEqual(offered.map(\.startSec), offered.map(\.startSec).sorted())
            let expected = [(20, 40), (90, 95), (150, 156), (200, 235), (275, 279)]
            for (block, plan) in zip(offered, expected) {
                XCTAssertEqual(Double(block.startSec - start) / 60, Double(plan.0), accuracy: 6)
                XCTAssertEqual(Double(block.endSec - start) / 60, Double(plan.1), accuracy: 6)
            }
            let first = await repo.autoDetectCandidate(daysBack: 1)
            XCTAssertEqual(first, offered.first, "the card shows the oldest unsaved block")
        }
    }

    func testASavedWorkoutHidesOnlyTheBlocksItOverlaps() async throws {
        try await withPreferences {
            let start = startOfDay()
            let (repo, store) = try await makeRepo(start: start)
            // A row saved earlier from the all-day suggestion, covering the morning only.
            let row = WorkoutRow(startTs: start + 20 * 60, endTs: start + 160 * 60, sport: "Karate",
                                 source: "manual", durationS: 140 * 60, energyKcal: nil, avgHr: nil, maxHr: nil,
                                 strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
            _ = try await store.upsertWorkouts([row], deviceId: deviceId)

            let offered = await repo.autoDetectCandidates(daysBack: 1)
            XCTAssertEqual(offered.count, 2, "the afternoon blocks must still be offered")
            XCTAssertGreaterThan(offered[0].startSec, start + 190 * 60)
        }
    }

    func testIgnoringABlockKeepsTheRest() async throws {
        try await withPreferences {
            let start = startOfDay()
            let (repo, _) = try await makeRepo(start: start)
            let all = await repo.autoDetectCandidates(daysBack: 1)
            XCTAssertEqual(all.count, 5)

            repo.dismissDetectedSuggestion(all[1])
            let left = await repo.autoDetectCandidates(daysBack: 1)
            XCTAssertEqual(left, [all[0], all[2], all[3], all[4]])
        }
    }

    func testToggleOffOffersNothing() async throws {
        try await withPreferences {
            UserDefaults.standard.set(false, forKey: PuffinExperiment.autoDetectWorkoutsKey)
            let (repo, _) = try await makeRepo(start: startOfDay())
            let offered = await repo.autoDetectCandidates(daysBack: 1)
            XCTAssertTrue(offered.isEmpty)
        }
    }

    func testOrdinaryWorkoutIsOfferedExactlyAsBefore() async throws {
        try await withPreferences {
            let start = Int(Date().timeIntervalSince1970) - 3 * 3_600
            let hr = (0..<(40 * 60)).map { HRSample(ts: start + $0, bpm: 140) }
            let store = try await WhoopStore.inMemory()
            _ = try await store.insert(Streams(hr: hr), deviceId: deviceId)
            let repo = Repository(deviceId: deviceId)
            repo.setStoreForTesting(store)

            let offered = await repo.autoDetectCandidates(daysBack: 1)
            let upstream = AutoWorkoutDetector.detect(hr: hr.map { (ts: $0.ts, bpm: $0.bpm) }, restingBpm: nil)
            XCTAssertEqual(upstream.count, 1)
            XCTAssertEqual(offered.count, 1)
            // The gate may only trim the edges; a single window keeps the detector's start and stays one window.
            XCTAssertLessThanOrEqual(abs(offered[0].startSec - upstream[0].startSec), 5 * 60)
            XCTAssertLessThanOrEqual(abs(offered[0].endSec - upstream[0].endSec), 5 * 60)
        }
    }
}
