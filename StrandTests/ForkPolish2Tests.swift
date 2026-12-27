import XCTest
import StrandAnalytics
@testable import Strand

/// fork: the second round of iOS polish. Italian is read from the `it` bundle, because the suite runs with
/// `-testLanguage en`.
@MainActor
final class ForkPolish2Tests: XCTestCase {

    private func italian() throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    private func it(_ key: String) throws -> String {
        try italian().localizedString(forKey: key, value: "<missing>", table: "Fork")
    }

    func testRangeSelectorItalian() throws {
        XCTAssertEqual(try it("W"), "S")
        XCTAssertEqual(try it("ALL"), "Tutto")
    }

    func testSleepNeedMetSentence() throws {
        let b = try italian()
        XCTAssertEqual(ForkText.sleepNeedMet(nights: 1, bundle: b),
                       "Hai di fatto coperto il tuo fabbisogno di sonno attuale nell'ultima notte.")
        XCTAssertEqual(ForkText.sleepNeedMet(nights: 14, bundle: b),
                       "Hai di fatto coperto il tuo fabbisogno di sonno attuale nelle ultime 14 notti.")
    }

    func testCatalogQuestionsAreTranslatedForDisplayOnly() throws {
        let b = try italian()
        for q in JournalCatalogStore.starterQuestions {
            XCTAssertNotEqual(ForkText.journalQuestion(q, bundle: b), q)
        }
        XCTAssertEqual(ForkText.journalQuestion(" did you drink any ALCOHOL?\n", bundle: b), "Hai bevuto alcol?")
        XCTAssertEqual(ForkText.journalQuestion("Cold shower", bundle: b), "Cold shower")
        let custom = JournalCatalogItem(canonical: "Did you read before bed?", displayName: nil, kind: .bool,
                                        group: .other, sortIndex: 0, hidden: false, custom: true)
        XCTAssertEqual(custom.display, custom.canonical)
    }

    func testActivityCostSentence() throws {
        func cost(_ delta: Double, days: Int?) -> ActivityCost {
            ActivityCost(sport: "Run", delta: delta, meanNextMorning: 60, baselineMean: 60 + delta,
                         daysToBaseline: days, n: 9, confidence: .solid)
        }
        let b = try italian()
        XCTAssertEqual(ForkText.activityCost(cost(12, days: 4), bundle: b),
                       "Sessioni come questa di solito ti costano circa 12 punti di Carica la mattina dopo, con un recupero in circa 4 giorni (n=9).")
        XCTAssertTrue(ForkText.activityCost(cost(12, days: 1), bundle: b).contains("in circa 1 giorno (n=9)"))
        XCTAssertEqual(ForkText.activityCost(cost(-1, days: 1), bundle: b),
                       "Sessioni come questa di solito ti fanno guadagnare circa 1 punto di Carica la mattina dopo (n=9).")
        XCTAssertEqual(ForkText.activityCost(cost(0.2, days: nil), bundle: b),
                       "Sessioni come questa cambiano appena la Carica del giorno dopo (n=9).")
    }

    func testRelationshipSentenceForEveryStrengthAndSign() throws {
        let b = try italian()
        for (r, phrase) in [(0.2, "positiva debole"), (-0.4, "negativa moderata"), (0.6, "positiva forte"),
                            (-0.9, "negativa molto forte")] {
            XCTAssertTrue(ForkText.relationship(r: r, n: 30, bundle: b).hasPrefix("Una relazione \(phrase) (r = "))
        }
        XCTAssertTrue(ForkText.relationship(r: 0, n: 30, bundle: b).hasPrefix("Nessuna relazione chiara (r = "))
    }

    func testOneDecimalUsesTheLanguageSeparator() {
        XCTAssertEqual(ForkText.oneDecimal(12.6, locale: Locale(identifier: "it_IT")), "12,6")
    }

    func testCoachGlossaryOnlyInItalian() {
        XCTAssertEqual(ForkCoachLanguage.systemPrompt("base", language: "en"), "base")
        let it = ForkCoachLanguage.systemPrompt("base", language: "it")
        XCTAssertTrue(it.hasPrefix("base\n\n"))
        for name in ["Carica", "Sforzo", "Riposo"] { XCTAssertTrue(it.contains(name)) }
    }

    func testBehaviorEffectSentence() throws {
        let e = BehaviorEffect(behavior: "Did you drink any alcohol?", outcome: "Carica", meanWith: 61, meanWithout: 69,
                               delta: -8, pctChange: -12, nWith: 14, nWithout: 49, cohensD: -0.6, pApprox: 0.01,
                               significant: true)
        let ranked = RankedEffect(behavior: e.behavior, outcome: e.outcome, lag: 1, effect: e, confidence: .solid)
        XCTAssertEqual(ForkText.rankedEffect(ranked, bundle: try italian()),
                       "Nei giorni in cui hai registrato «Hai bevuto alcol?», il valore di Carica è stato più basso: −12% (media 61 contro 69, n=14 contro 49). Si nota la mattina dopo.")
    }

    func testCompareSentencesAgreeInGender() throws {
        let b = try italian()
        let link = ForkText.pairLink(head: "H.", "peso", "carica", r: -0.4, bundle: b)
        XCTAssertEqual(link, "H. Quando peso sale, carica tende a scendere: una relazione negativa moderata.")
        XCTAssertTrue(ForkText.pairHead("A", "B", r: 0.8, n: 20, bundle: b).contains("(relazione positiva molto forte)"))
    }

    func testDoseResponseSentence() throws {
        let r = DoseResponse(behavior: .alcohol, outcome: "Charge", perUnit: -3, userSlope: -3, priorSlope: -4,
                             weight: 0.6, nUser: 12, priorDominated: false, contradictsPrior: false,
                             confidence: .solid, curve: [])
        let text = ForkText.doseResponse(r, bundle: try italian())
        XCTAssertTrue(text.hasPrefix("Per te ogni unità in più tende a cambiare il valore di Carica di −3"))
        XCTAssertTrue(text.hasSuffix("(n=12)."))
    }

    func testNowLabelStaysInsideTheAlertnessPlotAtBothEnds() {
        XCTAssertTrue(ForkAlertnessCard.nowLabelTrailsLine(now: 0, wake: 0, end: 100))
        XCTAssertFalse(ForkAlertnessCard.nowLabelTrailsLine(now: 100, wake: 0, end: 100))
    }
}
