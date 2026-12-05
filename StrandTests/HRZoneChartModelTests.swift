import XCTest
import StrandAnalytics
import StrandDesign
@testable import Strand

/// Pins the pure half of the zone-coloured workout HR curve: which zone a reading is in, and where the
/// series is split so a coloured run never crosses a threshold.
final class HRZoneChartModelTests: XCTestCase {

    /// HRmax 200 → lower bounds 100 / 120 / 140 / 160 / 180 (Z1…Z5).
    private let zones = HRZones.zones(maxHR: 200, source: "manual")
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func pt(_ minute: Double, _ bpm: Double, segment: String = "default") -> TrendPoint {
        TrendPoint(date: t0.addingTimeInterval(minute * 60), value: bpm, segment: segment)
    }

    func testZoneAtBoundaries() {
        XCTAssertEqual(zones.zoneNumber(forBPM: 99.9), 0)
        XCTAssertEqual(zones.zoneNumber(forBPM: 100), 1)
        XCTAssertEqual(zones.zoneNumber(forBPM: 119.9), 1)
        XCTAssertEqual(zones.zoneNumber(forBPM: 120), 2)
        XCTAssertEqual(zones.zoneNumber(forBPM: 200), 5)
    }

    func testSingleZoneIsOneRun() {
        let runs = HRZoneChartModel.runs([pt(0, 125), pt(1, 130), pt(2, 135)], zoneSet: zones)
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs[0].zone, 2)
        XCTAssertEqual(runs[0].points.count, 3)
    }

    func testCrossingOneThresholdSplitsAtTheInterpolatedPoint() {
        // 110 (Z1) → 130 (Z2) over two minutes crosses 120 exactly halfway.
        let runs = HRZoneChartModel.runs([pt(0, 110), pt(2, 130)], zoneSet: zones)
        XCTAssertEqual(runs.map(\.zone), [1, 2])
        let boundary = runs[0].points.last!
        XCTAssertEqual(boundary.value, 120, accuracy: 1e-9)
        XCTAssertEqual(boundary.date.timeIntervalSince(t0), 60, accuracy: 1e-6)
        XCTAssertEqual(runs[1].points.first!.date, boundary.date)
        XCTAssertEqual(runs[1].points.last!.value, 130, accuracy: 1e-9)
    }

    func testJumpAcrossSeveralZonesCrossesEveryThreshold() {
        // 90 (below Z1) → 170 (Z4): crosses 100, 120, 140, 160.
        let runs = HRZoneChartModel.runs([pt(0, 90), pt(8, 170)], zoneSet: zones)
        XCTAssertEqual(runs.map(\.zone), [0, 1, 2, 3, 4])
        let boundaries = runs.dropLast().map { $0.points.last!.value }
        XCTAssertEqual(boundaries, [100, 120, 140, 160])
        let minutes = runs.dropLast().map { $0.points.last!.date.timeIntervalSince(t0) / 60 }
        for (m, expected) in zip(minutes, [1.0, 3.0, 5.0, 7.0]) { XCTAssertEqual(m, expected, accuracy: 1e-6) }
    }

    func testDescendingCrossesThresholdsInOrder() {
        let runs = HRZoneChartModel.runs([pt(0, 150), pt(2, 110)], zoneSet: zones)
        XCTAssertEqual(runs.map(\.zone), [3, 2, 1])
        XCTAssertEqual(runs.dropLast().map { $0.points.last!.value }, [140, 120])
    }

    func testReadingExactlyOnAThresholdDoesNotDuplicateAPoint() {
        let runs = HRZoneChartModel.runs([pt(0, 110), pt(1, 120), pt(2, 125)], zoneSet: zones)
        XCTAssertEqual(runs.map(\.zone), [1, 2])
        XCTAssertEqual(runs[0].points.count, 2)
        XCTAssertEqual(runs[1].points.count, 2)
        XCTAssertEqual(runs[1].points.first!.date, runs[0].points.last!.date)
    }

    func testSegmentChangeIsAGapNotAnInterpolation() {
        let runs = HRZoneChartModel.runs(
            [pt(0, 110, segment: "0"), pt(1, 112, segment: "0"), pt(10, 150, segment: "1")], zoneSet: zones)
        XCTAssertEqual(runs.map(\.zone), [1, 3])
        XCTAssertEqual(runs[0].points.count, 2)
        XCTAssertEqual(runs[1].points.map(\.value), [150])
    }

    func testUnsortedInputIsOrderedAndEmptyIsEmpty() {
        let runs = HRZoneChartModel.runs([pt(2, 130), pt(0, 110)], zoneSet: zones)
        XCTAssertEqual(runs.map(\.zone), [1, 2])
        XCTAssertTrue(HRZoneChartModel.runs([], zoneSet: zones).isEmpty)
    }

    func testCustomBoundsAreUsed() {
        let custom = HRZones.zones(maxHR: 200, customLowerBounds: [90, 110, 130, 150, 170])
        let runs = HRZoneChartModel.runs([pt(0, 100), pt(2, 120)], zoneSet: custom)
        XCTAssertEqual(runs.map(\.zone), [1, 2])
        XCTAssertEqual(runs[0].points.last!.value, 110, accuracy: 1e-9)
    }

    func testThresholdsAreStrictlyInsideTheDomainAndLabelRoundsUp() {
        let inDomain = HRZoneChartModel.thresholds(zones, in: 100...160)
        XCTAssertEqual(inDomain.map(\.zone), [2, 3])
        let fractional = HRZones.zones(maxHR: 187, source: "manual")   // Z1 lower = 93.5
        let t = HRZoneChartModel.thresholds(fractional, in: 80...200).first!
        XCTAssertEqual(t.value, 93.5, accuracy: 1e-9)
        XCTAssertEqual(t.label, 94)
    }

    func testUsableZoneSetRejectsBadInput() {
        XCTAssertNotNil(HRZoneChartModel.usableZoneSet(zones))
        XCTAssertNil(HRZoneChartModel.usableZoneSet(HRZones.zones(maxHR: 0, source: "manual")))
        let flat = HRZoneSet(zones: (1...5).map {
            HRZone(number: $0, lower: 100, upper: 100, lowerPct: 0.5, upperPct: 0.5)
        }, maxHR: 200, source: "custom")
        XCTAssertNil(HRZoneChartModel.usableZoneSet(flat))
    }

    func testNearestPicksClosestAndEarlierOnTie() {
        let pts = [pt(0, 100), pt(2, 110), pt(4, 120)]
        XCTAssertEqual(HRZoneChartModel.nearest(to: t0.addingTimeInterval(100), in: pts)?.value, 110)
        XCTAssertEqual(HRZoneChartModel.nearest(to: t0.addingTimeInterval(60), in: pts)?.value, 100)
        XCTAssertEqual(HRZoneChartModel.nearest(to: t0.addingTimeInterval(-500), in: pts)?.value, 100)
        XCTAssertNil(HRZoneChartModel.nearest(to: t0, in: []))
    }

    // MARK: paddedDomain

    func testPaddedDomainLeavesRoomAboveARuleNearTheTop() {
        // Thresholds 100/120/140/160/180. 160 sits 1 bpm under the top: margin = max(4, 6% of 61) = 4.
        let padded = HRZoneChartModel.paddedDomain(100.5...161.5, zoneSet: zones)
        XCTAssertEqual(padded.lowerBound, 100.5)
        XCTAssertGreaterThanOrEqual(padded.upperBound, 160 + 4)
        XCTAssertTrue(HRZoneChartModel.thresholds(zones, in: padded).map(\.zone).contains(4))
    }

    func testPaddedDomainIsUnchangedWhenNoRuleIsNearTheTop() {
        XCTAssertEqual(HRZoneChartModel.paddedDomain(60...150, zoneSet: zones), 60...150)
        // A rule exactly one margin below the top is not in the margin.
        XCTAssertEqual(HRZoneChartModel.paddedDomain(90...144, zoneSet: zones), 90...144)
    }

    func testPaddedDomainRepeatsWhenTheRaisedTopReachesTheNextRule() {
        // Custom rules 150 and 153: raising the top over 150 brings 153 into the margin, so it is cleared too.
        let close = HRZones.zones(maxHR: 200, customLowerBounds: [90, 110, 130, 150, 153])
        let padded = HRZoneChartModel.paddedDomain(100...151, zoneSet: close)
        XCTAssertGreaterThanOrEqual(padded.upperBound, 153 + 4)
    }

    func testPaddedDomainIgnoresRulesOutsideTheDomainAndDegenerateRanges() {
        XCTAssertEqual(HRZoneChartModel.paddedDomain(60...90, zoneSet: zones), 60...90)
        XCTAssertEqual(HRZoneChartModel.paddedDomain(120...120, zoneSet: zones), 120...120)
        // A rule at or below the lower bound never moves the top.
        XCTAssertEqual(HRZoneChartModel.paddedDomain(120...150, zoneSet: zones).lowerBound, 120)
    }

    // MARK: paddedDomain termination (float fixed point)

    /// Runs `body` off the main thread and fails (instead of hanging the suite) when it does not return in time.
    private func assertTerminates(_ what: String, timeout: TimeInterval = 5, _ body: @escaping () -> Void) {
        let done = expectation(description: what)
        DispatchQueue.global().async { body(); done.fulfill() }
        wait(for: [done], timeout: timeout)
    }

    /// The pre-fix algorithm, capped, to prove the single pass agrees with it wherever it converged.
    private static func legacyPadded(_ domain: ClosedRange<Double>, zoneSet: HRZoneSet) -> ClosedRange<Double>? {
        let span = domain.upperBound - domain.lowerBound
        guard span.isFinite, span > 0 else { return domain }
        let margin = max(4, 0.06 * span)
        let lowers = zoneSet.zones.map(\.lower).filter { $0.isFinite && $0 > domain.lowerBound }
        var upper = domain.upperBound
        for _ in 0..<100 {
            var changed = false
            for lower in lowers where lower < upper && lower > upper - margin {
                upper = lower + margin
                changed = true
            }
            if !changed { return domain.lowerBound...upper }
        }
        return nil   // did not converge
    }

    func testPaddedDomainTerminatesOnTheFloatFixedPointFromTheField() {
        // HRmax 171 gives a Z5 rule at 153.9; domain 50...156 gives margin 6.36; (153.9 + 6.36) - 6.36 < 153.9 in Double.
        let z = HRZones.zones(maxHR: 171, source: "manual")
        assertTerminates("padded regression") {
            let padded = HRZoneChartModel.paddedDomain(50...156, zoneSet: z)
            XCTAssertEqual(padded.lowerBound, 50)
            XCTAssertGreaterThanOrEqual(padded.upperBound, 153.9 + 6.36 - 1e-9)
        }
    }

    func testPaddedDomainSweepTerminatesAndKeepsItsInvariants() {
        assertTerminates("padded sweep", timeout: 20) {
            var mismatches = 0
            for maxHR in stride(from: 150.0, through: 220.0, by: 1) {
                let z = HRZones.zones(maxHR: maxHR, source: "manual")
                for lo in stride(from: 30.0, through: 120.0, by: 2.5) {
                    for span in stride(from: 1.0, through: 150.0, by: 1.7) {
                        let domain = lo...(lo + span)
                        let padded = HRZoneChartModel.paddedDomain(domain, zoneSet: z)
                        let margin = max(4, 0.06 * span)
                        XCTAssertEqual(padded.lowerBound, domain.lowerBound)
                        XCTAssertGreaterThanOrEqual(padded.upperBound, domain.upperBound)
                        for rule in z.zones.map(\.lower) where rule > lo && rule < padded.upperBound {
                            // No rule is left in the top margin (tolerance for the rounding this fix absorbs).
                            XCTAssertLessThanOrEqual(rule, padded.upperBound - margin + 1e-9)
                        }
                        if let legacy = Self.legacyPadded(domain, zoneSet: z), legacy != padded { mismatches += 1 }
                    }
                }
            }
            XCTAssertEqual(mismatches, 0, "single pass must match the old result wherever the old loop converged")
        }
    }

    func testPaddedDomainGuardsNonFiniteAndDegenerateInput() {
        let z = zones
        assertTerminates("padded guards") {
            XCTAssertEqual(HRZoneChartModel.paddedDomain(120...120, zoneSet: z), 120...120)
            XCTAssertEqual(HRZoneChartModel.paddedDomain(-Double.infinity...150, zoneSet: z).upperBound, 150)
            XCTAssertEqual(HRZoneChartModel.paddedDomain(60...Double.infinity, zoneSet: z).upperBound, Double.infinity)
        }
    }

    func testUnusableZoneSetsFallBackToThePlainChart() {
        XCTAssertNil(HRZoneChartModel.usableZoneSet(HRZones.zones(maxHR: 0, source: "manual")))
        XCTAssertNil(HRZoneChartModel.usableZoneSet(HRZones.zones(maxHR: .nan, source: "manual")))
        XCTAssertNil(HRZoneChartModel.usableZoneSet(HRZones.zones(maxHR: .infinity, source: "manual")))
    }

    func testDrawnTerminatesOnDuplicateAndNonFinitePoints() {
        let z = zones, start = t0
        assertTerminates("drawn degenerate") {
            let same = (0..<500).map { _ in TrendPoint(date: start, value: 120, segment: "default") }
            XCTAssertFalse(HRZoneChartModel.drawn(same, zoneSet: z).runs.isEmpty)
            var weird: [TrendPoint] = []
            for i in 0..<500 {
                var value = Double(60 + i % 120)
                if i % 7 == 0 { value = Double.nan } else if i % 11 == 0 { value = Double.infinity }
                weird.append(TrendPoint(date: start.addingTimeInterval(Double(i)), value: value, segment: "default"))
            }
            _ = HRZoneChartModel.drawn(weird, zoneSet: z)
            XCTAssertEqual(HRZoneChartModel.drawn([], zoneSet: z).runs.count, 0)
        }
    }

    // MARK: Legend bpm ranges

    func testRangesForHRMax191MatchTheAxisThresholds() {
        let z = HRZones.zones(maxHR: 191, source: "manual")
        XCTAssertEqual(HRZoneChartModel.range(forZone: 0, in: z), .below(96))
        XCTAssertEqual(HRZoneChartModel.range(forZone: 1, in: z), .between(96, 114))
        XCTAssertEqual(HRZoneChartModel.range(forZone: 2, in: z), .between(115, 133))
        XCTAssertEqual(HRZoneChartModel.range(forZone: 3, in: z), .between(134, 152))
        XCTAssertEqual(HRZoneChartModel.range(forZone: 4, in: z), .between(153, 171))
        XCTAssertEqual(HRZoneChartModel.range(forZone: 5, in: z), .atLeast(172))
    }

    func testRangesFollowCustomLowerBounds() {
        let z = HRZones.zones(maxHR: 200, customLowerBounds: [90, 110, 130, 150, 170])
        XCTAssertEqual(HRZoneChartModel.range(forZone: 0, in: z), .below(90))
        XCTAssertEqual(HRZoneChartModel.range(forZone: 1, in: z), .between(90, 109))
        XCTAssertEqual(HRZoneChartModel.range(forZone: 5, in: z), .atLeast(170))
    }

    func testRangesAreContiguousAndAgreeWithZoneNumber() {
        let z = HRZones.zones(maxHR: 191, source: "manual")
        // Every whole bpm falls in exactly the zone whose printed range contains it.
        for bpm in 60...200 {
            let zone = z.zoneNumber(forBPM: Double(bpm))
            switch HRZoneChartModel.range(forZone: zone, in: z)! {
            case .below(let hi): XCTAssertLessThan(bpm, hi)
            case .between(let lo, let hi): XCTAssertTrue((lo...hi).contains(bpm), "\(bpm) in Z\(zone)")
            case .atLeast(let lo): XCTAssertGreaterThanOrEqual(bpm, lo)
            }
        }
    }

    func testRangeIsNilForUnknownZone() {
        XCTAssertNil(HRZoneChartModel.range(forZone: 6, in: zones))
        XCTAssertNil(HRZoneChartModel.range(forZone: -1, in: zones))
    }
}
