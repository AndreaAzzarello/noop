import Foundation
import GRDB

// ForkMetricSeriesPrefix.swift — fork-only. Kept in its own file (an extension) so upstream files in this
// package stay untouched and upstream merges cannot conflict here.

extension WhoopStore {

    /// Every metricSeries point of one device whose key starts with `keyPrefix`, on days in
    /// [from, to] (lexicographic YYYY-MM-DD compare), as ONE query. Oldest day first, then key.
    ///
    /// The prefix is turned into a half-open key range (`key >= prefix AND key < prefix-with-its-last-
    /// scalar-incremented`) rather than a `LIKE`, so SQLite can serve it from
    /// idx_metricSeries_device_key_day without scanning the device's other keys. An empty prefix matches
    /// every key.
    public func metricSeriesPrefix(deviceId: String, keyPrefix: String,
                                   from: String, to: String) async throws -> [MetricPoint] {
        try syncRead { db in
            let rows: [Row]
            if let upper = Self.prefixUpperBound(keyPrefix) {
                rows = try Row.fetchAll(db, sql: """
                    SELECT day, key, value FROM metricSeries
                    WHERE deviceId = ? AND key >= ? AND key < ? AND day >= ? AND day <= ?
                    ORDER BY day ASC, key ASC
                    """, arguments: [deviceId, keyPrefix, upper, from, to])
            } else {
                rows = try Row.fetchAll(db, sql: """
                    SELECT day, key, value FROM metricSeries
                    WHERE deviceId = ? AND key >= ? AND day >= ? AND day <= ?
                    ORDER BY day ASC, key ASC
                    """, arguments: [deviceId, keyPrefix, from, to])
            }
            return rows.map { MetricPoint(day: $0["day"], key: $0["key"], value: $0["value"]) }
        }
    }

    /// Smallest string greater than every string that starts with `prefix`, or nil when none exists
    /// (empty prefix, or a prefix made only of the maximum scalar).
    static func prefixUpperBound(_ prefix: String) -> String? {
        var scalars = Array(prefix.unicodeScalars)
        while let last = scalars.popLast() {
            if let next = Unicode.Scalar(last.value + 1) {
                scalars.append(next)
                var s = String.UnicodeScalarView()
                s.append(contentsOf: scalars)
                return String(s)
            }
            // last == U+D7FF would skip the surrogate gap via Unicode.Scalar(0xD800) == nil: drop it and
            // carry into the previous scalar, which is still a correct (looser) upper bound.
        }
        return nil
    }
}
