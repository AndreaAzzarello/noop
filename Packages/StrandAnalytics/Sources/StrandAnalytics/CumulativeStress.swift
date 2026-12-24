import Foundation

// CumulativeStress.swift - the fork's "accumulated stress": does the last month's stress look like it is
// building up or easing off, compared with the person's OWN month?
//
// NOOP's own estimate from the daily 0-3 stress score. It is NOT any other vendor's formula and NOT a
// medical measure. It is relative by construction: the daily score is already scored against a 30-day
// personal baseline, so a month that was stressful throughout can still read "balanced".
//
// Pure and stateless: no clock, no I/O, nothing stored. The previous result is never kept, because a new
// day moves the baseline and re-scores the older days; "versus last week" is only meaningful inside one
// snapshot.
//
// Over the 31 calendar days ending at `todayKey` (age 0 = today), with s = the day's score and age counted
// in days:
//
//   load  L = sum(w * (s - 1.5)) / sum(w),   w = 0.5 ^ (age / 7)    (a 7-day half-life; 1.5 is neutral)
//   level   L >= +0.15 building up, L <= -0.15 easing off, otherwise balanced
//   trend   D = mean(age 0-6) - mean(age 7-13), each week needing >= 4 scored days
//           D >= +0.2 rising, D <= -0.2 falling, otherwise steady
//
// Days without a score are left out, never filled. Too few days, or a stale newest day, give no level.

public enum CumulativeStress {

    // MARK: - Constants (one place to tune)

    public static let windowDays = 31
    public static let minDays = 14
    public static let maxStaleDays = 3
    public static let neutral = 1.5
    public static let halfLifeDays = 7.0
    public static let levelThreshold = 0.15
    public static let trendThreshold = 0.2
    public static let minWeekDays = 4

    // MARK: - Types

    public enum Level: String, Sendable { case buildingUp, balanced, easingOff }
    public enum Trend: String, Sendable { case rising, steady, falling }

    public struct Result: Equatable, Sendable {
        /// nil = not enough data (see `daysUsed` and `minDays`).
        public let level: Level?
        /// The weighted load L, nil with `level`.
        public let load: Double?
        /// nil when either week has fewer than `minWeekDays` scored days, or with no level.
        public let trend: Trend?
        public let delta: Double?
        /// Scored days inside the window.
        public let daysUsed: Int
        /// Age in days of the newest scored day, nil when there is none.
        public let newestAge: Int?
        /// One entry per window day, oldest first (the last is today); nil = no score that day.
        public let points: [Double?]
    }

    // MARK: - Compute

    /// `byDay` maps `yyyy-MM-dd` to the 0-3 daily score. Keys that do not parse, future days, days older than
    /// the window and non-finite values are ignored; scores are clamped to 0...3.
    public static func compute(byDay: [String: Double], todayKey: String) -> Result {
        var byAge = [Double?](repeating: nil, count: windowDays)
        if let today = dayNumber(todayKey) {
            for (key, value) in byDay where value.isFinite {
                guard let n = dayNumber(key) else { continue }
                let age = today - n
                if age >= 0 && age < windowDays { byAge[age] = min(max(value, 0), 3) }
            }
        }
        let points = Array(byAge.reversed())
        let scored = byAge.enumerated().compactMap { age, v in v.map { (age: age, value: $0) } }
        let newest = scored.first?.age
        guard scored.count >= minDays, let newest, newest <= maxStaleDays else {
            return Result(level: nil, load: nil, trend: nil, delta: nil, daysUsed: scored.count,
                          newestAge: newest, points: points)
        }

        var num = 0.0, den = 0.0
        for (age, value) in scored {
            let w = pow(0.5, Double(age) / halfLifeDays)
            num += w * (value - neutral)
            den += w
        }
        let load = num / den
        let level: Level = load >= levelThreshold ? .buildingUp : (load <= -levelThreshold ? .easingOff : .balanced)

        let last = scored.filter { $0.age < 7 }.map(\.value)
        let prev = scored.filter { $0.age >= 7 && $0.age < 14 }.map(\.value)
        var trend: Trend?
        var delta: Double?
        if last.count >= minWeekDays && prev.count >= minWeekDays {
            let d = last.reduce(0, +) / Double(last.count) - prev.reduce(0, +) / Double(prev.count)
            delta = d
            trend = d >= trendThreshold ? .rising : (d <= -trendThreshold ? .falling : .steady)
        }
        return Result(level: level, load: load, trend: trend, delta: delta, daysUsed: scored.count,
                      newestAge: newest, points: points)
    }

    /// Days since 1970-01-01 of a strict `yyyy-MM-dd` key (proleptic Gregorian), nil if it does not parse.
    static func dayNumber(_ key: String) -> Int? {
        let p = key.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[0].count == 4, p[1].count == 2, p[2].count == 2,
              let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        let yy = m <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
}
