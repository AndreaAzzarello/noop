import XCTest
@testable import StrandAnalytics

final class CumulativeStressTests: XCTestCase {
    private let today = "2026-12-24"
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func key(age: Int) -> String {
        let d = cal.date(from: DateComponents(year: 2026, month: 12, day: 24))!
        let c = cal.dateComponents([.year, .month, .day], from: cal.date(byAdding: .day, value: -age, to: d)!)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// `values` listed oldest first, ending today; nil = no score that day.
    private func series(_ values: [Double?]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (i, v) in values.enumerated() {
            if let v { out[key(age: values.count - 1 - i)] = v }
        }
        return out
    }
    private func run(_ values: [Double?]) -> CumulativeStress.Result {
        CumulativeStress.compute(byDay: series(values), todayKey: today)
    }
    private func flat(_ v: Double, days: Int = 31) -> [Double?] { Array(repeating: v, count: days) }
    /// 24 days at `rest`, then 7 days at `recent`.
    private func shifted(rest: Double, recent: Double) -> [Double?] { flat(rest, days: 24) + flat(recent, days: 7) }

    /// The plan's worked example: 27 scored days of 31, a hard last week.
    func testWorkedExample() {
        let old: [Double?] = [1.2, 1.4, 1.1, nil, 1.5, 1.3, 1.0, 1.4, 1.2, nil, 1.6, 1.3, 1.1, 1.4, 1.2, 1.3, 1.5]
        let prev: [Double?] = [1.4, 1.2, nil, 1.6, 1.3, 1.5, 1.4]
        let last: [Double?] = [2.0, 2.2, 1.8, nil, 2.1, 2.3, 1.9]
        let r = run(old + prev + last)
        XCTAssertEqual(r.daysUsed, 27)
        XCTAssertEqual(r.level, .buildingUp)
        XCTAssertEqual(r.load ?? 0, 0.22, accuracy: 0.005)
        XCTAssertEqual(r.trend, .rising)
        XCTAssertEqual(r.delta ?? 0, 0.65, accuracy: 0.005)
        XCTAssertEqual(r.newestAge, 0)
        XCTAssertEqual(r.points.count, 31)
        XCTAssertNil(r.points[27])          // age 3 is a gap and stays a gap
        XCTAssertEqual(r.points[30], 1.9)   // today is last
    }

    func testMirrorIsEasingOffAndFalling() {
        let r = run(shifted(rest: 1.6, recent: 0.8))
        XCTAssertEqual(r.level, .easingOff)
        XCTAssertEqual(r.trend, .falling)
    }

    func testFlatNeutralMonthIsBalancedAndSteady() {
        let r = run(flat(1.5))
        XCTAssertEqual(r.level, .balanced)
        XCTAssertEqual(r.load ?? 9, 0, accuracy: 1e-9)
        XCTAssertEqual(r.trend, .steady)
    }

    func testInsufficientDays() {
        let r = run(flat(2.0, days: 13))
        XCTAssertNil(r.level); XCTAssertNil(r.load); XCTAssertNil(r.trend)
        XCTAssertEqual(r.daysUsed, 13)
        XCTAssertNotNil(run(flat(2.0, days: 14)).level)
        let empty = CumulativeStress.compute(byDay: [:], todayKey: today)
        XCTAssertNil(empty.level); XCTAssertEqual(empty.daysUsed, 0); XCTAssertNil(empty.newestAge)
        XCTAssertEqual(empty.points.count, 31)
    }

    func testStaleNewestDay() {
        // 20 scored days ending 4 days ago.
        let fresh = flat(1.5, days: 27) + [nil, nil, nil, nil]
        let r = run(fresh)
        XCTAssertEqual(r.newestAge, 4)
        XCTAssertNil(r.level)
        // 3 days ago is still fine.
        XCTAssertNotNil(run(flat(1.5, days: 28) + [nil, nil, nil]).level)
    }

    func testIgnoresOutOfWindowFutureInvalidAndNonFinite() {
        var d = series(flat(1.5, days: 14))
        d[key(age: 31)] = 3.0
        d[key(age: 40)] = 3.0
        d[key(age: -1)] = 3.0
        d["2026-13-01"] = 3.0
        d["not-a-day"] = 3.0
        d["2026-12-5"] = 3.0
        d[key(age: 20)] = .nan
        d[key(age: 21)] = .infinity
        let r = CumulativeStress.compute(byDay: d, todayKey: today)
        XCTAssertEqual(r.daysUsed, 14)
        XCTAssertEqual(r.load ?? 9, 0, accuracy: 1e-9)
    }

    func testClampsToDomain() {
        let r = run(flat(9.0))
        XCTAssertEqual(r.points.last ?? nil, 3.0)
    }

    func testBadTodayKeyGivesNoLevel() {
        let r = CumulativeStress.compute(byDay: series(flat(1.5)), todayKey: "garbage")
        XCTAssertNil(r.level); XCTAssertEqual(r.daysUsed, 0)
    }

    func testTrendNeedsFourDaysInEachWeek() {
        var w = flat(1.5)
        for age in [1, 2, 3, 4] { w[30 - age] = nil }   // last week keeps ages 0, 5, 6 = 3 days
        let r = run(w)
        XCTAssertNotNil(r.level)
        XCTAssertNil(r.trend); XCTAssertNil(r.delta)
    }

    func testLevelThresholds() {
        XCTAssertEqual(run(flat(1.5 + 0.16)).level, .buildingUp)
        XCTAssertEqual(run(flat(1.5 + 0.14)).level, .balanced)
        XCTAssertEqual(run(flat(1.5 - 0.16)).level, .easingOff)
        XCTAssertEqual(run(flat(1.5 - 0.14)).level, .balanced)
    }

    func testTrendThresholds() {
        func trend(_ delta: Double) -> CumulativeStress.Trend? {
            run(flat(1.5, days: 17) + flat(1.5, days: 7) + flat(1.5 + delta, days: 7)).trend
        }
        XCTAssertEqual(trend(0.21), .rising)
        XCTAssertEqual(trend(0.19), .steady)
        XCTAssertEqual(trend(-0.21), .falling)
        XCTAssertEqual(trend(-0.19), .steady)
    }

    func testDayNumber() {
        XCTAssertEqual(CumulativeStress.dayNumber("1970-01-01"), 0)
        XCTAssertEqual(CumulativeStress.dayNumber("2000-03-01"), 11_017)
        XCTAssertEqual(CumulativeStress.dayNumber("2024-03-01")! - CumulativeStress.dayNumber("2024-02-28")!, 2)
        XCTAssertNil(CumulativeStress.dayNumber("2026-1-01"))
    }
}
