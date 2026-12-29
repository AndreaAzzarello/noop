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
