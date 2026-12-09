import Foundation
import SwiftUI
import WhoopStore
import StrandAnalytics

// fork: HR-zone summary for the Workouts list that also covers sessions WITHOUT an imported zone split.
//
// Per workout the rule is the one the detail screen already applies: the imported WHOOP split when the
// row has one, otherwise the minutes derived from the strap's own HR (`Repository.workoutZoneMinutes`,
// which uses `Profile.hrZoneSet`, the single zone definition of the app). Nothing here reads the
// database; the caller hands in the derived minutes it computed off the main thread.
enum WorkoutZonesDerived {

    /// How many sessions of one window get a derived split per pass. The newest sessions are served
    /// first; the section header states how many sessions the figures cover, so a cap is never silent.
    static let derivationLimit = 60

    /// Memo key for one derived split. The zone fingerprint makes a threshold or max-HR change
    /// invalidate the entry without any explicit eviction.
    static func key(startTs: Int, endTs: Int, fingerprint: UInt32) -> String {
        "\(startTs)-\(endTs)-\(fingerprint)"
    }

    /// Rows that still need a derived split: no usable import, not yet tried for this fingerprint,
    /// newest first, capped at `limit`.
    static func rowsToDerive(from rows: [WorkoutRow], tried: Set<String>, fingerprint: UInt32,
                             limit: Int = derivationLimit) -> [WorkoutRow] {
        let pending = rows.filter { row in
            WorkoutZones.percents(row.zonesJSON) == nil
                && !tried.contains(key(startTs: row.startTs, endTs: row.endTs, fingerprint: fingerprint))
        }
        return Array(pending.sorted { $0.startTs > $1.startTs }.prefix(max(0, limit)))
    }

    /// Where the figures of a summary come from.
    enum Origin: Equatable {
        case imported, strap, mixed
    }

    /// Section overline. The imported wording is the existing catalog key; the new ones live in Fork.xcstrings
    /// (looked up here, then handed on verbatim since `SectionHeader` takes a `LocalizedStringKey`).
    static func overline(_ origin: Origin) -> LocalizedStringKey {
        switch origin {
        case .imported: return "Whoop import"
        case .strap: return LocalizedStringKey(String(localized: "From strap HR", table: "Fork"))
        case .mixed: return LocalizedStringKey(String(localized: "Whoop import + strap HR", table: "Fork"))
        }
    }

    static func footnote(_ origin: Origin) -> Text {
        switch origin {
        case .imported:
            return Text("Share of imported zone time, duration-weighted across sessions (approximate).")
        case .strap:
            return Text(String(localized: "Share of zone time from the strap's heart rate, duration-weighted across sessions (approximate).", table: "Fork"))
        case .mixed:
            return Text(String(localized: "Share of zone time: imported split where available, otherwise from the strap's heart rate (approximate).", table: "Fork"))
        }
    }

    struct Result {
        let summary: WorkoutZones.Summary
        let origin: Origin
    }

    /// Sums import minutes (duration-weighted percentages) and derived strap minutes across `rows`.
    /// `derived` is keyed by `key(...)`. Returns nil when no session carries any zone time.
    static func summary(from rows: [WorkoutRow], derived: [String: [Double]],
                        fingerprint: UInt32) -> Result? {
        var mins = [Double](repeating: 0, count: 5)
        var imported = 0, strap = 0
        for r in rows {
            if let p = WorkoutZones.percents(r.zonesJSON) {
                let durMin = (r.durationS ?? Double(r.endTs - r.startTs)) / 60.0
                guard durMin > 0 else { continue }
                for i in 0..<5 { mins[i] += durMin * p[i] / 100.0 }
                imported += 1
            } else if let d = derived[key(startTs: r.startTs, endTs: r.endTs, fingerprint: fingerprint)],
                      d.count == 5, d.contains(where: { $0 > 0 }) {
                for i in 0..<5 { mins[i] += d[i] }
                strap += 1
            }
        }
        guard imported + strap > 0, mins.reduce(0, +) > 0 else { return nil }
        let origin: Origin = strap == 0 ? .imported : (imported == 0 ? .strap : .mixed)
        return Result(summary: WorkoutZones.Summary(minutes: mins, sessionsWithZones: imported + strap),
                      origin: origin)
    }
}
