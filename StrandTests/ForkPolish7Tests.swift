import XCTest
@testable import Strand

/// fork: Italian is read from the `it` bundle, because the suite runs with `-testLanguage en`.
final class ForkPolish7Tests: XCTestCase {

    func testAutomationsStringsAreTranslated() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        let italian = try XCTUnwrap(Bundle(path: path))
        for key in [
            "Suppress auto-nudges overnight (10pm-7am).",
            "Haptics",
            "Choose which in-session cues buzz your wrist during a breathing session, timer, or workout.",
            "Breathing pacer",
            "Buzz each inhale and exhale during a breathing or resonance session.",
            "Interval timer",
            "Buzz on each interval change.",
            "Live Session cues",
            "Coaching buzzes during a live workout session.",
            "Workout start & end",
            "A buzz confirms a workout starting and saving.",
            "Predictive runtime warning",
            "An early \"recharge tonight\" heads-up when the strap has about a day of estimated runtime left, "
                + "at most once per discharge cycle. Turn off to keep only the 15% warning.",
        ] {
            XCTAssertNotEqual(italian.localizedString(forKey: key, value: "<missing>", table: "Fork"), "<missing>", key)
        }
    }
}
