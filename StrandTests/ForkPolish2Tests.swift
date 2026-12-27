import XCTest
import StrandAnalytics
@testable import Strand

/// fork: the second round of iOS polish. Italian is read from the `it` bundle, because the suite runs with
/// `-testLanguage en`.
@MainActor
final class ForkPolish2Tests: XCTestCase {

    private func italian() throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    private func it(_ key: String) throws -> String {
        try italian().localizedString(forKey: key, value: "<missing>", table: "Fork")
    }

    func testRangeSelectorItalian() throws {
        XCTAssertEqual(try it("W"), "S")
        XCTAssertEqual(try it("ALL"), "Tutto")
    }

    func testNowLabelStaysInsideTheAlertnessPlotAtBothEnds() {
        XCTAssertTrue(ForkAlertnessCard.nowLabelTrailsLine(now: 0, wake: 0, end: 100))
        XCTAssertFalse(ForkAlertnessCard.nowLabelTrailsLine(now: 100, wake: 0, end: 100))
    }
}
