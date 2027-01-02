import XCTest
@testable import StrandDesign

final class ReadableContentInsetTests: XCTestCase {
    func testNoInsetBelowAndAtTheCap() {
        XCTAssertEqual(NoopMetrics.readableContentInset(containerWidth: 0), 0)
        XCTAssertEqual(NoopMetrics.readableContentInset(containerWidth: 466), 0)   // Duo outer display
        XCTAssertEqual(NoopMetrics.readableContentInset(containerWidth: NoopMetrics.readableContentWidth), 0)
    }

    func testInsetCentresTheColumnAboveTheCap() {
        XCTAssertEqual(NoopMetrics.readableContentInset(containerWidth: 669), 34.5)
        XCTAssertEqual(NoopMetrics.readableContentInset(containerWidth: 1024), 212)
    }

    func testTwoColumnThreshold() {
        XCTAssertEqual(NoopMetrics.twoColumnMinWidth, 730)
        for narrow: CGFloat in [0, 375, 382, 466, 669, 729] {   // iPhone, Duo closed and rotated
            XCTAssertNil(NoopMetrics.twoColumnInset(containerWidth: narrow), "\(narrow)")
        }
        XCTAssertEqual(NoopMetrics.twoColumnInset(containerWidth: 730), 0)
        XCTAssertEqual(NoopMetrics.twoColumnInset(containerWidth: 867), 0)    // Duo inner display, beside the rail
        XCTAssertEqual(NoopMetrics.twoColumnInset(containerWidth: 1376), 208)
    }

    // The open Duo is 951 pt wide with the fold at 475.5; the layout starts 16 pt in, beside an 84 pt rail.
    func testGutterSitsOnTheFold() {
        let width: CGFloat = 867 - 2 * 16
        // Rail trailing: the layout starts at window x 16.
        XCTAssertEqual(NoopMetrics.twoColumnGutter(width: width, fold: 459.5...459.5), 446.5...472.5)
        // Rail leading: the layout starts at window x 100.
        XCTAssertEqual(NoopMetrics.twoColumnGutter(width: width, fold: 375.5...375.5), 362.5...388.5)
        // A region wider than the minimum keeps its own width.
        XCTAssertEqual(NoopMetrics.twoColumnGutter(width: width, fold: 439.5...479.5), 439.5...479.5)
    }

    func testGutterIsCentredWithoutAFold() {
        XCTAssertEqual(NoopMetrics.twoColumnGutter(width: 835, fold: nil), 411.5...423.5)
        XCTAssertEqual(NoopMetrics.twoColumnGutter(width: 835, fold: 900...920), 411.5...423.5)
    }
}
