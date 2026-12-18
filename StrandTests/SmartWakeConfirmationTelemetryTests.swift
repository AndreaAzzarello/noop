import XCTest

/// The wake confirmation's diagnostics must only assert what they observe. The path is iOS-only (AlarmKit), so these
/// are source checks: the "alerting" evidence line exists and is keyed per one-shot, and the deadline line no longer
/// claims that the alarm rings.
final class SmartWakeConfirmationTelemetryTests: XCTestCase {

    func testReconcileLogsAlertingKeyedByTheOneShot() throws {
        let source = try Self.source("StrandiOS/System/SmartWakeAlarmScheduler.swift")
        XCTAssertTrue(source.contains("logReconcile(\"early-alerting-\\(prefix)\""))
        XCTAssertTrue(source.contains("reported alerting by AlarmKit (audio cannot be observed)"))
    }

    func testConfirmationLineNamesTheAlarmAndLiveActivities() throws {
        let source = try Self.source("StrandiOS/System/SmartWakeAlarmScheduler.swift")
        XCTAssertTrue(source.contains("confirmation alarm \\(confirmID.uuidString.prefix(8)) scheduled for"))
        XCTAssertTrue(source.contains("live activities \\(liveActivities)"))
    }

    func testDeadlineLineDoesNotClaimTheAlarmRings() throws {
        let source = try Self.source("StrandiOS/System/SmartWakeLiveWiring.swift")
        XCTAssertFalse(source.contains("the confirmation alarm rings"))
        XCTAssertTrue(source.contains("the confirmation alarm is due (AlarmKit alone decides whether it rings)"))
    }

    func testRecheckLinesNameTheLinkTheAlarmAndTheStrap() throws {
        let source = try Self.source("StrandiOS/System/SmartWakeAlarmScheduler.swift")
        XCTAssertTrue(source.contains("wake recheck: link \\(chain.links) \\(id.uuidString.prefix(8)) scheduled for"))
        XCTAssertTrue(source.contains("closed by \\(closer)); \\(strapNote)"))
        XCTAssertTrue(source.contains("wake recheck: ended (\\(reason.rawValue)) after \\(chain.links) link(s)"))
        XCTAssertTrue(source.contains("wake recheck: closure of \\(closedID.prefix(8)) ignored (not the pending confirmation)"))
        XCTAssertTrue(source.contains("wake recheck: not started at the maximum time ("))
    }

    /// A named error rather than `XCTSkip`: a skip is green, so an unreachable file would check nothing.
    private struct SourceNotReachable: Error, CustomStringConvertible {
        let path: String
        var description: String { "source not reachable from \(path)" }
    }

    private static func source(_ relative: String, file: StaticString = #filePath) throws -> String {
        var dir = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
        for _ in 0..<4 {
            let candidate = dir.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return try String(contentsOf: candidate, encoding: .utf8)
            }
            dir = dir.deletingLastPathComponent()
        }
        throw SourceNotReachable(path: "\(file)")
    }
}
