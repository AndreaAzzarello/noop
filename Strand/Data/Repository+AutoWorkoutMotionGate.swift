import Foundation
import WhoopProtocol
import StrandAnalytics

// Repository side of `AutoWorkoutMotionGate`: one motion read over the candidates' span, then the pure verdict
// per candidate. Kept out of Repository.swift so the upstream file only carries the one-line hook. Pure read:
// nothing is written. The detector's output is filtered by the gate, then each survivor's edges are trimmed
// by `AutoWorkoutEdgeTrim`; the detector itself is never changed.

extension Repository {

    /// Keeps the detector candidates that pass the intensity / movement / duration gate, with their edges trimmed
    /// to the stable effort. Returns `candidates` unchanged when there are none. One `autoDetect gate ...` and
    /// one `autoDetect trim ...` trace line per candidate (Test Centre, workouts).
    ///
    /// `derivedStarts` holds the start of every candidate that is a block cut out of a longer span by
    /// `AutoWorkoutBlockSplitter`. Those ask `derivedMinMinutes` of duration instead of the user's setting (the
    /// parent span already cleared it, and a block may legitimately be a four-minute bout); the movement and
    /// intensity checks apply to them unchanged. Empty (the default) leaves every candidate on the user's setting.
    func gateAutoDetectCandidates(_ candidates: [DetectedWorkout], restingBpm: Int?,
                                  derivedStarts: Set<Int> = [],
                                  settings: AutoWorkoutMotionGate.Settings) async -> [DetectedWorkout] {
        guard let first = candidates.first else { return candidates }
        let minMinutesFor: (DetectedWorkout) -> Int = {
            derivedStarts.contains($0.startSec) ? AutoWorkoutBlockSplitter.derivedMinMinutes : settings.minMinutes
        }

        let start = candidates.map(\.startSec).min() ?? first.startSec
        let end = candidates.map(\.endSec).max() ?? first.endSec
        var steps: [StepSample] = []
        var gravity: [GravitySample] = []
        if settings.requireMotion {
            if let store = await storeHandle() {
                for id in importedReadIds {   // active strap FIRST: it wins a shared timestamp in `tally`
                    steps += (try? await store.stepSamples(deviceId: id, from: start, to: end, limit: 200_000)) ?? []
                }
            }
            // A little before the span so the first second's gravity delta and smoothing have a predecessor.
            gravity = await gravitySamplesUnion(from: start - AutoWorkoutMotionGate.gravitySmoothS - 1, to: end)
        }

        // The per-candidate tally walks up to 200k step / gravity samples: keep it off the main actor.
        let spans = candidates.map { (start: $0.startSec, end: $0.endSec) }
        let requireMotion = settings.requireMotion
        let tallies: [AutoWorkoutMotionGate.Tally] = await Task.detached(priority: .utility) {
            spans.map { span in
                requireMotion
                    ? AutoWorkoutMotionGate.tally(steps: steps, gravity: gravity, start: span.start, end: span.end)
                    : AutoWorkoutMotionGate.Tally(seconds: span.end - span.start + 1, covered: 0, moving: 0)
            }
        }.value

        var kept: [DetectedWorkout] = []
        for (candidate, tally) in zip(candidates, tallies) {
            var candidateSettings = settings
            candidateSettings.minMinutes = minMinutesFor(candidate)
            let evaluation = AutoWorkoutMotionGate.evaluate(candidate, restingBpm: restingBpm,
                                                            tally: tally, settings: candidateSettings)
            if TestCentre.active(.workouts), let workoutsLog {
                workoutsLog(AutoWorkoutMotionGate.traceLine(evaluation))
            }
            if evaluation.verdict == .confirmed { kept.append(candidate) }
        }
        return await trimAutoDetectEdges(kept, restingBpm: restingBpm, minMinutesFor: minMinutesFor)
    }

    /// Moves each candidate's start and end in to the first and last stable stretch at or above the start of
    /// Zone 1 (never below the detector's elevated floor). One HR read over the candidates' span; if it comes
    /// back empty the candidates are returned as detected. Average, peak and duration are recomputed over the
    /// trimmed window with the review sheet's own rules.
    func trimAutoDetectEdges(_ candidates: [DetectedWorkout], restingBpm: Int?,
                             minMinutesFor: (DetectedWorkout) -> Int) async -> [DetectedWorkout] {
        guard let first = candidates.first else { return candidates }
        let start = candidates.map(\.startSec).min() ?? first.startSec
        let end = candidates.map(\.endSec).max() ?? first.endSec
        let samples = await hrSamples(from: start, to: end, limit: 200_000)
        guard !samples.isEmpty else { return candidates }

        let zone1 = AutoWorkoutEdgeTrim.zone1Lower(hrMax: strainProfile?.hrMax,
                                                   customLowerBounds: AutoWorkoutEdgeTrim.storedCustomLowerBounds())
        let threshold = AutoWorkoutEdgeTrim.threshold(restingBpm: restingBpm, zone1Lower: zone1)
        // Trim + stats scan the whole span per candidate: compute off the main actor, then log and map here.
        let minMins = candidates.map(minMinutesFor)
        let computed: [(result: AutoWorkoutEdgeTrim.Result, stats: DetectedWorkoutReview.Stats?)] =
            await Task.detached(priority: .utility) {
                zip(candidates, minMins).map { candidate, minMin in
                    let result = AutoWorkoutEdgeTrim.trim(samples: samples, start: candidate.startSec, end: candidate.endSec,
                                                          threshold: threshold.bpm, basis: threshold.basis,
                                                          minMinutes: minMin)
                    let stats = (result.outcome == .trimmed || result.outcome == .capped)
                        ? DetectedWorkoutReview.stats(samples: samples, start: result.startSec, end: result.endSec)
                        : nil
                    return (result, stats)
                }
            }.value
        return zip(candidates, computed).map { candidate, item in
            if TestCentre.active(.workouts), let workoutsLog {
                workoutsLog(AutoWorkoutEdgeTrim.traceLine(item.result))
            }
            guard let stats = item.stats else { return candidate }
            return DetectedWorkout(startSec: item.result.startSec, endSec: item.result.endSec, avgBpm: stats.avgBpm,
                                   peakBpm: stats.maxBpm, durationMin: stats.durationMin)
        }
    }
}
