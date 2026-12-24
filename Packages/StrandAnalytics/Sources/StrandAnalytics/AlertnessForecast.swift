import Foundation

// AlertnessForecast.swift - the fork's "alertness forecast": a curve from today's wake-up to bedtime that
// says when the body clock and recent sleep make you likelier to be sharp or slow.
//
// NOOP's own estimate, adapted from a published model of sleepiness. It is NOT any vendor's product and
// NOT a medical or safety measure (never a basis for deciding whether to drive).
//
// Pure and stateless: no clock, no I/O. Everything is a function of the sleep blocks, the wake time and
// the body-clock phase passed in. The caller works in unix seconds plus a time-zone offset, so a curve that
// crosses midnight needs no special case.
//
// Model: Three Process Model of Alertness, Ingre et al. 2014, "Validating and Extending the Three Process
// Model of Alertness in Airline Operations", PLoS ONE 9(10): e108679 (PMC4203690). Equation numbers below
// are that paper's; t is in hours.
//
//   S  homeostatic pressure, falls while awake (1.1), recovers while asleep (1.2-1.5)
//   C  circadian cosine (1.7)
//   U  12 h component, the early-afternoon flattening (1.8)
//   W  sleep inertia after waking (1.6)
//   alertness = S + C + U + W; the paper maps it to the Karolinska Sleepiness Scale as KSS = a + b*(S+C+U+W) (1.9)
//
// OUR OWN assumptions, not the paper's:
//   1. `circadianPhaseAfterTempMinHours`: C peaks 12.3 h after the estimated temperature minimum. Anchored so
//      that the engine's reference minimum (04:30) gives the paper's default phase p = 16.8.
//   2. Sleep inertia (W) is applied after every waking, naps included. The text does not say whether it
//      applies after naps.
//   3. `peakMargin`: a "peak" is every stretch within 0.5 of the day's highest value.
//   4. Sleep before the first block is assumed to follow `assumedAwakeBeforeFirstSleepHours` of wakefulness
//      from the default waking level, and the history restarts after a gap longer than `historyGapHours`.

public enum AlertnessForecast {

    // MARK: - Constants (Ingre et al. 2014 defaults unless marked ours)

    /// Higher asymptote of S (`ha`) and lower asymptote (`la`).
    public static let higherAsymptote = 14.3
    public static let lowerAsymptote = 2.4
    /// Level of S at waking by default (`sw`; Ss = 7.96 at retiring in the 2004 text).
    public static let defaultWakeLevel = 14.0
    /// S while awake: `S = la + (sw - la) * exp(d * taw)`, d = -0.0353 per hour (eq. 1.1).
    public static let wakeDecay = -0.0353
    /// S while asleep (eq. 1.2): `S' = ha - (ha - ss) * exp(g * tas)`, g = ln((ha - 14.0) / (ha - 7.96)) / 8.
    public static var sleepRate: Double { log((higherAsymptote - 14.0) / (higherAsymptote - 7.96)) / 8.0 }
    /// Brake level `bl` (eq. 1.3-1.5): below it, recovery during sleep is linear instead of exponential.
    public static let brakeLevel = 12.2
    /// C (eq. 1.7): amplitude `Ca` 2.5, mesor `Cm` 0, period 24 h, default phase p = 16.8.
    public static let circadianAmplitude = 2.5
    public static let circadianMesor = 0.0
    /// U (eq. 1.8): amplitude `Ua` 0.5, mesor `Um` -0.5, period 12 h, phase p + 3.
    public static let twelveHourAmplitude = 0.5
    public static let twelveHourMesor = -0.5
    /// W (eq. 1.6): `W = Wc * exp(Wd * taw)`, Wc = -5.72, Wd = -1.51 per hour.
    public static let inertiaStart = -5.72
    public static let inertiaDecay = -1.51
    /// KSS mapping (eq. 1.9): KSS = 10.6 - 0.6 * alertness.
    public static let kssIntercept = 10.6
    public static let kssSlope = -0.6

    /// Ours (assumption 1).
    public static let circadianPhaseAfterTempMinHours = 12.3
    /// Low = predicted KSS of 5 or more ("neither alert nor sleepy" and above on the 1-9 scale).
    public static let lowKSS = 5.0
    /// Alertness under which a moment counts as low: KSS >= 5, so alertness <= (10.6 - 5) / 0.6 = 9.33.
    public static var lowBelow: Double { (kssIntercept - lowKSS) / -kssSlope }
    /// Ours (assumption 3).
    public static let peakMargin = 0.5
    /// Ours (assumption 4).
    public static let assumedAwakeBeforeFirstSleepHours = 16.0
    public static let historyGapHours = 20.0
    /// Blocks at least this long count as a night in `Result.nights`.
    public static let nightMinHours = 3.0
    /// A stretch shorter than this is noise, not a window.
    public static let minWindowSeconds = 900
    public static let stepSeconds = 300

    // MARK: - Types

    public struct Block: Equatable, Sendable {
        public let start: Int
        public let end: Int
        public init(start: Int, end: Int) { self.start = start; self.end = end }
    }

    public struct Point: Equatable, Sendable {
        public let ts: Int
        public let value: Double
    }

    public struct Result: Equatable, Sendable {
        /// Awake moments only: a nap leaves a gap in the curve.
        public let points: [Point]
        public let peaks: [Block]
        public let lows: [Block]
        /// S at the main wake-up is under the brake level: recent sleep is weighing on the day.
        public let recentSleepLow: Bool
        /// Blocks of at least `nightMinHours` that fed the simulation.
        public let nights: Int
    }

    // MARK: - Compute

    /// - Parameters:
    ///   - sleeps: every sleep block of the last days, main nights and naps, as unix seconds. Overlaps are merged.
    ///   - wake: end of today's main night; the curve starts here.
    ///   - end: end of the curve (bedtime); at most 24 h after `wake`.
    ///   - tempMinHour: estimated clock hour of the temperature minimum, in [0, 24).
    ///   - tzOffsetSeconds: the local offset for the whole day (one offset: a clock change inside the day is not modelled).
    /// - Returns: nil when nothing can be said (no sleep ending by `wake`, `end` not after `wake`, bad inputs).
    public static func forecast(sleeps: [Block], wake: Int, end: Int, tempMinHour: Double,
                                tzOffsetSeconds: Int) -> Result? {
        guard end > wake, end - wake <= 86_400, tempMinHour.isFinite else { return nil }
        let blocks = history(sleeps)
        guard let lastMain = blocks.last(where: { $0.end <= wake }) else { return nil }

        // S at the end of every block, simulated from the first one.
        var level = lowerAsymptote + (defaultWakeLevel - lowerAsymptote) * exp(wakeDecay * assumedAwakeBeforeFirstSleepHours)
        var after: [Double] = []
        for (i, b) in blocks.enumerated() {
            if i > 0 { level = awake(level, hours: hours(blocks[i - 1].end, b.start)) }
            level = asleep(level, hours: hours(b.start, b.end))
            after.append(level)
        }
        let atWake = after[blocks.firstIndex(of: lastMain)!]

        let p = tempMinHour + circadianPhaseAfterTempMinHours
        var samples: [(ts: Int, value: Double?)] = []
        var ts = wake
        while ts <= end {
            if blocks.contains(where: { $0.start <= ts && ts < $0.end }) {
                samples.append((ts, nil))
            } else if let i = blocks.lastIndex(where: { $0.end <= ts }) {
                let taw = hours(blocks[i].end, ts)
                let tod = timeOfDay(ts, tzOffsetSeconds)
                let s = awake(after[i], hours: taw)
                let c = circadianMesor + circadianAmplitude * cos(2 * .pi / 24 * (tod - p))
                let u = twelveHourMesor + twelveHourAmplitude * cos(2 * .pi / 12 * (tod - p - 3))
                samples.append((ts, s + c + u + inertiaStart * exp(inertiaDecay * taw)))
            }
            ts += stepSeconds
        }
        let values = samples.compactMap(\.value)
        guard let top = values.max() else { return nil }
        return Result(points: samples.compactMap { s in s.value.map { Point(ts: s.ts, value: $0) } },
                      peaks: windows(samples) { $0 >= top - peakMargin },
                      lows: windows(samples) { $0 < lowBelow },
                      recentSleepLow: atWake < brakeLevel,
                      nights: blocks.filter { hours($0.start, $0.end) >= nightMinHours }.count)
    }

    // MARK: - Pieces (internal so the tests can pin them)

    /// S after `hours` awake (eq. 1.1).
    static func awake(_ s: Double, hours: Double) -> Double {
        lowerAsymptote + (s - lowerAsymptote) * exp(wakeDecay * max(hours, 0))
    }

    /// S after `hours` asleep, starting at `ss` (eq. 1.2-1.5): linear below the brake level, exponential above.
    static func asleep(_ ss: Double, hours h: Double) -> Double {
        let g = sleepRate
        let h = max(h, 0)
        if ss >= brakeLevel { return higherAsymptote - (higherAsymptote - ss) * exp(g * h) }
        let slope = g * (brakeLevel - higherAsymptote)
        let bt = (brakeLevel - ss) / slope
        if h <= bt { return ss + h * slope }
        return higherAsymptote - (higherAsymptote - brakeLevel) * exp(g * (h - bt))
    }

    /// Sorted, overlap-merged blocks, restarted after the last gap longer than `historyGapHours` so a missing
    /// night reads as unknown, not as debt.
    static func history(_ sleeps: [Block]) -> [Block] {
        var merged: [Block] = []
        for b in sleeps.filter({ $0.end > $0.start }).sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, b.start <= last.end {
                merged[merged.count - 1] = Block(start: last.start, end: max(last.end, b.end))
            } else { merged.append(b) }
        }
        var from = 0
        for i in merged.indices.dropFirst() where hours(merged[i - 1].end, merged[i].start) > historyGapHours { from = i }
        return Array(merged[from...])
    }

    static func hours(_ a: Int, _ b: Int) -> Double { Double(b - a) / 3_600 }

    /// Local clock hour in [0, 24).
    static func timeOfDay(_ ts: Int, _ tz: Int) -> Double {
        Double(((ts + tz) % 86_400 + 86_400) % 86_400) / 3_600
    }

    /// Runs of samples satisfying `test`, at least `minWindowSeconds` long. A run ends at the first sample that
    /// fails or is asleep; a run still open at the last sample ends there.
    static func windows(_ samples: [(ts: Int, value: Double?)], where test: (Double) -> Bool) -> [Block] {
        var out: [Block] = []
        var open: Int?
        func close(_ at: Int) {
            if let s = open, at - s >= minWindowSeconds { out.append(Block(start: s, end: at)) }
            open = nil
        }
        for s in samples {
            if let v = s.value, test(v) { if open == nil { open = s.ts } } else { close(s.ts) }
        }
        if let last = samples.last { close(last.ts) }
        return out
    }
}
