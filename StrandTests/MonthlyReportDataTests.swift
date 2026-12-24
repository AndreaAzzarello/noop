import XCTest
import StrandAnalytics
import WhoopStore
@testable import Strand

@MainActor
final class MonthlyReportDataTests: XCTestCase {
    private func metric(_ day: String, steps: Int?, hrv: Double? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: 480, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: 55, avgHrv: hrv, recovery: 70, strain: 40,
                    exerciseCount: nil, steps: steps)
    }

    private func apple(_ day: String, _ steps: Int?) -> AppleDaily {
        AppleDaily(day: day, steps: steps, activeKcal: nil, basalKcal: nil, vo2max: nil,
                   avgHr: nil, maxHr: nil, walkingHr: nil, weightKg: nil)
    }

    func testStepsPreferStrapThenAppleAndNeverEstimateOrZero() {
        let s = MonthlyReportData.series(
            days: [metric("2026-12-01", steps: 9000), metric("2026-12-02", steps: nil), metric("2026-12-03", steps: 0)],
            apple: [apple("2026-12-01", 7000), apple("2026-12-02", 6500), apple("2026-12-04", 4000)],
            zones: [:], zoneFingerprint: 0)
        XCTAssertEqual(s[.steps], ["2026-12-01": 9000, "2026-12-02": 6500, "2026-12-04": 4000])
    }

    func testZoneMinutesKeepOnlyTheCurrentFingerprint() {
        let a = HRZoneMinutes.DayRecord(minutes: [10, 10, 10, 20, 5], fingerprint: 7, sampleCount: 100)
        let b = HRZoneMinutes.DayRecord(minutes: [10, 10, 10, 99, 99], fingerprint: 8, sampleCount: 100)
        let s = MonthlyReportData.series(days: [], apple: [], zones: ["2026-12-01": a, "2026-12-02": b],
                                         zoneFingerprint: 7)
        XCTAssertEqual(s[.zoneHighMinutes], ["2026-12-01": 25])
    }

    func testScoresMatchThePdfReportMaps() {
        let days = [metric("2026-12-01", steps: nil, hrv: 61)]
        let s = MonthlyReportData.series(days: days, apple: [], zones: [:], zoneFingerprint: 0)
        let pdf = TrendsReportData.metricMaps(from: days)
        XCTAssertEqual(s[.hrv], pdf[.hrv]); XCTAssertEqual(s[.charge], pdf[.recovery])
        XCTAssertEqual(s[.effort], pdf[.strain]); XCTAssertEqual(s[.sleepHours], pdf[.sleepHours])
    }

    func testEveryWorkoutKeepsItsOwnRowAndFallsBackToElapsedTime() {
        let t = 1_800_000_000 - 1_800_000_000 % 86_400 + 12 * 3600   // noon UTC: both rows share a local day in any zone
        func row(_ start: Int, dur: Double?) -> WorkoutRow {
            WorkoutRow(startTs: start, endTs: start + 1800, sport: "run", source: "x", durationS: dur,
                       energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: 5000,
                       zonesJSON: nil, notes: nil, steps: nil)
        }
        let out = MonthlyReportData.workouts([row(t, dur: nil), row(t + 3600, dur: 600)])
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0].durationS, 1800); XCTAssertEqual(out[1].durationS, 600)
        XCTAssertEqual(out[0].day, out[1].day)
    }
}
