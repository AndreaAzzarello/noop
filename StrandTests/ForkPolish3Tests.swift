import XCTest
import StrandAnalytics
@testable import Strand

/// fork: the third round of iOS polish. Italian is read from the `it` bundle, because the suite runs with
/// `-testLanguage en`.
@MainActor
final class ForkPolish3Tests: XCTestCase {

    private func italian() throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    func testWhatMovesHeadingAgreesInGender() throws {
        let b = try italian()
        XCTAssertEqual(["recovery", "hrv", "sleep_performance", "rhr"].map { ForkText.whatMoves($0, bundle: b) },
                       ["Cosa influenza la tua Carica", "Cosa influenza la tua HRV",
                        "Cosa influenza il tuo Riposo", "Cosa influenza la tua FC a riposo"])
    }
}
