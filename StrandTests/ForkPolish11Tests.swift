import XCTest
@testable import Strand

/// fork: the Italian residues seen on iPhone. Italian is read from the `it` bundle, because the suite runs with
/// `-testLanguage en`.
final class ForkPolish11Tests: XCTestCase {

    private func source(_ path: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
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
