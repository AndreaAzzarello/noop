import XCTest
import StrandImport
@testable import Strand

/// fork: the second UI residues round. Italian is read from the `it` bundle, because the suite runs with
/// `-testLanguage en`.
final class ForkPolish9Tests: XCTestCase {

    private func italian() throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    func testEffortHeadlineAgreesWithEveryPeriod() throws {
        let bundle = try italian()
        XCTAssertEqual([7, 30, 90, 365, nil].map { ForkText.effortHeadline(days: $0, bundle: bundle) },
                       ["Sforzo questa settimana", "Sforzo questo mese", "Sforzo questo trimestre",
                        "Sforzo quest'anno", "Sforzo complessivo"])
    }
}
