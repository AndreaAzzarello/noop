import XCTest
@testable import Strand

/// The glucose chart's pure half. Localized wording is asserted through its parts (numbers, the trend label, the
/// formatter's own age string), so the suite passes whatever language the test host runs in.
final class DexcomGlucoseChartModelTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private let en = Locale(identifier: "en_US")

    private func reading(_ minutesAgo: Double, _ mgdl: Int, _ trend: DexcomTrend = .flat) -> GlucoseReading {
        GlucoseReading(date: now.addingTimeInterval(-minutesAgo * 60), mgdl: mgdl, trend: trend)
    }

    func testSegmentsBreakOnlyOnRealGaps() {
        // 5-min cadence with jitter (5:20, 4:40), then a 20-min hole, then one isolated reading after another hole.
        let readings = [reading(60, 100), reading(54.67, 105), reading(50, 110),
                        reading(30, 120), reading(25, 125),
                        reading(5, 140)]
        let points = GlucoseChartModel.points(readings, hours: 3, now: now)
        XCTAssertEqual(points.map(\.segment), ["0", "0", "0", "1", "1", "2"])
        XCTAssertEqual(points.map(\.isIsolated), [false, false, false, false, false, true])
    }

    func testWindowFiltersAndSorts() {
        let readings = [reading(10, 120), reading(7 * 60, 90), reading(2 * 60, 150)]
        let points = GlucoseChartModel.points(readings, hours: 6, now: now)
        XCTAssertEqual(points.map(\.mgdl), [150, 120])
        XCTAssertEqual(GlucoseChartModel.points(readings, hours: 24, now: now).count, 3)
    }

    func testYDomainCoversTargetsAndDataInsideSensorRange() {
        let targets = 70...180
        XCTAssertEqual(GlucoseChartModel.yDomain([], targets: targets), 40...200)
        let high = GlucoseChartModel.points([reading(5, 390), reading(10, 45)], hours: 3, now: now)
        XCTAssertEqual(GlucoseChartModel.yDomain(high, targets: targets), 40...400)
        let mid = GlucoseChartModel.points([reading(5, 230)], hours: 3, now: now)
        XCTAssertEqual(GlucoseChartModel.yDomain(mid, targets: targets), 40...260)
    }

    func testSummary() {
        let points = GlucoseChartModel.points([reading(20, 85), reading(15, 120), reading(10, 190), reading(5, 150),
                                               reading(0, 170)], hours: 6, now: now)
        XCTAssertEqual(GlucoseChartModel.summary(points, targets: 70...180),
                       GlucoseChartModel.Summary(min: 85, max: 190, inRangePercent: 80))
        XCTAssertNil(GlucoseChartModel.summary([], targets: 70...180))
    }

    func testChartAccessibilityLabelCarriesTheSummary() {
        let points = GlucoseChartModel.points([reading(20, 85), reading(15, 120), reading(10, 190), reading(5, 150),
                                               reading(0, 170)], hours: 6, now: now)
        let label = GlucoseChartModel.chartAccessibilityLabel(points, hours: 6, targets: 70...180, unit: .mgdl, locale: en)
        for part in ["6", "85", "190", "80%"] { XCTAssertTrue(label.contains(part), "\(part) missing in \(label)") }
        let mmol = GlucoseChartModel.chartAccessibilityLabel(points, hours: 6, targets: 70...180, unit: .mmol, locale: en)
        XCTAssertTrue(mmol.contains("4.7") && mmol.contains("10.6"), mmol)
    }

    func testValueAccessibilityLabelReadsValueTrendAndAgeTogether() {
        let r = reading(3, 142, .flat)
        let label = GlucoseChartModel.valueAccessibilityLabel(r, unit: .mgdl, now: now, locale: en)
        XCTAssertTrue(label.contains("142"))
        XCTAssertTrue(label.contains(GlucoseChartModel.spokenUnit(.mgdl)))
        XCTAssertTrue(label.contains(DexcomTrend.flat.accessibilityLabel!))
        XCTAssertTrue(label.contains(GlucoseChartModel.age(of: r.date, now: now, style: .full, locale: en)))
        XCTAssertEqual(GlucoseChartModel.age(of: r.date, now: now, style: .full, locale: en), "3 minutes ago")
    }

    func testOutOfRangeValuesReadAsLowAndHigh() {
        XCTAssertEqual(GlucoseChartModel.displayValue(39, unit: .mgdl), GlucoseChartModel.displayValue(20, unit: .mmol))
        XCTAssertNotEqual(GlucoseChartModel.displayValue(39, unit: .mgdl), GlucoseChartModel.displayValue(401, unit: .mgdl))
        XCTAssertEqual(GlucoseChartModel.displayValue(40, unit: .mgdl, locale: en), "40")
        XCTAssertEqual(GlucoseChartModel.displayValue(400, unit: .mgdl, locale: en), "400")
        XCTAssertFalse(GlucoseChartModel.isNumeric(401))
        let label = GlucoseChartModel.valueAccessibilityLabel(reading(1, 30, .notComputable), unit: .mgdl, now: now, locale: en)
        XCTAssertFalse(label.contains(GlucoseChartModel.spokenUnit(.mgdl)), "no unit after Low")
    }

    /// Three readings, a 30 minute hole, two readings, a hole, one lone reading.
    private var scrubPoints: [GlucosePlotPoint] {
        GlucoseChartModel.points([reading(80, 39), reading(75, 100), reading(70, 110),
                                  reading(40, 120), reading(35, 401),
                                  reading(15, 140)], hours: 3, now: now)
    }

    private func scrubbed(_ minutesAgo: Double, tolerance: TimeInterval = 150) -> Int? {
        GlucoseChartModel.reading(at: now.addingTimeInterval(-minutesAgo * 60), in: scrubPoints, tolerance: tolerance)?.mgdl
    }

    func testScrubTakesTheNearestRealReading() {
        XCTAssertEqual(scrubbed(72.6), 100)
        XCTAssertEqual(scrubbed(72.4), 110)
        XCTAssertEqual(scrubbed(75), 100)
    }

    func testScrubInAGapShowsNothing() {
        XCTAssertNil(scrubbed(55))
        XCTAssertEqual(scrubbed(67.5), 110, "2.5 min past the last reading of the run")
        XCTAssertNil(scrubbed(67.4))
        XCTAssertEqual(scrubbed(42.5), 120)
        XCTAssertNil(scrubbed(42.6))
    }

    func testScrubReachesALoneReadingAndStopsAtAThirdOfTheGap() {
        XCTAssertEqual(scrubbed(17), 140)
        XCTAssertEqual(scrubbed(21, tolerance: 3600), 140, "gap of 20 min: up to 6 min 40 s")
        XCTAssertNil(scrubbed(25, tolerance: 3600), "the middle of a gap stays empty")
    }

    func testScrubPastTheEndsAndLowHigh() {
        XCTAssertEqual(scrubbed(87), 39, "Low stays the reading itself")
        XCTAssertNil(scrubbed(90))
        XCTAssertEqual(scrubbed(35), 401)
        XCTAssertEqual(scrubbed(8), 140)
        XCTAssertNil(scrubbed(7))
        XCTAssertNil(GlucoseChartModel.reading(at: now, in: [], tolerance: 150))
    }

    func testDaySwipeStaysOutWhileAndJustAfterScrubbing() {
        var latch = GlucoseChartModel.ScrubLatch()
        XCTAssertFalse(latch.blocksSwipe(now: now))
        latch.set(false, now: now)
        XCTAssertFalse(latch.blocksSwipe(now: now), "a chart going away without a touch blocks nothing")
        latch.set(true, now: now)
        XCTAssertTrue(latch.blocksSwipe(now: now.addingTimeInterval(60)))
        latch.set(false, now: now.addingTimeInterval(60))
        XCTAssertTrue(latch.blocksSwipe(now: now.addingTimeInterval(60.1)))
        XCTAssertFalse(latch.blocksSwipe(now: now.addingTimeInterval(60.4)))
    }

    func testAgeNeverReadsAsFuture() {
        let future = now.addingTimeInterval(40)
        XCTAssertEqual(GlucoseChartModel.age(of: future, now: now, style: .full, locale: en),
                       GlucoseChartModel.age(of: now, now: now, style: .full, locale: en))
    }
}
