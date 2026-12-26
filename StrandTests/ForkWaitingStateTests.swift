import XCTest
@testable import Strand

final class ForkWaitingStateTests: XCTestCase {

    func testScoredDaysSplitsTheLastTwoWeeks() {
        // Oldest first: a week with 2 scored days, then one with 3.
        let points: [Double?] = [1, 1, nil, nil, nil, nil, nil,
                                 nil, nil, nil, nil, 2, 2, 2]
        XCTAssertEqual(ForkCumulativeStressSection.scoredDays(points, weeksAgo: 0), 3)
        XCTAssertEqual(ForkCumulativeStressSection.scoredDays(points, weeksAgo: 1), 2)
    }
}
