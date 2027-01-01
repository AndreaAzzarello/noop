import XCTest
@testable import Strand

/// fork: the Italian residues seen on iPhone. Italian is read from the `it` bundle, because the suite runs with
/// `-testLanguage en`.
final class ForkPolish11Tests: XCTestCase {

    private func source(_ path: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The glucose views are iOS only and this suite runs on macOS, so their sources are read.
    func testGlucoseTimesUseTheAppClock() throws {
        for name in ["GlucoseNightCard", "GlucoseChart", "GlucoseTodayCard", "WorkoutGlucoseSection"] {
            let text = try source("Strand/Screens/\(name).swift")
            XCTAssertTrue(text.contains("AppClock.hourMinute("), name)
            XCTAssertFalse(text.contains("time: .shortened"), name)
        }
    }

    func testLastWorkoutsCountIsPlural() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        let italian = try XCTUnwrap(Bundle(path: path))
        let shown = [0, 1, 2].map { n in
            String(localized: "\(n) workouts", table: "Fork", bundle: italian, locale: Locale(identifier: "it"))
        }
        XCTAssertEqual(shown, ["0 allenamenti", "1 allenamento", "2 allenamenti"])
        XCTAssertFalse(try source("Strand/Liquid/LiquidTodayView.swift").contains("workouts.count) total"))
    }

    func testTodayDecimalsFollowTheLanguage() throws {
        let italy = Locale(identifier: "it_IT"), us = Locale(identifier: "en_US")
        let weight = UnitFormatter.massFromKilograms(77, system: .metric)
        let skin = TodayView.skinTempCardValue(33.5, fahrenheit: false)
        XCTAssertEqual(ForkText.localizedDecimal(weight, locale: italy), "77,0 kg")
        XCTAssertEqual(ForkText.localizedDecimal(skin, locale: italy), "33,5 °C")
        XCTAssertEqual(ForkText.localizedDecimal(weight, locale: us), "77.0 kg")
        XCTAssertEqual(ForkText.localizedDecimal(skin, locale: us), "33.5 °C")

        for path in ["Strand/Liquid/LiquidTodayView.swift", "Strand/Screens/TodayView.swift"] {
            for line in try source(path).split(separator: "\n")
            where line.contains("UnitFormatter.massFromKilograms(")
                || line.contains("HydrationGoal.cardValueString(totalML:")
                || (line.contains("skinTempCardValue(reading:") && !line.contains("static func")) {
                XCTAssertTrue(line.contains("ForkText.localizedDecimal("), "\(path): \(line)")
            }
        }
    }
}
