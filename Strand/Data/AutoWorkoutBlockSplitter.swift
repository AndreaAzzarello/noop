import Foundation
import StrandAnalytics

// MARK: - Splitting one long detected span into activity blocks
//
// `AutoWorkoutDetector` (upstream, untouched) tolerates dips of up to 90 s and merges windows less than five
// minutes apart. A long day with several efforts and rests that never drop to its own elevated floor (a
// tournament, a training camp, a day of matches with a low resting rate) therefore comes back as ONE span, and
// saving that span hides everything else the day held, because the detector drops any window overlapping a saved
// workout.
//
// This layer sits after the detector and divides a span into blocks separated by a real pause. Everything is
// relative to the span's own heart-rate distribution and to the resting rate: no clock times and no fixed
// per-case values. A span without at least two blocks separated by `minPauseS` comes back unchanged, so an
// ordinary single workout is byte-identical to what the detector produced.
//
// Pure and headless: unix SECONDS in, `DetectedWorkout` out. No clock, no I/O, no actor isolation.

enum AutoWorkoutBlockSplitter {

    struct Params: Equatable {
        /// Width of the centred moving average over the 1 Hz series. Absorbs 1-2 minute bursts without moving a
        /// block edge by more than about a minute.
        var smoothWindowS = 120
        /// Percentile of the smoothed series that stands for "this span's hard effort".
        var percentile = 95
        /// Where the block threshold sits between the detector's elevated floor and that percentile.
        var alpha = 0.5
        /// Time between two readings at or above the threshold that ends a block. Shorter lulls never split.
        var minPauseS = 20 * 60
        /// Shortest block kept. The parent span has already passed the detector's own minimum.
        var minBlockS = 3 * 60
        /// Blocks longer than this get a second, stricter pass.
        var longBlockS = 45 * 60
        /// Threshold fraction for the second pass; adopted only when it yields at least two blocks.
        var alpha2 = 0.6

        static let standard = Params()
    }

    /// Minimum length (whole minutes) the motion gate and the edge trim ask of a block derived from a split.
    /// The parent span has already cleared the detector's 12 minutes and the gate's own minimum, so a derived
    /// block only has to be long enough to be an effort rather than a spike.
    static let derivedMinMinutes = Params.standard.minBlockS / 60

    private typealias Reading = (ts: Int, bpm: Int)

    /// The blocks of `w`, in chronological order, or `[w]` unchanged when the span holds fewer than two blocks
    /// separated by a pause of at least `minPauseS`. `hr` may be in any order and may extend beyond the span.
    static func split(_ w: DetectedWorkout, hr: [(ts: Int, bpm: Int)], restingBpm: Int?,
                      params: Params = .standard) -> [DetectedWorkout] {
        let window: [Reading] = hr.filter { $0.ts >= w.startSec && $0.ts <= w.endSec }.sorted { $0.ts < $1.ts }
        guard window.count >= 2 else { return [w] }

        let floor = Double((restingBpm ?? AutoWorkoutDetector.defaultRestingHR) + AutoWorkoutDetector.elevatedMarginBPM)
        let smooth = smoothed(window, widthS: params.smoothWindowS)
        let spans = blocks(window: window, smooth: smooth, floor: floor, alpha: params.alpha, params: params)

        var result: [(start: Int, end: Int)] = []
        for span in spans {
            guard span.end - span.start > params.longBlockS else { result.append(span); continue }
            // A block this long may still hold several efforts joined by an easy stretch that stayed above the
            // first threshold. Re-run on the block alone with the stricter fraction; keep it only if it splits.
            let lo = window.firstIndex { $0.ts >= span.start } ?? 0
            let hi = window.lastIndex { $0.ts <= span.end } ?? (window.count - 1)
            guard lo <= hi else { result.append(span); continue }
            let inner = blocks(window: Array(window[lo...hi]), smooth: Array(smooth[lo...hi]),
                               floor: floor, alpha: params.alpha2, params: params)
            if inner.count > 1 { result.append(contentsOf: inner) } else { result.append(span) }
        }
        guard result.count > 1 else { return [w] }
        return result.map { makeWorkout(start: $0.start, end: $0.end, window: window) }
    }

    /// Centred moving average over the readings within ±`widthS`/2 seconds of each one.
    private static func smoothed(_ readings: [Reading], widthS: Int) -> [Double] {
        let half = widthS / 2
        var out: [Double] = []
        out.reserveCapacity(readings.count)
        var lo = 0, hi = 0
        var acc = 0
        for i in readings.indices {
            while hi < readings.count, readings[hi].ts <= readings[i].ts + half { acc += readings[hi].bpm; hi += 1 }
            while readings[lo].ts < readings[i].ts - half { acc -= readings[lo].bpm; lo += 1 }
            out.append(Double(acc) / Double(hi - lo))
        }
        return out
    }

    /// Nearest-rank percentile: the value at index `min(n - 1, floor(p/100 * n))` of the sorted list.
    private static func percentile(_ values: [Double], _ p: Int) -> Double {
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, p * sorted.count / 100)]
    }

    /// Runs of smoothed readings at or above `floor + alpha * (P - floor)`, closed when two consecutive
    /// readings above the threshold are at least `minPauseS` apart; runs shorter than `minBlockS` are dropped.
    private static func blocks(window: [Reading], smooth: [Double], floor: Double, alpha: Double,
                               params: Params) -> [(start: Int, end: Int)] {
        let high = percentile(smooth, params.percentile)
        let threshold = floor + alpha * (high - floor)
        var out: [(start: Int, end: Int)] = []
        var start: Int?
        var last = 0
        for (reading, value) in zip(window, smooth) where value >= threshold {
            if let s = start {
                if reading.ts - last >= params.minPauseS { out.append((s, last)); start = reading.ts }
            } else {
                start = reading.ts
            }
            last = reading.ts
        }
        if let s = start { out.append((s, last)) }
        return out.filter { $0.end - $0.start >= params.minBlockS }
    }

    /// Average, peak and whole minutes over the raw readings in the block, with the detector's own rules
    /// (rounded mean, floor minutes).
    private static func makeWorkout(start: Int, end: Int, window: [Reading]) -> DetectedWorkout {
        let bpms = window.filter { $0.ts >= start && $0.ts <= end }.map(\.bpm)
        let avg = bpms.isEmpty ? 0 : Int((Double(bpms.reduce(0, +)) / Double(bpms.count)).rounded())
        return DetectedWorkout(startSec: start, endSec: end, avgBpm: avg, peakBpm: bpms.max() ?? avg,
                               durationMin: (end - start) / 60)
    }

    /// Longest gap, in whole minutes, between two consecutive blocks. 0 for fewer than two. For the trace line.
    static func longestPauseMin(_ blocks: [DetectedWorkout]) -> Int {
        guard blocks.count > 1 else { return 0 }
        return zip(blocks, blocks.dropFirst()).map { ($1.startSec - $0.endSec) / 60 }.max() ?? 0
    }

    /// Whole minutes and counts only, no timestamps and no bpm values (the Test Centre line convention).
    static func traceLine(parent: DetectedWorkout, blocks: [DetectedWorkout]) -> String {
        "autoDetect split parentMin=\(parent.durationMin) blocks=\(blocks.count) "
            + "longestPauseMin=\(longestPauseMin(blocks))"
    }
}
