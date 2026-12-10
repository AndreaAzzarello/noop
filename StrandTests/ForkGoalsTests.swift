import XCTest
@testable import Strand

final class ForkGoalsTests: XCTestCase {

    func testStepsPrecedenceIsStrapThenImportedThenEstimate() {
        XCTAssertEqual(ForkGoals.steps(strap: 900, imported: 700, estimate: 500), 900)
        XCTAssertEqual(ForkGoals.steps(strap: nil, imported: 700, estimate: 500), 700)
        XCTAssertEqual(ForkGoals.steps(strap: nil, imported: nil, estimate: 500), 500)
        XCTAssertNil(ForkGoals.steps(strap: nil, imported: nil, estimate: nil))
    }

    func testAZeroStrapCountIsStillARealCount() {
        // Same as the cards before: a strap that reports 0 does not fall through to Health.
        XCTAssertEqual(ForkGoals.steps(strap: 0, imported: 700, estimate: 500), 0)
    }
}
