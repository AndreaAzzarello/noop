import XCTest
@testable import Strand

final class TodayFeatureStackTests: XCTestCase {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }

    private func date(hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: hour, minute: minute))!
    }

    private func items(detect: Bool = false, include: Bool = true, workout: Bool = false, sleep: Bool = false,
                       today: Bool = true,
                       hour: Int = 8, minute: Int = 0) -> [TodayFeatureStack.Item] {
        TodayFeatureStack.items(showsDetection: detect, includesDetection: include, hasWorkoutOnDay: workout, hasSleepOnDay: sleep,
                                isViewingToday: today, now: date(hour: hour, minute: minute),
                                calendar: calendar)
    }

    func testMorningWithoutWorkoutOpensWithTheFullNightCard() {
        XCTAssertEqual(items(), [.night])
    }

    func testAWorkoutGoesFirstAndTheNightCardDropsBelowIt() {
        XCTAssertEqual(items(workout: true), [.workout, .night])
    }

    func testADetectedWorkoutGoesAboveEverything() {
        XCTAssertEqual(items(detect: true, workout: true), [.detected, .workout, .night])
        XCTAssertEqual(items(detect: true), [.detected, .night])
    }

    func testTheNightCardTurnsCompactAtNoonSharp() {
        XCTAssertEqual(items(hour: 11, minute: 59), [.night])
        XCTAssertEqual(items(hour: 12), [.night])
        XCTAssertEqual(TodayFeatureStack.nightStyle(now: date(hour: 11, minute: 59), calendar: calendar), .full)
        XCTAssertEqual(TodayFeatureStack.nightStyle(now: date(hour: 12), calendar: calendar), .compact)
        XCTAssertEqual(items(workout: true, hour: 21), [.workout, .night])
    }

    func testTheNightItemKeepsItsIdentityAcrossNoon() {
        // The style changes at noon, the item does not: SwiftUI keeps the card that already loaded.
        XCTAssertEqual(items(hour: 11, minute: 59), items(hour: 12))
        XCTAssertEqual(items(workout: true, hour: 11, minute: 59), items(workout: true, hour: 12))
    }

    func testClassicKeepsItsOwnDetectedCard() {
        XCTAssertEqual(items(detect: true, include: false, workout: true), [.workout, .night])
    }

    func testPastDaysShowTheirWorkoutButNeverTheNightCard() {
        XCTAssertEqual(items(workout: true, today: false), [.workout])
        XCTAssertEqual(items(workout: false, today: false), [])
        XCTAssertEqual(items(detect: true, workout: true, today: false), [.detected, .workout])
        XCTAssertEqual(items(detect: true, workout: false, today: false), [.detected])
    }

    func testAPastDayStacksWorkoutThenItsNight() {
        XCTAssertEqual(items(workout: true, sleep: true, today: false), [.workout, .pastNight])
        XCTAssertEqual(items(workout: false, sleep: true, today: false), [.pastNight])
        XCTAssertEqual(items(detect: true, workout: true, sleep: true, today: false), [.detected, .workout, .pastNight])
        XCTAssertEqual(items(workout: true, sleep: false, today: false), [.workout])
    }

    func testTodayIsUnchangedBySleepOnDay() {
        XCTAssertEqual(items(workout: true, sleep: true), [.workout, .night])
        XCTAssertEqual(items(sleep: true, hour: 15), [.night])
    }

    func testDetectionVisibilityIsOneRule() {
        XCTAssertTrue(TodayFeatureStack.showsDetection(enabled: true, handledThisSession: false, hasCandidate: true))
        XCTAssertFalse(TodayFeatureStack.showsDetection(enabled: false, handledThisSession: false, hasCandidate: true))
        XCTAssertFalse(TodayFeatureStack.showsDetection(enabled: true, handledThisSession: true, hasCandidate: true))
        XCTAssertFalse(TodayFeatureStack.showsDetection(enabled: true, handledThisSession: false, hasCandidate: false))
    }

    func testGlucoseIsNotAStackItem() {
        // The card is anchored to a Today section, so the stack is the same with or without a Dexcom account.
        XCTAssertEqual(items(detect: true, workout: true), [.detected, .workout, .night])
    }

    func testGlucoseAnchorFollowsSynthesis() {
        XCTAssertEqual(TodayFeatureStack.glucoseAnchor(visible: TodaySection.defaultOrder), .afterSynthesis)
        // Synthesis moved below Key Metrics: the card is still keyed to Synthesis.
        XCTAssertEqual(TodayFeatureStack.glucoseAnchor(visible: [.hero, .keyMetrics, .synthesis]), .afterSynthesis)
    }

    func testGlucoseAnchorFallsBackWhenSynthesisIsHidden() {
        XCTAssertEqual(TodayFeatureStack.glucoseAnchor(visible: [.hero, .keyMetrics, .workouts]), .beforeKeyMetrics)
        XCTAssertEqual(TodayFeatureStack.glucoseAnchor(visible: [.hero, .workouts]), .afterHero)
        XCTAssertEqual(TodayFeatureStack.glucoseAnchor(visible: [.workouts, .heartRate]), .top)
        XCTAssertEqual(TodayFeatureStack.glucoseAnchor(visible: []), .top)
    }

    func testGlucoseAnchorLeavesSavedOrderUntouched() {
        let raw = "hero,keyMetrics,synthesis"
        let visible = TodayLayoutPrefs.visibleOrder(orderRaw: raw, hiddenRaw: "synthesis")
        XCTAssertEqual(TodayFeatureStack.glucoseAnchor(visible: visible), .beforeKeyMetrics)
        let full = TodayLayoutPrefs.decodeOrder(raw)
        XCTAssertEqual(full.filter { [.hero, .keyMetrics, .synthesis].contains($0) }, [.hero, .keyMetrics, .synthesis])
    }

    func testStackIsUnchangedByDefaults() {
        XCTAssertEqual(
            TodayFeatureStack.items(showsDetection: true, includesDetection: true, hasWorkoutOnDay: true, hasSleepOnDay: false,
                                    isViewingToday: true, now: date(hour: 9), calendar: calendar),
            [.detected, .workout, .night])
    }
}
