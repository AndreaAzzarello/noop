import Foundation

/// fork: the "ghost run", how far behind or ahead of an earlier run you are at the same distance. Distance and
/// time only; the route is never matched on a map. The idea is from OpenStrap, no code from it.
public struct ForkGhostRun: Codable, Equatable, Sendable {

    /// Cumulative metres at each reference fix, from the first one.
    public let meters: [Double]
    /// Seconds at each reference fix, from the first one, pauses out.
    public let seconds: [Double]

    public var totalMeters: Double { meters.last ?? 0 }

    /// `endMs` is when the workout ended: a pause taken after the last fix belongs to that tail, not to a stop.
    public init?(cumulativeMeters: [Double], timesMs: [Int64], pauseSeconds: Double = 0, endMs: Int64? = nil) {
        guard cumulativeMeters.count == timesMs.count, timesMs.count >= 2 else { return nil }
        var gaps = zip(timesMs.dropFirst(), timesMs).map { Double($0 - $1) / 1000 }
        if let endMs { gaps.append(Double(max(0, endMs - timesMs[timesMs.count - 1])) / 1000) }
        // shortcut: pause spans aren't stored, so the workout's total pause comes out of its longest gaps (over
        // 10 s); store the spans if a run with long stops compares badly.
        var pause = pauseSeconds
        for i in gaps.indices.sorted(by: { gaps[$0] > gaps[$1] }) {
            guard pause > 1, gaps[i] > 10 else { break }
            let cut = min(gaps[i], pause)
            gaps[i] -= cut
            pause -= cut
        }
        meters = cumulativeMeters
        seconds = gaps.prefix(timesMs.count - 1).reduce(into: [0.0]) { $0.append($0[$0.count - 1] + $1) }
    }

    /// Seconds the reference took to reach `distance`, interpolated; nil past its end.
    public func time(atMeters distance: Double) -> Double? {
        guard distance >= 0, distance <= totalMeters else { return nil }
        var lo = 0, hi = meters.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if meters[mid] < distance { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0, meters[lo] > meters[lo - 1] else { return seconds[lo] }
        let t = (distance - meters[lo - 1]) / (meters[lo] - meters[lo - 1])
        return seconds[lo - 1] + t * (seconds[lo] - seconds[lo - 1])
    }

    /// Positive when behind the reference, negative when ahead; nil past its end.
    public func delta(liveSeconds: Double, atMeters distance: Double) -> Double? {
        time(atMeters: distance).map { liveSeconds - $0 }
    }
}
