import XCTest
import Foundation
import GRDB
@testable import WhoopStore

/// fork-perf: `DeviceRegistryChangeCounter.ownerEpoch` is the witness a reader uses to reuse a day's resolved owner. It
/// must move on every registry write except the ones declared owner-neutral, so these tests pin the full list of
/// writers, and fail when a writer is added without being classified.
final class DeviceRegistryOwnerEpochTests: XCTestCase {
    /// Every registry writer, and whether it must move the owner epoch. Add a new writer HERE, deliberately.
    private static let writers: [String: Bool] = [
        "add": true, "setActive": true, "archive": true, "remove": true,
        "deleteAllData": true, "adoptSerialIdentity": true, "setDayOwner": true,
        "rename": false, "setModel": false, "touchLastSeen": false, "setPeripheralId": false,
    ]

    private func makeStore() throws -> DeviceRegistryStore {
        let dbq = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(dbq)
        return DeviceRegistryStore(dbQueue: dbq)
    }

    private func device(_ id: String) -> PairedDevice {
        PairedDevice(id: id, brand: "WHOOP", model: "WHOOP 4.0", sourceKind: .liveBLE, capabilities: [.hr],
                     status: .paired, addedAt: 100, lastSeenAt: 100)
    }

    /// The registry source, read through this file's location (the test runs from a checkout).
    private func registrySource() throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/WhoopStore/DeviceRegistryStore.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testEveryWriteGoesThroughWriteTrackedAndEveryWriterIsClassified() throws {
        let lines = try registrySource().components(separatedBy: "\n")
        var current = ""
        var found: [String: Bool] = [:]
        var rawWrites = 0
        for line in lines {
            if let r = line.range(of: #"func ([A-Za-z0-9_]+)"#, options: .regularExpression) {
                current = String(line[r].dropFirst(5))
            }
            if line.contains("dbQueue.write") { rawWrites += 1 }
            if line.contains("writeTracked") && !line.contains("func writeTracked") && !line.contains("`writeTracked`") && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                found[current] = !line.contains("affectsOwner: false")
            }
        }
        XCTAssertEqual(rawWrites, 1, "a registry write that bypasses writeTracked moves neither counter")
        XCTAssertEqual(found, Self.writers, "classify every registry writer in DeviceRegistryOwnerEpochTests.writers")
    }

    func testEachWriterMovesOrLeavesTheOwnerEpochAsClassified() throws {
        let store = try makeStore()
        try store.add(device("a")); try store.add(device("b"))
        func check(_ name: String, _ body: () throws -> Void) rethrows {
            let owner = DeviceRegistryChangeCounter.ownerEpoch, all = DeviceRegistryChangeCounter.current
            try body()
            XCTAssertGreaterThan(DeviceRegistryChangeCounter.current, all, "\(name) must still move the general counter")
            XCTAssertEqual(DeviceRegistryChangeCounter.ownerEpoch > owner, Self.writers[name], name)
        }
        try check("add") { try store.add(device("c")) }
        try check("setActive") { try store.setActive("a") }
        try check("archive") { try store.archive("b") }
        try check("setDayOwner") { try store.setDayOwner(day: "2026-12-01", deviceId: "a", locked: true) }
        try check("deleteAllData") { try store.deleteAllData(deviceId: "b") }
        try check("rename") { try store.rename("a", nickname: "Wrist") }
        try check("setModel") { try store.setModel("a", model: "WHOOP 5.0") }
        try check("touchLastSeen") { try store.touchLastSeen("a", at: 999) }
        try check("setPeripheralId") { try store.setPeripheralId("a", peripheralId: "uuid") }
        try check("adoptSerialIdentity") { _ = try store.adoptSerialIdentity(from: "a", to: "a-serial") }
        try check("remove") { try store.remove("c") }
        let before = DeviceRegistryChangeCounter.ownerEpoch
        _ = try store.all(); _ = try store.activeDeviceId(); _ = try store.dayOwner("2026-12-01")
        XCTAssertEqual(DeviceRegistryChangeCounter.ownerEpoch, before, "reads never move it")
    }
}
