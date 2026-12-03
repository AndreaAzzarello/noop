import Foundation

/// Pure decoding of Dexcom Share responses: no networking, no state, so every shape is covered by unit tests.
enum DexcomShareParser {

    /// The id Share returns when it refuses a login without an error body.
    static let zeroUUID = "00000000-0000-0000-0000-000000000000"

    /// `Date(1691455258000-0400)` to the instant. The offset is the publisher's display zone only: the epoch
    /// milliseconds already name the instant, so the offset is accepted and ignored.
    static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("Date("), trimmed.hasSuffix(")") else { return nil }
        let inner = trimmed.dropFirst(5).dropLast()
        // The epoch may carry its own leading sign; an offset sign can only follow at least one digit.
        var digits = Substring(inner)
        if let i = inner.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }) {
            let offset = inner[inner.index(after: i)...]
            guard offset.count == 4, offset.allSatisfy(\.isNumber) else { return nil }
            digits = inner[..<i]
        }
        guard let ms = Int64(digits) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
    }

    /// The readings array, oldest first. Entries without a parseable date or a value are skipped one by one,
    /// so one odd row never hides the rest. The wall time `WT` is read first, then `ST` and `DT`; all three
    /// carry the same epoch.
    static func parseReadings(_ data: Data) throws -> [GlucoseReading] {
        if let error = parseError(data) { throw DexcomShareError(serverCode: error.code, message: error.message) }
        guard let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            throw DexcomShareError.malformed
        }
        let readings: [GlucoseReading] = rows.compactMap { row in
            guard let date = ["WT", "ST", "DT"].lazy.compactMap({ (row[$0] as? String).flatMap(parseDate) }).first,
                  let value = (row["Value"] as? NSNumber)?.intValue else { return nil }
            let trend: DexcomTrend
            switch row["Trend"] {
            case let s as String: trend = DexcomTrend(share: s)
            case let n as NSNumber: trend = DexcomTrend(shareNumber: n.intValue)
            default: trend = .notComputable
            }
            return GlucoseReading(date: date, mgdl: value, trend: trend)
        }
        return readings.sorted { $0.date < $1.date }
    }

    /// The quoted UUID string the two login calls return. The all-zero id means "refused" and is rejected.
    static func parseUUID(_ data: Data) -> String? {
        guard let value = (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) as? String,
              let uuid = UUID(uuidString: value), uuid.uuidString != zeroUUID else { return nil }
        return value
    }

    struct ServerError: Equatable {
        let code: String
        let message: String?
    }

    /// A Share error body (`{"Code": ..., "Message": ...}`), or nil when the body is anything else.
    static func parseError(_ data: Data) -> ServerError? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let code = obj["Code"] as? String, !code.isEmpty else { return nil }
        return ServerError(code: code, message: obj["Message"] as? String)
    }
}
