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

    private func it(_ key: String) throws -> String {
        try italian().localizedString(forKey: key, value: "<missing>", table: "Fork")
    }

    func testRestingHeartRateSegmentIsSpelledOut() throws {
        XCTAssertEqual(try it("RHR"), "FC a riposo")
    }

    func testDoseOverlineIsPlainItalian() throws {
        XCTAssertEqual(try it("Starts from typical values, adapts to your data"),
                       "Parte dai valori tipici, si adatta ai tuoi dati")
    }

    func testWhatMovesHeadingAgreesInGender() throws {
        let b = try italian()
        XCTAssertEqual(["recovery", "hrv", "sleep_performance", "rhr"].map { ForkText.whatMoves($0, bundle: b) },
                       ["Cosa influenza la tua Carica", "Cosa influenza la tua HRV",
                        "Cosa influenza il tuo Riposo", "Cosa influenza la tua FC a riposo"])
    }

    func testOverlapSentencesNameTheScoreWithItsArticle() throws {
        let b = try italian()
        for (key, name) in [("recovery", "e la tua Carica"), ("hrv", "e la tua HRV"),
                            ("sleep_performance", "e il tuo Riposo"), ("rhr", "e la tua FC a riposo")] {
            XCTAssertTrue(ForkText.noEffectOverlap(key, bundle: b).contains(name + " per misurare"))
            XCTAssertTrue(ForkText.noRankedOverlap(key, bundle: b).contains(name + ". Continua"))
        }
    }
}
