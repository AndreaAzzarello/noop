import XCTest
import StrandAnalytics
import WhoopStore
@testable import Strand

/// fork: the UI residues round. Italian is read from the `it` bundle, because the suite runs with
/// `-testLanguage en`.
final class ForkPolish8Tests: XCTestCase {

    private func italian() throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    func testEverySportNameHasAnItalianEntry() throws {
        let bundle = try italian()
        // The catalogue plus the names the Apple Health, file and lifting importers write.
        let imported = ["Core training", "Stairs", "Football", "Paddling", "Workout", "Swimming", "Cardio",
                        "Activity", "Strength Training", "Traditional Strength Training",
                        "Functional Strength Training"]
        for name in WorkoutCatalog.all.map(\.name) + imported {
            let found = [nil, "Fork"].contains {
                bundle.localizedString(forKey: name, value: "<missing>", table: $0) != "<missing>"
            }
            XCTAssertTrue(found, name)
        }
        XCTAssertEqual(SportDisplayName.localized("Walking", bundle: bundle), "Camminata")
    }

    @MainActor
    func testWorkoutDateFollowsTheLanguage() {
        let formatter = WorkoutDetailView.dateFormatter(locale: Locale(identifier: "it_IT"))
        formatter.timeZone = TimeZone(identifier: "UTC")
        XCTAssertEqual(formatter.string(from: Date(timeIntervalSince1970: 1_798_416_000)), "lunedì 28 dic 2026")
    }

    func testDecimalsAndDetailWordsInItalian() throws {
        XCTAssertEqual(ForkText.localizedDecimal("18.7", locale: Locale(identifier: "it_IT")), "18,7")
        XCTAssertEqual(ForkText.localizedDecimal("18.7", locale: Locale(identifier: "en_US")), "18.7")
        let bundle = try italian()
        for key in ["strap", "phone", "of 21", "Needs strap HR"] {
            XCTAssertNotEqual(bundle.localizedString(forKey: key, value: "<missing>", table: "Fork"), "<missing>", key)
        }
    }

    func testHrvCaveatIsItalianForEverySource() throws {
        let bundle = try italian()
        for source in [SpotHrvReading.Source.opticalPPG, .chestStrap, .unknown] {
            XCTAssertTrue(ForkText.hrvCaveat(source, bundle: bundle).hasPrefix("Questa è una lettura"), "\(source)")
        }
    }

    func testSportSearchFindsEitherName() throws {
        let bundle = try italian()
        let row = WorkoutRow(startTs: 0, endTs: 60, sport: "Walking", source: "manual", durationS: 60,
                             energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil,
                             zonesJSON: nil, notes: nil, steps: nil)
        for query in ["cammin", "walk"] {
            XCTAssertTrue(WorkoutCatalog.matching(query, bundle: bundle).contains { $0.name == "Walking" }, query)
            XCTAssertTrue(WorkoutFilter(search: query).matches(row, bundle: bundle), query)
        }
    }
}
