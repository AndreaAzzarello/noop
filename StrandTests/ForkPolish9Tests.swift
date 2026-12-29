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

    /// The fork entry for `key` in Italian.
    private func forkIt(_ key: String) throws -> String {
        try italian().localizedString(forKey: key, value: "<missing>", table: "Fork")
    }

    func testChartFooterLowIsTheMinimum() throws {
        XCTAssertEqual(try forkIt("chart.footer.low"), "Minima")
    }

    func testLabBookImportStringsAreItalian() throws {
        XCTAssertEqual(try forkIt("Choose CSV…"), "Scegli CSV…")
        for key in ["Choose a markers CSV file to import", "That file is too large for a markers CSV import.",
                    "No usable rows found. Check the file has date, marker and value columns.", "Choose a signal"] {
            XCTAssertNotEqual(try forkIt(key), "<missing>", key)
        }
    }

    /// StrandTests cannot compile the widget extension, so this reads its sources: a key with no Italian
    /// value would silently render English on the widget (#1715).
    private func assertWidgetKeysAreItalian(_ file: String, at path: StaticString = #filePath) throws {
        let root = URL(fileURLWithPath: "\(path)").deletingLastPathComponent().deletingLastPathComponent()
        let widgets = root.appendingPathComponent("StrandiOSWidgets")
        let source = try String(contentsOf: widgets.appendingPathComponent(file), encoding: .utf8)
        let data = try Data(contentsOf: widgets.appendingPathComponent("ForkWidgets.xcstrings"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(json["strings"] as? [String: [String: Any]])
        // Interpolations and format specifiers both become "%", so the two spellings of a key compare equal.
        func flat(_ key: String) -> String {
            key.replacingOccurrences(of: #"\\\([^)]*\)|%lld|%@"#, with: "%", options: .regularExpression)
        }
        let italian = Set(strings.filter { ($0.value["localizations"] as? [String: Any])?["it"] != nil }.keys.map(flat))
        let call = try NSRegularExpression(
            pattern: #"(?:FL\.s|LocalizedStringResource)\("((?:\\\([^)]*\)|[^"\\])*)""#)
        let keys = call.matches(in: source, range: NSRange(source.startIndex..., in: source))
            .map { String(source[Range($0.range(at: 1), in: source)!]) }
        XCTAssertFalse(keys.isEmpty, file)
        for key in keys { XCTAssertTrue(italian.contains(flat(key)), "\(file): \(key)") }
    }

    func testNoopWidgetStringsAreItalian() throws {
        try assertWidgetKeysAreItalian("NOOPWidget.swift")
    }

    func testLiveActivityStringsAreItalian() throws {
        try assertWidgetKeysAreItalian("NOOPLiveActivity.swift")
    }

    func testCaffeineLabelSaysItWasTaken() throws {
        XCTAssertEqual(try forkIt("Had it"), "Assunta")
    }

    /// The name on screen and the CSV alias table must not drift apart.
    func testEveryItalianMarkerNameImportsOntoItsMarker() throws {
        for def in MarkerCatalog.builtIn {
            let name = try forkIt(def.displayName)
            XCTAssertNotEqual(name, "<missing>", def.displayName)
            let rows = LabMarkerCsvImport.parse(text: "date,marker,value\n2026-01-02,\(name),5").rows
            XCTAssertEqual(rows.map(\.markerKey), [def.key], name)
        }
        let pair = LabMarkerCsvImport.parse(text: "date,marker,value\n2026-01-02,Pressione arteriosa,120/80").rows
        XCTAssertEqual(pair.map(\.markerKey), ["bp_diastolic", "bp_systolic"])
    }

    func testMarkerSearchMatchesBothLanguages() throws {
        let bundle = try italian()
        for query in ["vita", "waist", "Circonferenza"] {
            XCTAssertTrue(ForkText.markerMatches(key: "waist", english: "Waist circumference", query: query,
                                                 bundle: bundle), query)
        }
        XCTAssertFalse(ForkText.markerMatches(key: "waist", english: "Waist circumference", query: "peso",
                                              bundle: bundle))
    }
}
