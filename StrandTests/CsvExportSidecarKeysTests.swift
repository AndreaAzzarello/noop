import XCTest
import StrandAnalytics
@testable import Strand

/// fork: the CSV sidecar must never carry the derived HR-zone cache keys.
final class CsvExportSidecarKeysTests: XCTestCase {

    func testEveryZoneCacheKeyIsDropped() {
        let zoneKeys = HRZoneMinutes.minuteKeys + [HRZoneMinutes.fingerprintKey, HRZoneMinutes.sampleCountKey]
        XCTAssertEqual(CsvExport.sidecarKeys(zoneKeys), [])
    }

    func testOtherKeysPassThroughInOrder() {
        let keys = ["rhr", "fork_hrzone_m3", "hrv_rmssd", "fork_hrzone_fp", "strain"]
        XCTAssertEqual(CsvExport.sidecarKeys(keys), ["rhr", "hrv_rmssd", "strain"])
    }

    func testAKeyThatMerelyContainsThePrefixIsKept() {
        XCTAssertEqual(CsvExport.sidecarKeys(["x_fork_hrzone_m1"]), ["x_fork_hrzone_m1"])
    }
}
