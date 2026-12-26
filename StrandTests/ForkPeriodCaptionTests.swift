import XCTest
@testable import Strand

final class ForkPeriodCaptionTests: XCTestCase {

    func testSelectedCaptionOnlyWhenNothingWidened() {
        func text(_ shown: [TrendsView.Range]) -> String {
            ForkPeriodCaption.text(selectedCaption: "Trailing 90 days", selected: .quarter, shown: shown)
        }
        XCTAssertEqual(text([.quarter, .quarter, .quarter]), "Trailing 90 days")
        XCTAssertEqual(text([.quarter, .year]), "Latest available readings")
    }
}
