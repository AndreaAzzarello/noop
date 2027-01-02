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
}
