import Foundation
import WhoopProtocol
import StrandAnalytics

// Block-aware selection for the "Looks like a workout" suggestion (fork-only).
//
// The upstream detector returns one window per elevated span and drops any window overlapping a saved workout.
// For a long day that hides every block after the first save. This file keeps the detector untouched and moves
// the saved / dismissed exclusions to the level of the block: the detector is asked with no saved spans,
// `AutoWorkoutBlockSplitter` divides each window, and only then is each block checked against saved workouts
// and dismissed spans.
//
// The pure part (`AutoWorkoutBlocks`) has no clock and no I/O so every rule is unit-tested without a strap.

/// One suggestion candidate. `isDerived` is true for a block cut out of a longer span, false for a window the
/// detector produced (and the splitter left alone) exactly as before.
struct AutoDetectBlock: Equatable {
    let workout: DetectedWorkout
    let isDerived: Bool
}

enum AutoWorkoutBlocks {

    /// Every candidate divided into blocks. A candidate the splitter leaves whole comes back as itself,
    /// not derived. Output is in chronological order.
    static func expand(_ candidates: [DetectedWorkout], hr: [(ts: Int, bpm: Int)], restingBpm: Int?,
                       params: AutoWorkoutBlockSplitter.Params = .standard) -> [AutoDetectBlock] {
        candidates
            .flatMap { candidate -> [AutoDetectBlock] in
                let parts = AutoWorkoutBlockSplitter.split(candidate, hr: hr, restingBpm: restingBpm, params: params)
                return parts.map { AutoDetectBlock(workout: $0, isDerived: parts.count > 1) }
            }
            .sorted { $0.workout.startSec < $1.workout.startSec }
    }

    /// Two closed intervals overlap (touching endpoints count). Same rule as the detector's own
    /// `AutoWorkoutDetector.overlaps`, which is internal to its package.
    static func overlaps(_ aStart: Int, _ aEnd: Int, _ bStart: Int, _ bEnd: Int) -> Bool {
        aStart <= bEnd && bStart <= aEnd
    }

    /// Drops every block that overlaps a saved workout. Per block, so saving one block leaves the others.
    static func excludingSaved(_ blocks: [AutoDetectBlock], saved: [SavedWorkoutSpan]) -> [AutoDetectBlock] {
        blocks.filter { block in
            !saved.contains { overlaps(block.workout.startSec, block.workout.endSec, $0.startSec, $0.endSec) }
        }
    }

    /// The exact-span token the dismissal store keeps for a window ("startSec:endSec").
    static func token(_ w: DetectedWorkout) -> String { "\(w.startSec):\(w.endSec)" }

    /// The blocks still worth suggesting, oldest first, after both durable dismissal stores.
    ///
    /// - A detector window keeps today's rule: dismissed only by its exact token.
    /// - A DERIVED block is dismissed when it overlaps a dismissed span by more than half of the shorter of the
    ///   two. Its edges come from thresholds relative to the span, so they can move by a minute or two as the
    ///   day's heart rate grows; an exact token would let a dismissed block come back.
    /// - The legacy `dismissedDetected` intervals apply to both with the half-open rule the original selector
    ///   uses.
    /// fork: G20. `matchWholeSpansByOverlap` (default false = the rule above) also hides a detector window that
    /// overlaps a dismissed span by more than half of the LONGER of the two, so a window dismissed at another
    /// level does not come back shifted, while a short dismissed window never hides a much longer session.
    /// Known limit: a window dismissed at Low or High can return with shifted edges once the level is Medium.
    static func remaining(_ blocks: [AutoDetectBlock],
                          autoDismissedTokens: [String],
                          detectedDismissedTokens: [String],
                          matchWholeSpansByOverlap: Bool = false) -> [DetectedWorkout] {
        let exact = Set(autoDismissedTokens)
        let exactSpans = WorkoutSource.parseDismissedSpans(autoDismissedTokens)
        let legacy = WorkoutSource.parseDismissedSpans(detectedDismissedTokens)
        return blocks
            .filter { block in
                let w = block.workout
                if legacy.contains(where: { w.startSec < $0.end && $0.start < w.endSec }) { return false }
                if block.isDerived {
                    return !exactSpans.contains { mostlyOverlaps(w, $0) }
                }
                if matchWholeSpansByOverlap {
                    return !exactSpans.contains { mostlyOverlaps(w, $0, ofLonger: true) }
                }
                return !exact.contains(token(w))
            }
            .map(\.workout)
            .sorted { $0.startSec < $1.startSec }
    }

    /// Overlap longer than half of the shorter window (or of the longer one with `ofLonger`).
    private static func mostlyOverlaps(_ w: DetectedWorkout, _ span: (start: Int, end: Int),
                                       ofLonger: Bool = false) -> Bool {
        let overlap = min(w.endSec, span.end) - max(w.startSec, span.start)
        guard overlap > 0 else { return false }
        let lengths = (w.endSec - w.startSec, span.end - span.start)
        let basis = max(1, ofLonger ? max(lengths.0, lengths.1) : min(lengths.0, lengths.1))
        return Double(overlap) > 0.5 * Double(basis)
    }
}

extension Repository {

    /// Every suggestion the opt-in detector currently offers, oldest first, each block checked on its own
    /// against saved and dismissed windows. Empty when the toggle is off or nothing qualifies. PURE READ.
    ///
    /// Order of work: detector (no saved spans, so a long span is not discarded as a whole) -> split into blocks ->
    /// drop blocks overlapping a saved workout -> motion / intensity gate and edge trim (blocks derived from a
    /// split ask `derivedMinMinutes`) -> dismissed filter.
    func autoDetectCandidates(daysBack: Int = 2) async -> [DetectedWorkout] {
        let enabled = PuffinExperiment.autoDetectWorkoutsEnabled
        emitWorkouts(AutoDetectRunTrace.entry(daysBack: daysBack, enabled: enabled))
        guard enabled else { emitWorkouts(AutoDetectRunTrace.skipToggleOff()); return [] }
        let gateSettings = AutoWorkoutMotionGate.Settings.load()   // fork: G20, read once per scan
        if let line = AutoDetectRunTrace.level(gateSettings) { emitWorkouts(line) }
        let now = Int(Date().timeIntervalSince1970)
        let from = now - daysBack * 86_400
        let samples = await hrSamples(from: from, to: now, limit: 200_000)
        guard samples.count >= AutoDetectRunTrace.minSamples else {
            emitWorkouts(AutoDetectRunTrace.skipTooFewSamples(count: samples.count))
            return []
        }
        let hr = samples.map { (ts: $0.ts, bpm: $0.bpm) }

        // Resting HR: most recent nightly RHR in range, else the detector's own default (60).
        let restingBpm = days.last(where: { $0.restingHr != nil })?.restingHr

        // Every already-saved workout window (any source: strap, manual, imported, detected).
        let saved = await workoutRows()
        let savedSpans = saved.map { SavedWorkoutSpan(startSec: $0.startTs, endSec: $0.endTs) }

        // Workouts & GPS test mode: the published 12-minute result stays byte-identical, with the 10- and
        // 15-minute shadow comparisons beside it (labelled spans only, never mutating anything).
        var detected: [DetectedWorkout]
        if TestCentre.active(.workouts), workoutsLog != nil {
            // fork-perf: the detector and the shadow comparisons scan up to ~48 h of 1 Hz samples, so they run
            // off the main actor; only the log lines are emitted here, in the same order as before.
            let labelledSpans = saved
                // `workoutRows()` returns long-lived history for the UI. Shadow candidates only cover this scan,
                // so count labels in the same [from, now] start-time window or old sessions become false misses.
                .filter {
                    $0.startTs >= from && $0.startTs <= now
                        && WorkoutSource.classify($0.source) != .detected
                }
                .map { SavedWorkoutSpan(startSec: $0.startTs, endSec: $0.endTs) }
            let (results, lines) = await Task.detached(priority: .utility) {
                let (results, trace) = AutoWorkoutDetector.detectTrace(
                    hr: hr, restingBpm: restingBpm, motion: nil, savedSpans: [],
                    minimumSustainedMinutes: gateSettings.detectorMinutes,
                    path: "autoDetect")
                let shadow = AutoWorkoutDetector.shadowComparisonLines(
                    hr: hr, restingBpm: restingBpm, motion: nil, savedSpans: labelledSpans)
                return (results, trace + Array(shadow))
            }.value
            for line in lines { emitWorkouts(line) }
            detected = results
        } else {
            // Off the main actor: scans up to ~48 h of 1 Hz samples.
            detected = await Task.detached(priority: .utility) {
                AutoWorkoutDetector.detect(hr: hr, restingBpm: restingBpm,
                                           motion: nil, savedSpans: [],
                                           minimumSustainedMinutes: gateSettings.detectorMinutes)
            }.value
        }

        let expanded = await Task.detached(priority: .utility) {
            AutoWorkoutBlocks.expand(detected, hr: hr, restingBpm: restingBpm)
        }.value
        for parent in detected {
            let parts = expanded.filter { $0.isDerived && $0.workout.startSec >= parent.startSec
                                          && $0.workout.endSec <= parent.endSec }.map(\.workout)
            if parts.count > 1 { emitWorkouts(AutoWorkoutBlockSplitter.traceLine(parent: parent, blocks: parts)) }
        }

        let unsaved = AutoWorkoutBlocks.excludingSaved(expanded, saved: savedSpans)
        let derivedStarts = Set(unsaved.filter(\.isDerived).map { $0.workout.startSec })
        let gated = await gateAutoDetectCandidates(unsaved.map(\.workout), restingBpm: restingBpm,
                                                   derivedStarts: derivedStarts, settings: gateSettings)
        // The gate and the trim only ever shrink or drop a candidate, so a survivor's derived flag follows its
        // original block: match on containment in the pre-gate block.
        let tagged: [AutoDetectBlock] = gated.map { g in
            let parent = unsaved.first { $0.workout.startSec <= g.startSec && g.endSec <= $0.workout.endSec }
            return AutoDetectBlock(workout: g, isDerived: parent?.isDerived ?? false)
        }
        let picked = AutoWorkoutBlocks.remaining(tagged,
                                                 autoDismissedTokens: autoDetectDismissedSpans,
                                                 detectedDismissedTokens: dismissedDetectedSpans,
                                                 matchWholeSpansByOverlap: gateSettings.sensitivity != .medium)
        emitWorkouts(AutoDetectRunTrace.selection(offered: gated.count, picked: !picked.isEmpty))
        return picked
    }
}
