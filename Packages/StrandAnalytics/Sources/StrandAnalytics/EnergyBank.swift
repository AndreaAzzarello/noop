import Foundation
import WhoopProtocol

// EnergyBank.swift - the fork's "energy battery": a 0-100 level that starts at today's Charge on waking,
// recharges with naps and calm hours, and drains with effort, stress and plain waking time.
//
// NOOP's own estimate from heart rate. It is NOT any other vendor's formula and NOT a medical measure.
//
// Pure and stateless: the whole day is recomputed from its inputs every call, so a value computed live and
// one recomputed after late data arrives are the same for every complete hour. No clock, no I/O.
//
// Per hour (clipped to [wake, now]), with f = worn hours, n = nap hours, E = zone-minutes (the Effort
// zones), L = the hour's 0-3 stress level (nil when unscored, masked for movement, or no personal baseline):
//
//   + napRechargePerHour * n
//   + restRechargePerHour * max(0, restBelow - L) * f
//   - max(effortPerZoneMinute * E, stressDrainPerHour * max(0, L - stressAbove) * f)   effort OR stress
//   - baseDrainPerHour * f
//
// clamped to 0...100 after every hour. An hour with no heart rate and no nap changes nothing.

public enum EnergyBank {

    // MARK: - Constants (one place to tune)

    public static let napRechargePerHour = 20.0
    public static let restRechargePerHour = 4.0
    public static let restBelow = 1.0
    public static let effortPerZoneMinute = 0.12
    public static let stressDrainPerHour = 4.0
    public static let stressAbove = 1.5
    public static let baseDrainPerHour = 1.5
    public static let hourSeconds = 3_600

    /// Stop showing a value once the last main night began this long ago (the limit past which the app
    /// itself opens a new day).
    public static var pauseAfterSeconds: Int { DayCycleResolver.absoluteMaxOpenSeconds }

    // MARK: - Types

    /// What mostly moved a segment: a recharge beating all drain, effort or stress costing at least the
    /// base drain, otherwise the base drain alone, or nothing (no data).
    public enum Cause: Equatable, Sendable { case recharge, effort, stress, base, none }

    public struct Point: Equatable, Sendable {
        /// End of the segment (unix seconds); the first point sits at the wake time.
        public let ts: Int
        public let value: Double
        /// True when the segment carried no heart rate and no nap, so the line is flat by lack of data.
        public let dashed: Bool
        public let cause: Cause
    }

    /// Unclamped sums of each term over the day, in battery points.
    public struct Totals: Equatable, Sendable {
        public var nap = 0.0, rest = 0.0, effort = 0.0, stress = 0.0, base = 0.0
    }

    public struct Result: Equatable, Sendable {
        public let points: [Point]
        public let totals: Totals
        public let wornSeconds: Int
        public let spanSeconds: Int
        /// False when stress and rest were left out (no personal baseline yet).
        public let stressUsed: Bool
        public var value: Double { points.last?.value ?? 0 }
        /// Change over the last segment, for the trend arrow.
        public var lastDelta: Double {
            points.count >= 2 ? points[points.count - 1].value - points[points.count - 2].value : 0
        }
    }

    public static func isPaused(now: Int, nightOnset: Int) -> Bool {
        now - nightOnset >= pauseAfterSeconds
    }

    // MARK: - Compute

    /// - Parameters:
    ///   - charge: today's Charge (0-100); nil gives nil, a number is never invented.
    ///   - wake: end of the main night group. `now`: end of the read.
    ///   - nightOnset: start of that group, for the pause rule.
    ///   - hr: heart rate, ascending by ts.
    ///   - naps: sleep sessions outside the main night group, as (start, end) unix seconds.
    ///   - stress: `DaytimeStress.Result.hours` (NOT `timeline`: its windows overlap). Empty = no baseline.
    ///   - tzOffsetSeconds: the offset `DaytimeStress.analyze` was given, so the hour grid matches its hours.
    public static func compute(charge: Double?, wake: Int, now: Int, nightOnset: Int,
                               hr: [HRSample], naps: [(start: Int, end: Int)],
                               stress: [DaytimeStress.HourPoint], tzOffsetSeconds: Int,
                               restingHR: Double, hrMax: Double) -> Result? {
        guard let charge, now > wake, !isPaused(now: now, nightOnset: nightOnset),
              hrMax > restingHR else { return nil }
        let napWindows = naps.map { (start: max($0.start, wake), end: min($0.end, now)) }
            .filter { $0.end > $0.start }
        func inNap(_ ts: Int) -> Bool { napWindows.contains { ts >= $0.start && ts < $0.end } }

        let samples = hr.filter { $0.ts >= wake && $0.ts < now }
        let durations = StrainScorer.sampleDurationsMinutes(samples)
        let reserve = hrMax - restingHR
        let levelByHour = Dictionary(stress.compactMap { p in p.level.map { (p.startTs, $0) } },
                                     uniquingKeysWith: { a, _ in a })

        var level = min(max(charge, 0), 100)
        var points = [Point(ts: wake, value: level, dashed: false, cause: .none)]
        var totals = Totals()
        var worn = 0.0
        var i = 0
        var segStart = wake
        while segStart < now {
            let hourStart = floorDiv(segStart + tzOffsetSeconds, hourSeconds) * hourSeconds - tzOffsetSeconds
            let segEnd = min(hourStart + hourSeconds, now)
            var wornMin = 0.0, zoneMin = 0.0
            while i < samples.count, samples[i].ts < segEnd {
                if !inNap(samples[i].ts) {
                    wornMin += durations[i]
                    zoneMin += Double(StrainScorer.zoneWeight(Double(samples[i].bpm), restingHR: restingHR,
                                                              hrReserve: reserve)) * durations[i]
                }
                i += 1
            }
            let segHours = Double(segEnd - segStart) / Double(hourSeconds)
            let f = min(wornMin / 60.0, segHours)
            let n = napWindows.reduce(0.0) {
                $0 + Double(max(0, min($1.end, segEnd) - max($1.start, segStart))) / Double(hourSeconds)
            }
            let l = levelByHour[hourStart]
            let nap = napRechargePerHour * n
            let rest = l.map { restRechargePerHour * max(0, restBelow - $0) * f } ?? 0
            let effort = effortPerZoneMinute * zoneMin
            let stressDrain = l.map { stressDrainPerHour * max(0, $0 - stressAbove) * f } ?? 0
            let base = baseDrainPerHour * f
            totals.nap += nap; totals.rest += rest; totals.base += base
            if effort >= stressDrain { totals.effort += effort } else { totals.stress += stressDrain }
            let drain = max(effort, stressDrain)
            level = min(max(level + nap + rest - drain - base, 0), 100)
            worn += f
            let cause: Cause = f == 0 && n == 0 ? .none
                : nap + rest > drain + base ? .recharge
                : drain > 0 && drain >= base ? (effort >= stressDrain ? .effort : .stress) : .base
            points.append(Point(ts: segEnd, value: level, dashed: f == 0 && n == 0, cause: cause))
            segStart = segEnd
        }
        return Result(points: points, totals: totals, wornSeconds: Int(worn * Double(hourSeconds)),
                      spanSeconds: now - wake, stressUsed: !levelByHour.isEmpty)
    }

    private static func floorDiv(_ a: Int, _ b: Int) -> Int { DaytimeStress.floorDiv(a, b) }
}
