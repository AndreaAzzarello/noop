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

    func testNowLabelStaysInsideTheAlertnessPlotAtBothEnds() {
        XCTAssertTrue(ForkAlertnessCard.nowLabelTrailsLine(now: 0, wake: 0, end: 100))
        XCTAssertFalse(ForkAlertnessCard.nowLabelTrailsLine(now: 100, wake: 0, end: 100))
    }
}
