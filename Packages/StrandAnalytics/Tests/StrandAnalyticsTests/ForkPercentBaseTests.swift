import XCTest
@testable import StrandAnalytics

final class ForkPercentBaseTests: XCTestCase {

    /// Effort over the previous week (1-7 June) at `previous`, over this week (8-14 June) at `current`.
    private func digest(previous: Double, current: Double) -> WeeklyDigest {
        var effort: [String: Double] = [:]
        for d in 1...7 { effort[String(format: "2026-06-%02d", d)] = previous }
        for d in 8...14 { effort[String(format: "2026-06-%02d", d)] = current }
        return WeeklyDigestEngine.build(byMetric: [.effort: effort], anchorDay: "2026-06-13")
    }

    private func magnitude(_ d: WeeklyDigest) -> WeeklyFocalPoint.Magnitude? {
        guard case let .mover(_, _, magnitude, _, _, _)? = d.focalItems.first else { return nil }
        return magnitude
    }

    func testSmallBaseDropsThePercentage() {
        let d = digest(previous: 5, current: 23)
        XCTAssertEqual(d.summary(.effort)?.hasSmallPercentBase, true)
        XCTAssertEqual(magnitude(d), .amount(18, unit: ""))
    }

    func testThresholdIsTheTypicalSpreadItself() {
        let atLimit = digest(previous: 12, current: 30)
        XCTAssertEqual(atLimit.summary(.effort)?.hasSmallPercentBase, false)
        XCTAssertEqual(magnitude(atLimit), .percent(150))
        XCTAssertEqual(digest(previous: 11.9, current: 30).summary(.effort)?.hasSmallPercentBase, true)
    }
}
