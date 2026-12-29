import XCTest
@testable import Strand

/// fork: the widget and residues round. Italian is read from the `it` bundle, because the suite runs with
/// `-testLanguage en`.
final class ForkPolish10Tests: XCTestCase {

    private func source(_ path: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private func italian() throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    /// The fork entry for `key` in Italian.
    private func forkIt(_ key: String) throws -> String {
        try italian().localizedString(forKey: key, value: "<missing>", table: "Fork")
    }

    func testWorkoutPickerIsItalian() throws {
        XCTAssertEqual(try ["Choose a workout", "Search workouts", "Outdoor", "Indoor", "Strength", "Cardio",
                            "Mindfulness"].map(forkIt),
                       ["Scegli un allenamento", "Cerca allenamenti", "All'aperto", "Al chiuso", "Forza", "Cardio",
                        "Consapevolezza"])
        XCTAssertNotEqual(try forkIt("Pick an activity to begin recording heart rate, effort, peak, and average."),
                          "<missing>")
        XCTAssertFalse(try forkIt("Used only if you start a Running workout.").contains("Running"))
    }

    func testEffortAccumulates() throws {
        XCTAssertEqual(try forkIt("EFFORT BUILDING"), "SFORZO IN ACCUMULO")
    }

    func testReferenceRangePlaceholderIsItalian() throws {
        XCTAssertEqual(try forkIt("e.g. 2.0-5.0 (your report's own range)"),
                       "es. 2,0-5,0 (l'intervallo del tuo referto)")
    }

    func testLabValuesFollowTheDecimalSeparator() {
        XCTAssertEqual(LabBookFormat.shown(3.1, key: "ldl", locale: Locale(identifier: "it_IT")), "3,10")
        XCTAssertEqual(LabBookFormat.value(3.1, key: "ldl"), "3.10", "the stored format stays POSIX")
    }

    func testLastLabEntryIsAReading() throws {
        XCTAssertEqual(try forkIt("last taken %@"), "ultima lettura %@")
    }

    func testSettingsDecimalsFollowTheLanguage() throws {
        XCTAssertEqual(ForkText.oneDecimal(1, locale: Locale(identifier: "it_IT")), "1,0")
        let settings = try source("Strand/Screens/SettingsView.swift")
        XCTAssertFalse(settings.contains("String(format: \"%.1f\""), "a \".\" whatever the language")
        XCTAssertFalse(settings.contains("String(format: format, value.wrappedValue)"), "Weight")
        XCTAssertTrue(try forkIt("Counter ticks per step. Leave at 1.0 unless your steps run high. On a WHOOP 5/MG they can run very high (10× or more), so this goes up to 30. Walk a known 1,000 steps and divide NOOP's count by the real count to get your value.").contains("1,0"))
    }

    func testAdvancedSettingsAreItalian() throws {
        for key in ["Recovery, HRV tuning, Test Centre, experimental probes, and backup. Tucked away to keep the everyday screen tidy.",
                    "Tune how NOOP captures and windows your heart-rate-variability reading.",
                    "Saved to %@. Your database is %@, over the %@ NOOP restores without asking — the backup is complete and valid, and restoring it will ask you to confirm once.",
                    "%@ is larger than the %@ NOOP restores without asking. That limit guards against a malicious archive expanding to fill this %@ — a backup you exported yourself is not that. Restoring it needs the space the database will take. You'll be asked to choose the file again."] {
            XCTAssertNotEqual(try forkIt(key), "<missing>", key)
        }
    }

    func testTrendChartOptionsAreItalian() throws {
        XCTAssertEqual(try ["Line", "Bars", "Trend chart style"].map(forkIt),
                       ["Linea", "Barre", "Stile dei grafici degli andamenti"])
        XCTAssertEqual(TrendChartStyle.allCases.map(\.rawValue), ["line", "bar"], "stored values")
    }

    /// The publisher is iOS-only and StrandTests runs on macOS, so this pins the source: a publish before the
    /// repository has loaded would overwrite every score with nil.
    func testWidgetPublishWaitsForTheRepository() throws {
        let publish = try source("StrandiOS/Widgets/WidgetPublish.swift")
        let guardAt = try XCTUnwrap(publish.range(of: "guard model.repo.loaded else { return }"))
        let readAt = try XCTUnwrap(publish.range(of: "Repository.widgetAnchor("))
        XCTAssertLessThan(guardAt.lowerBound, readAt.lowerBound)
        // The resumed re-score can run in the background before the first load: it must load, then publish.
        XCTAssertTrue(try source("Strand/App/AppModel.swift").contains("if !repo.loaded { await repo.refresh() }"))
    }
}
