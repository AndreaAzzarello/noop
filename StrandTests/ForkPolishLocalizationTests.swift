import XCTest
@testable import Strand

/// Pins the Italian entries for text that showed up in English: looked up in the `it` bundle, because the suite
/// runs with `-testLanguage en`.
final class ForkPolishLocalizationTests: XCTestCase {

    private func italian() throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    private func assertTranslated(_ keys: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let bundle = try italian()
        for key in keys {
            XCTAssertNotEqual(bundle.localizedString(forKey: key, value: "<missing>", table: "Fork"), "<missing>",
                              key, file: file, line: line)
        }
    }

    func testEveryCoachChipHasItalian() throws {
        try assertTranslated([
            "How's my recovery trending this week?", "What should today's training look like?",
            "Analyse my sleep", "Why am I run down?",
            "Active recovery only today — what should I do?", "Quality over volume today — plan my session",
            "Green light — how hard can I push today?", "Why is my HRV trending down?",
            "I slept poorly — how do I recover today?", "Have I done enough today, or push more?",
        ] + ["Tell me more about that", "What should I do next?", "How does today compare to this week?",
             "Give me a specific action plan"])
    }

    func testReportedScreensHaveItalian() throws {
        try assertTranslated([
            "Insights", "Body", "Data", "App", "Today's brief",
            "raw on-device stages", "stages approximate (on-device)", "%@ in bed · %@ efficiency · %@",
            "You've effectively met your current sleep need across the last night.",
            "You've effectively met your current sleep need across the last %lld nights.",
            "Route start",
        ])
    }
}
