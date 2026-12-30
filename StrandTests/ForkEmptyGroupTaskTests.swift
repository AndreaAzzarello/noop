import XCTest

/// fork: a `Group` hands `.task` to its children, so while its only child is a false `if let` the load never
/// starts. The cards below are iOS-only and this bundle is macOS, so the check reads their source.
final class ForkEmptyGroupTaskTests: XCTestCase {

    private func assertNoEmptyGroupLoader(_ path: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        let pattern = #"Group \{\s*if let \w+ \{ card\(\w+\) \}\s*\}"#
        XCTAssertNil(source.range(of: pattern, options: .regularExpression),
                     "\(path): the .task hangs off a Group that is empty on first render", file: file, line: line)
    }

    func testLiveActivitiesNoticeIsNotWatchedFromAnEmptyGroup() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Strand/Screens/LiveActivitiesNotice.swift"),
                                encoding: .utf8)
        XCTAssertNil(source.range(of: #"Group \{\s*if !\w+ \{ notice \}\s*\}"#, options: .regularExpression))
    }

    func testRouteCardLoadsFromARealContainer() throws {
        try assertNoEmptyGroupLoader("Strand/Screens/ForkRouteCard.swift")
    }

    func testGlucoseCardsLoadFromARealContainer() throws {
        try assertNoEmptyGroupLoader("Strand/Screens/WorkoutGlucoseSection.swift")
        try assertNoEmptyGroupLoader("Strand/Screens/GlucoseNightCard.swift")
        try assertNoEmptyGroupLoader("Strand/Screens/GlucoseRecoveryTrendCard.swift")
    }
}
