import XCTest
@testable import StrandDesign

final class ReadableContentInsetTests: XCTestCase {
    func testNoInsetBelowAndAtTheCap() {
        XCTAssertEqual(NoopMetrics.readableContentInset(containerWidth: 0), 0)
        XCTAssertEqual(NoopMetrics.readableContentInset(containerWidth: 466), 0)   // Duo outer display
        XCTAssertEqual(NoopMetrics.readableContentInset(containerWidth: NoopMetrics.readableContentWidth), 0)
    }

    func testInsetCentresTheColumnAboveTheCap() {
        XCTAssertEqual(NoopMetrics.readableContentInset(containerWidth: 669), 34.5)   // Duo inner display
        XCTAssertEqual(NoopMetrics.readableContentInset(containerWidth: 1024), 212)
    }
}
