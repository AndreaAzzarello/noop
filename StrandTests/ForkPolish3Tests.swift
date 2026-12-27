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

    func testDoseCardSpeaksItalianWithoutEngineNames() throws {
        let b = try italian()
        XCTAssertEqual(ForkText.doseForecast(.alcohol, step: "2 bevande", amount: "5%", lower: true, days: nil,
                                             bundle: b),
                       "Con 2 bevande stasera, domani la tua Carica tende a essere più bassa di circa 5%, in base a schemi tipici.")
        XCTAssertTrue(ForkText.doseForecast(.caffeine, step: "Sera", amount: "8 ms", lower: false, days: 9, bundle: b)
            .hasSuffix("di circa 8 ms, sulla base di 9 tuoi giorni con caffeina tardiva."))
        XCTAssertEqual(ForkText.doseTomorrow(.alcohol, bundle: b), "Carica di domani")
        XCTAssertEqual(ForkText.dosePerUnit(.alcohol, bundle: b), "Ogni bevanda in più")
        for behavior in DosedBehavior.allCases {
            for flag in [true, false] {
                XCTAssertFalse(ForkText.doseBanner(behavior, contradicts: flag, bundle: b).contains("Charge"))
                XCTAssertTrue(ForkText.doseCurveLabel(behavior, amount: "−5%", typical: flag, bundle: b)
                    .hasPrefix("Curva dose-risposta."))
            }
            XCTAssertTrue(ForkText.doseNoExtra(behavior, bundle: b).hasPrefix("Niente extra"))
        }
    }

    func testJournalGroupVoiceOverLabel() throws {
        let b = try italian()
        XCTAssertEqual(ForkText.journalGroupLabel("Salute", items: 1, collapsed: true, bundle: b),
                       "Salute, 1 voce, compresso")
        XCTAssertEqual(ForkText.journalGroupLabel("Salute", items: 4, collapsed: false, bundle: b),
                       "Salute, 4 voci, espanso")
    }

    func testAZeroChangeCarriesNoSign() {
        XCTAssertEqual(ForkText.sign(-0.3, shown: "0"), "")
        XCTAssertEqual(ForkText.sign(0.01, shown: "0,0 rpm"), "")
        XCTAssertEqual(ForkText.sign(-0.02, shown: "0.0 /100"), "")
        XCTAssertEqual(ForkText.sign(-0.4, shown: "0,4"), "−")
        XCTAssertEqual(ForkText.sign(12, shown: "12%"), "+")
    }

    func testCoachGlossaryAsksForTheDecimalComma() {
        XCTAssertTrue(ForkCoachLanguage.systemPrompt("base", language: "it").contains("\"9,9 ore\""))
    }

    func testExploreStringsAreItalianForDisplayOnly() throws {
        let b = try italian()
        XCTAssertEqual(ForkText.unit("yrs", shown: "34", bundle: b), "anni")
        XCTAssertEqual(ForkText.unit("yrs", shown: "1", bundle: b), "anno")
        XCTAssertEqual(ForkText.unit("steps", bundle: b), "passi")
        XCTAssertEqual(ForkText.unit("bpm", bundle: b), "bpm")
        XCTAssertEqual(try it("Heart"), "Cuore")
        XCTAssertEqual(try it("HR Zones 1-3"), "Zone FC 1-3")
        let age = try XCTUnwrap(MetricCatalog.metric(key: "fitness_age", source: "my-whoop"))
        XCTAssertEqual(age.unit, "yrs")
        XCTAssertEqual(age.category, "Heart")
    }

    func testDisplayedMetricFiguresUseTheLanguageSeparator() {
        let italy = Locale(identifier: "it_IT")
        XCTAssertEqual(ForkText.localizedDecimal("12.5 /21", locale: italy), "12,5 /21")
        XCTAssertEqual(ForkText.localizedDecimal("+0.6 Δ°C", locale: italy), "+0,6 Δ°C")
        XCTAssertEqual(ForkText.localizedDecimal("74.5 kg", locale: Locale(identifier: "en_US")), "74.5 kg")
    }

    func testSentencesAndCorrelationsNeverShowASignedZero() throws {
        XCTAssertFalse(ForkText.signed(-0.001).contains("−"))
        let flat = DoseResponse(behavior: .alcohol, outcome: "Charge", perUnit: -0.01, userSlope: 0, priorSlope: -5,
                                weight: 0.9, nUser: 30, priorDominated: false, contradictsPrior: false,
                                confidence: .solid, curve: [])
        XCTAssertFalse(ForkText.doseResponse(flat, bundle: try italian()).contains("−"))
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
