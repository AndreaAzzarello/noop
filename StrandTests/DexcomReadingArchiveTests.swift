import XCTest
@testable import Strand

final class DexcomReadingArchiveTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private var dir: URL!

    override func setUp() {
        super.setUp()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("DexcomArchiveTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func reading(_ secondsAgo: Double, _ mgdl: Int, _ trend: DexcomTrend = .flat) -> GlucoseReading {
        GlucoseReading(date: now.addingTimeInterval(-secondsAgo), mgdl: mgdl, trend: trend)
    }

    func testRoundTripSurvivesANewInstance() {
        let a = DexcomReadingArchive(directory: dir)
        let rows = [reading(900, 100, .singleUp), reading(600, 110, .flat), reading(300, 40, .doubleDown)]
        XCTAssertTrue(a.append(rows, now: now))
        let b = DexcomReadingArchive(directory: dir)
        XCTAssertEqual(b.readings(), rows)
        XCTAssertEqual(b.newestDate(), rows.last?.date)
    }

    func testFileLayoutIsEightByteHeaderAndEightByteRecords() throws {
        let a = DexcomReadingArchive(directory: dir)
        a.append([reading(300, 123, .flat)], now: now)
        let data = try Data(contentsOf: a.fileURL)
        XCTAssertEqual(data.count, 16)
        XCTAssertEqual(Array(data.prefix(4)), Array("NGLU".utf8))
        XCTAssertEqual(data[4], 1)
        XCTAssertEqual(data[12], 123)
        XCTAssertEqual(data[14], UInt8(DexcomTrend.allCases.firstIndex(of: .flat)!))
    }

    func testDuplicateSecondKeepsTheNewerCopy() {
        let a = DexcomReadingArchive(directory: dir)
        a.append([reading(300, 100)], now: now)
        a.append([reading(300, 105, .singleUp)], now: now)
        XCTAssertEqual(a.readings().map(\.mgdl), [105])
        XCTAssertEqual(a.readings().first?.trend, .singleUp)
    }

    func testRetentionDropsReadingsOlderThanNinetyDays() {
        let a = DexcomReadingArchive(directory: dir)
        let day = 24.0 * 3600
        a.append([reading(91 * day, 90), reading(89 * day, 95), reading(60, 100)], now: now)
        XCTAssertEqual(a.readings().map(\.mgdl), [95, 100])
    }

    func testNegativeAndFarFutureTimestampsAreDropped() {
        let a = DexcomReadingArchive(directory: dir)
        let negative = GlucoseReading(date: Date(timeIntervalSince1970: -50), mgdl: 100, trend: .flat)
        a.append([negative, reading(-3 * 86400, 120), reading(60, 130)], now: now)
        XCTAssertEqual(a.readings().map(\.mgdl), [130])
    }

    func testNothingNewWritesNothing() {
        let a = DexcomReadingArchive(directory: dir)
        XCTAssertTrue(a.append([reading(300, 100)], now: now))
        XCTAssertFalse(a.append([reading(300, 100)], now: now))
        XCTAssertFalse(a.append([], now: now))
    }

    func testRemoveAllDeletesTheFileAndTheCache() {
        let a = DexcomReadingArchive(directory: dir)
        a.append([reading(300, 100)], now: now)
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.fileURL.path))
        a.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.fileURL.path))
        XCTAssertTrue(a.readings().isEmpty)
        XCTAssertTrue(DexcomReadingArchive(directory: dir).readings().isEmpty)
    }

    func testCorruptFileReadsAsEmptyAndIsRenamed() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(DexcomReadingArchive.fileName)
        try Data("not an archive".utf8).write(to: url)
        let a = DexcomReadingArchive(directory: dir)
        XCTAssertTrue(a.readings().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathExtension("corrupt").path))
        XCTAssertTrue(a.append([reading(60, 100)], now: now), "an archive reset by corruption can be written again")
    }

    func testUnknownVersionReadsAsEmpty() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var data = DexcomReadingArchive.encode([reading(60, 100)])
        data[4] = 9
        try data.write(to: dir.appendingPathComponent(DexcomReadingArchive.fileName))
        XCTAssertTrue(DexcomReadingArchive(directory: dir).readings().isEmpty)
    }

    func testTruncatedRecordIsCorrupt() {
        var data = DexcomReadingArchive.encode([reading(60, 100)])
        data.removeLast()
        XCTAssertNil(DexcomReadingArchive.decode(data))
    }

    func testFileIsExcludedFromBackup() throws {
        let a = DexcomReadingArchive(directory: dir)
        a.append([reading(60, 100)], now: now)
        let values = try a.fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testReadingsInRangeIsInclusive() {
        let a = DexcomReadingArchive(directory: dir)
        a.append([reading(900, 1), reading(600, 2), reading(300, 3)], now: now)
        let got = a.readings(from: now.addingTimeInterval(-900), to: now.addingTimeInterval(-600))
        XCTAssertEqual(got.map(\.mgdl), [1, 2])
    }
}
