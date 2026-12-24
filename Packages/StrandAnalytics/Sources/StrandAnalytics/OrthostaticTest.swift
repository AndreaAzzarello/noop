import Foundation

// OrthostaticTest.swift - the fork's guided orthostatic test: 2 min lying, 3 min standing, from the live R-R stream.
//
// NOOP's own estimate, NOT a medical measure and not a diagnosis. Pure and stateless: no clock, no I/O.
// The caller timestamps each R-R packet with the milliseconds since the test started.
//
// Sources (the Polar paper and manual were read in full; the three papers by abstract only):
//   - Polar, "Polar Orthostatic Test" white paper, 18 Jan 2024, Table 1: AVNN and RMSSD lying 60-120 s, standing
//     60-120 s after standing up. Same paper, section 3: optical beat-to-beat intervals "cannot reliably detect"
//     the beats right after a postural change, which is why the peak and the 30:15 ratio are NOT computed here.
//   - Borst et al. 1982, Am J Physiol 243:H676-81: the initial heart-rate response to standing lasts about 20 s.
//   - Munoz et al. 2015, PLoS ONE 10:e0138921: 120 s are enough for an accurate RMSSD.
//
// OUR OWN choices, not the sources': the standing window is 60-180 s after standing (Polar: 60-120 s) to
// gather more beats from a noisy optical signal; a packet gap above `maxGapMs`; a minimum coverage of the window
// by clean beats; the 28-day history and the 7-test rule.
//
// Cleaning and the honesty gates are the spot-HRV ones (`HRVAnalyzer`): nothing new is tuned here.

public enum OrthostaticTest {

    // MARK: - Constants

    /// Lying window analysed (Polar: 60-120 s). The first minute lets the heart rate settle.
    public static let lyingStartMs = 60_000
    public static let lyingEndMs = 120_000
    /// Standing window analysed: 60-180 s after standing up at 120 s (ours; see header).
    public static let standingStartMs = 180_000
    public static let standingEndMs = 300_000
    /// Length of the whole test: 2 min lying, then 3 min standing.
    public static let lyingTotalMs = lyingEndMs
    public static let totalMs = standingEndMs
    /// Longest silence between R-R packets, window edges included, before the window is refused (ours; the
    /// strap sends about one packet a second).
    public static let maxGapMs = 5_000
    /// Share of a window the clean beats must cover (ours; the complement of the spot noise ceiling).
    public static let minCoverage = 1.0 - HRVAnalyzer.defaultSpotMaxRejectedFraction
    /// History compared against (ours; Polar's RMSSD baseline also spans 28 days).
    public static let historyDays = 28
    /// Tests needed, today's included, before a comparison is shown. Today is left out of the average.
    public static let minTestsForComparison = 7

    // MARK: - Types

    /// One R-R packet from the strap with the time it arrived, in ms since the test started.
    public struct Packet: Equatable, Sendable {
        public let elapsedMs: Int
        public let rr: [Int]
        public init(elapsedMs: Int, rr: [Int]) {
            self.elapsedMs = elapsedMs
            self.rr = rr
        }
    }

    public enum Phase: Equatable, Sendable { case lying, standing }

    public enum Reason: Error, Equatable, Sendable {
        /// Too few clean beats, or the clean beats cover too little of the window.
        case tooFewBeats
        /// More than `HRVAnalyzer.defaultSpotMaxRejectedFraction` of the beats were rejected.
        case tooNoisy
        /// No packet for longer than `maxGapMs`.
        case signalGap
        /// The beats add up to more time than the window held (duplicated beats).
        case overCounted
    }

    public struct Result: Equatable, Sendable {
        public let hrLying: Double
        public let hrStanding: Double
        public let rmssdLying: Double
        public let rmssdStanding: Double
        public let beatsLying: Int
        public let beatsStanding: Int
        /// Standing minus lying, in bpm.
        public var hrDelta: Double { hrStanding - hrLying }
    }

    public enum Outcome: Equatable, Sendable {
        case result(Result)
        case invalid(Phase, Reason)
    }

    // MARK: - Evaluation

    /// Evaluate a finished test. Either window failing refuses the whole test: no number is better than an
    /// invented one.
    public static func evaluate(_ packets: [Packet]) -> Outcome {
        let lying = window(packets, lyingStartMs, lyingEndMs)
        let standing = window(packets, standingStartMs, standingEndMs)
        switch (lying, standing) {
        case (.failure(let r), _): return .invalid(.lying, r)
        case (_, .failure(let r)): return .invalid(.standing, r)
        case (.success(let l), .success(let s)):
            return .result(Result(hrLying: l.hr, hrStanding: s.hr, rmssdLying: l.rmssd, rmssdStanding: s.rmssd,
                                  beatsLying: l.beats, beatsStanding: s.beats))
        }
    }

    private struct Stats { let hr: Double; let rmssd: Double; let beats: Int }

    private static func window(_ packets: [Packet], _ start: Int, _ end: Int) -> Swift.Result<Stats, Reason> {
        let inside = packets.filter { $0.elapsedMs >= start && $0.elapsedMs < end }
        // ponytail: a packet's arrival time stands for its beats' time; the edge error is under one packet (~1 s).
        let times = [start] + inside.map(\.elapsedMs).sorted() + [end]
        for i in 1..<times.count where times[i] - times[i - 1] > maxGapMs { return .failure(.signalGap) }
        let raw = inside.flatMap(\.rr).map(Double.init)
        let windowMs = Double(end - start)
        if HRVAnalyzer.spotCaptureOverCounted(beatTimeMs: raw.reduce(0, +), captureMs: windowMs) {
            return .failure(.overCounted)
        }
        let r = HRVAnalyzer.analyze(rawRR: raw)
        guard let rmssd = r.rmssd, let meanNN = r.meanNN, let hr = SpotHrvReading.meanHrFromNN(meanNN) else {
            return .failure(.tooFewBeats)
        }
        if 1.0 - Double(r.nClean) / Double(r.nInput) > HRVAnalyzer.defaultSpotMaxRejectedFraction {
            return .failure(.tooNoisy)
        }
        if meanNN * Double(r.nClean) < minCoverage * windowMs { return .failure(.tooFewBeats) }
        return .success(Stats(hr: hr, rmssd: rmssd, beats: r.nClean))
    }

    // MARK: - History

    /// Mean of the earlier values of one metric (today's excluded), or nil until `minTestsForComparison` tests
    /// exist counting today's. No threshold, no label: the caller shows "today X, your mean Y".
    public static func baseline(previous: [Double]) -> Double? {
        guard previous.count + 1 >= minTestsForComparison else { return nil }
        return previous.reduce(0, +) / Double(previous.count)
    }
}
