import Foundation
import StrandAnalytics
import WhoopStore

/// fork: glue between what the Repository already holds and the pure `MonthlyReportEngine`. Pure: no reads, no
/// writes. The five scores come from `TrendsReportData.metricMaps`, so the monthly figures equal the PDF report's;
/// steps go through `ForkGoals.steps` with no estimate, so an on-device estimate never enters a mean or a record.
enum MonthlyReportData {
    /// `UserDefaults` Bool, default off. Not in the `.noopbak` whitelist.
    static let enabledKey = "noop.fork.monthlyReport"

    static func series(days: [DailyMetric], apple: [AppleDaily],
                       zones: [String: HRZoneMinutes.DayRecord],
                       zoneFingerprint: UInt32) -> [MonthlyMetric: [String: Double]] {
        let maps = TrendsReportData.metricMaps(from: days)
        var out: [MonthlyMetric: [String: Double]] = [
            .sleepHours: maps[.sleepHours] ?? [:], .charge: maps[.recovery] ?? [:],
            .effort: maps[.strain] ?? [:], .hrv: maps[.hrv] ?? [:], .restingHr: maps[.restingHr] ?? [:],
        ]
        let imported = Dictionary(apple.compactMap { a in a.steps.map { (a.day, $0) } },
                                  uniquingKeysWith: { _, last in last })
        let strap = Dictionary(days.compactMap { d in d.steps.map { (d.day, $0) } },
                               uniquingKeysWith: { _, last in last })
        var steps: [String: Double] = [:]
        for day in Set(strap.keys).union(imported.keys) {
            // 0 steps is a strap that was not worn, not a measurement.
            if let v = ForkGoals.steps(strap: strap[day], imported: imported[day], estimate: nil), v > 0 {
                steps[day] = v
            }
        }
        out[.steps] = steps
        // Only minutes computed with the current zone set, like the weekly zone card.
        out[.zoneHighMinutes] = zones.filter { $0.value.fingerprint == zoneFingerprint }
            .mapValues { HRZoneMinutes.highMinutes($0.minutes) }
        return out
    }

    /// `rows` come from `Repository.workoutRows()`, already de-duplicated across sources and without dismissed
    /// detections. A workout belongs to the local day it starts on, like every other Today readout.
    static func workouts(_ rows: [WorkoutRow]) -> [MonthlyWorkout] {
        rows.map {
            MonthlyWorkout(day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.startTs))),
                           durationS: $0.durationS ?? Double($0.endTs - $0.startTs),
                           distanceM: $0.distanceM, sport: $0.sport)
        }
    }
}
