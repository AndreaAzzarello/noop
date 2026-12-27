import XCTest
@testable import Strand

/// fork: the fourth round of iOS polish. Italian is read from the `it` bundle, because the suite runs with
/// `-testLanguage en`.
@MainActor
final class ForkPolish4Tests: XCTestCase {

    private func italian() throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    private func it(_ key: String) throws -> String {
        try italian().localizedString(forKey: key, value: "<missing>", table: "Fork")
    }

    func testLiveBondLabels() throws {
        XCTAssertEqual(try it("FULL BOND"), "Abbinamento completo")
        XCTAssertEqual(try it("Paired · idle"), "Abbinata · inattiva")
        XCTAssertEqual(try it("Bonded · streaming"), "Abbinata · flusso attivo")
    }

    func testLoadingLineHasNoArticle() throws {
        XCTAssertEqual(ForkText.loading("FC a riposo", bundle: try italian()), "Caricamento dati: FC a riposo…")
    }
}
