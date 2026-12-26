import XCTest
import StrandAnalytics
@testable import Strand

final class ForkNormalRangeTests: XCTestCase {

    func testBandIsTheBaselinePlusMinusTheInRangeSigma() throws {
        let cfg = try XCTUnwrap(ForkNormalRange.cfg(for: "hrv"))
        let values = (0..<20).map { 50 + Double($0 % 5) }
        let s = Baselines.foldHistory(values.map { $0 }, cfg: cfg)
        guard case let .ready(typical, low, high) = ForkNormalRange.state(values: values, cfg: cfg) else {
            return XCTFail("20 nights must be enough")
        }
        XCTAssertEqual(typical, s.baseline)
        XCTAssertEqual(high - typical, VitalBands.sigmaK * Baselines.sigma(s), accuracy: 1e-9)
        XCTAssertEqual(typical - low, high - typical, accuracy: 1e-9)
    }

    func testTooFewNightsSaysHowManyAreMissing() throws {
        let cfg = try XCTUnwrap(ForkNormalRange.cfg(for: "rhr"))
        XCTAssertEqual(ForkNormalRange.state(values: Array(repeating: 55, count: 10), cfg: cfg),
                       .needs(nights: 4))
    }

    func testOnlySingleScaleNightSignalsHaveARange() {
        XCTAssertNotNil(ForkNormalRange.cfg(for: "resp_rate"))
        XCTAssertNil(ForkNormalRange.cfg(for: "skin_temp"))
        XCTAssertNil(ForkNormalRange.cfg(for: "spo2"))
    }
}
