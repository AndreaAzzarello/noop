import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

final class WalAutoCheckpointTests: XCTestCase {
    func testAFileStoreCheckpointsEveryFourThousandPages() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await WhoopStore(path: dir.appendingPathComponent("whoop.sqlite").path)
        let pages = try await store.syncWrite { db in try Int.fetchOne(db, sql: "PRAGMA wal_autocheckpoint") }
        XCTAssertEqual(pages, 4000)
        XCTAssertEqual(WhoopStore.walAutoCheckpointPages, 4000)
    }

    #if canImport(SQLite3)
    func testAnInsertRaisesTheWalPagesWrittenTotal() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await WhoopStore(path: dir.appendingPathComponent("whoop.sqlite").path)
        let before = await store.walPagesWrittenTotal()
        _ = try await store.insert(Streams(hr: [HRSample(ts: 1_700_000_000, bpm: 60)]), deviceId: "d")
        let after = await store.walPagesWrittenTotal()
        XCTAssertGreaterThan(after, before)
    }
    #endif

    // MARK: - Bench: WAL pages per offload-shaped commit (fork-perf: measurement only)

    #if canImport(Darwin) && canImport(SQLite3)
    /// One configuration of the bench: the database page size and the `wal_autocheckpoint` threshold (pages).
    private struct BenchConfig { let pageSize: Int; let autoCheckpoint: Int }

    /// What one configuration measured over the chunk commits (prefill excluded).
    private struct BenchResult {
        let config: BenchConfig
        let commits: Int
        /// Pages the writer appended to the WAL (`SQLITE_DBSTATUS_CACHE_WRITE`), per commit.
        let walPagesPerCommit: Double
        /// WAL bytes per commit: pages times (page size + the 24-byte frame header).
        let walBytesPerCommit: Double
        /// Logical bytes the process wrote per commit (`ri_logical_writes`): WAL plus checkpoint copies.
        let logicalBytesPerCommit: Double
        /// Distinct pages per commit by owning table or index, read from the WAL frames (autocheckpoint off).
        let pagesByObject: [(name: String, perCommit: Double)]
        let dbBytes: Int
    }

    @_silgen_name("proc_pid_rusage")
    private static func procPidRusage(_ pid: Int32, _ flavor: Int32, _ buffer: UnsafeMutableRawPointer) -> Int32

    private static func logicalWriteBytes() -> Int {
        var info = rusage_info_v4()
        let kr = withUnsafeMutablePointer(to: &info) { procPidRusage(getpid(), 4, UnsafeMutableRawPointer($0)) }
        return kr == 0 ? Int(clamping: info.ri_logical_writes) : 0
    }

    /// `seconds` consecutive strap-seconds starting at `start`, shaped like a WHOOP 5 v18 offload chunk: one row per
    /// second in each per-second stream, R-R at about one beat a second, and the aux census row.
    private static func chunk(start: Int, seconds: Int) -> Streams {
        var s = Streams()
        for i in 0..<seconds {
            let ts = start + i
            let wobble = (ts * 7919) % 23
            s.hr.append(HRSample(ts: ts, bpm: 55 + wobble))
            s.rr.append(RRInterval(ts: ts, rrMs: 900 + wobble * 9))
            s.spo2.append(SpO2Sample(ts: ts, red: 40_000 + wobble * 31, ir: 52_000 + wobble * 17))
            s.skinTemp.append(SkinTempSample(ts: ts, raw: 3_300 + wobble, aux1Raw: 330 + wobble, aux2Raw: 329 + wobble))
            s.resp.append(RespSample(ts: ts, raw: 1_200 + wobble * 3))
            s.gravity.append(GravitySample(ts: ts, x: Double(wobble) / 100, y: 0.98, z: -0.05, dynAccel: Double(wobble) / 1000))
            s.steps.append(StepSample(ts: ts, counter: ts / 10, activityClass: 0))
            s.sleepState.append(SleepStateSample(ts: ts, state: 2, rawByte: 0x20))
            s.v18Aux.append(V18AuxSample(ts: ts, recordIndex: ts, rrCount: 1, cardiacFlags: 0, hrQualityFlags: 3,
                                         heartRateAlt: 55 + wobble, rrPacked: 900, cardiacStatus: 1, stepCadence: 0,
                                         statusWord: 0x1234, statusWord1: 0, statusWord2: 0, auxByte82: 0,
                                         opticalBaselineA: 21_000, opticalBaselineB: 20_500, opticalAmpA: 300 + wobble,
                                         opticalAmpB: 280 + wobble, unknownF32Bits: 0x3F80_0000))
        }
        return s
    }

    /// Run `chunks` offload-shaped commits (each with its `strap_trim` cursor, as `Backfiller` commits them) on a fresh
    /// temporary database created with `config`, after a prefill of `prefillSeconds` so the B-trees have real depth.
    /// Then repeat a short run with the autocheckpoint off and attribute every WAL frame to the table or index that owns
    /// its page. Never touches anything but its own temporary directory.
    private func runBench(_ config: BenchConfig, prefillSeconds: Int, chunks: Int, attributedChunks: Int,
                          chunkSeconds: Int = 59) async throws -> BenchResult {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wal-bench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("whoop.sqlite").path
        // The page size must be fixed before the first table exists: create the empty file with it, in WAL mode.
        do {
            let seed = try DatabaseQueue(path: path)
            try await seed.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA page_size = \(config.pageSize)")
                _ = try String.fetchOne(db, sql: "PRAGMA journal_mode = WAL")
            }
            try seed.close()
        }
        let store = try await WhoopStore(path: path)
        let pageSize = try await store.syncWrite { db in try Int.fetchOne(db, sql: "PRAGMA page_size") } ?? 0
        XCTAssertEqual(pageSize, config.pageSize, "the page size took effect")
        try await store.syncWrite { db in try db.execute(sql: "PRAGMA wal_autocheckpoint = \(config.autoCheckpoint)") }

        let device = "bench-device"
        var ts = 1_764_000_000
        var left = prefillSeconds
        while left > 0 {
            let n = min(3_600, left)
            _ = try await store.insert(Self.chunk(start: ts, seconds: n), deviceId: device)
            ts += n; left -= n
        }
        _ = try await store.checkpointWAL()

        // Timed run: production autocheckpoint semantics, so checkpoint copies are in the logical bytes.
        let pages0 = await store.walPagesWrittenTotal()
        let bytes0 = Self.logicalWriteBytes()
        for _ in 0..<chunks {
            _ = try await store.insert(Self.chunk(start: ts, seconds: chunkSeconds), deviceId: device,
                                       cursorName: "strap_trim", cursorValue: ts)
            ts += chunkSeconds
        }
        let pages = await store.walPagesWrittenTotal() - pages0
        let bytes = Self.logicalWriteBytes() - bytes0

        // Attribution run: checkpoint off so the frames stay in the WAL, then map page numbers to their owner.
        _ = try await store.checkpointWAL()
        try await store.syncWrite { db in try db.execute(sql: "PRAGMA wal_autocheckpoint = 0") }
        for _ in 0..<attributedChunks {
            _ = try await store.insert(Self.chunk(start: ts, seconds: chunkSeconds), deviceId: device,
                                       cursorName: "strap_trim", cursorValue: ts)
            ts += chunkSeconds
        }
        let owner: [Int: String] = try await store.syncRead { db in
            var map: [Int: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT name, pageno FROM dbstat") {
                map[row["pageno"]] = row["name"]
            }
            return map
        }
        let wal = try Data(contentsOf: URL(fileURLWithPath: path + "-wal"))
        var counts: [String: Int] = [:]
        var commitPages = Set<Int>()
        var commitsSeen = 0
        let frame = config.pageSize + 24
        var offset = 32
        while offset + frame <= wal.count {
            func be32(_ at: Int) -> Int { wal[at..<(at + 4)].reduce(0) { $0 << 8 | Int($1) } }
            let page = be32(offset)
            let dbSizeAfterCommit = be32(offset + 4)
            commitPages.insert(page)
            if dbSizeAfterCommit != 0 {
                for p in commitPages { counts[owner[p] ?? (p == 1 ? "sqlite_schema (header)" : "free/other"), default: 0] += 1 }
                commitPages = []
                commitsSeen += 1
            }
            offset += frame
        }
        let byObject = counts.map { (name: $0.key, perCommit: Double($0.value) / Double(max(1, commitsSeen))) }
            .sorted { $0.perCommit > $1.perCommit }
        let dbBytes = ((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? nil) ?? 0
        return BenchResult(config: config, commits: chunks,
                           walPagesPerCommit: Double(pages) / Double(chunks),
                           walBytesPerCommit: Double(pages * (config.pageSize + 24)) / Double(chunks),
                           logicalBytesPerCommit: Double(bytes) / Double(chunks),
                           pagesByObject: byObject, dbBytes: dbBytes)
    }

    private func printBench(_ results: [BenchResult]) {
        func kb(_ b: Double) -> String { String(format: "%.1f KB", b / 1024) }
        print("WAL bench: page_size / autocheckpoint | commits | WAL pages/commit | WAL bytes/commit | logical bytes/commit | db file")
        for r in results {
            print(String(format: "WAL bench: %5d / %5d | %d | %.1f | %@ | %@ | %.1f MB", r.config.pageSize,
                         r.config.autoCheckpoint, r.commits, r.walPagesPerCommit, kb(r.walBytesPerCommit),
                         kb(r.logicalBytesPerCommit), Double(r.dbBytes) / 1_048_576))
            for o in r.pagesByObject {
                print(String(format: "WAL bench:   %5d  %-40@ %.2f pages/commit", r.config.pageSize, o.name, o.perCommit))
            }
        }
    }

    /// Measurement, not a gate: prints pages per offload-shaped commit, by table, for page_size 4096 against 1024 and
    /// wal_autocheckpoint 4000 against 16000. The default run is small, to keep `swift test` fast; set
    /// `NOOP_WAL_BENCH=1` for a day-sized run (1,600 chunks after a one-day prefill). The assertions are deliberately
    /// broad: every commit appends pages, a smaller page appends no more bytes than a 4 KB one, and the attribution
    /// found the stream tables.
    func testBenchWalPagesPerOffloadShapedCommit() async throws {
        let full = ProcessInfo.processInfo.environment["NOOP_WAL_BENCH"] == "1"
        let prefill = full ? 86_400 : 3_600
        let chunks = full ? 1_600 : 60
        let attributed = full ? 100 : 20
        var results: [BenchResult] = []
        for config in [BenchConfig(pageSize: 4096, autoCheckpoint: 4000), BenchConfig(pageSize: 1024, autoCheckpoint: 4000),
                       BenchConfig(pageSize: 4096, autoCheckpoint: 16000), BenchConfig(pageSize: 1024, autoCheckpoint: 16000)] {
            results.append(try await runBench(config, prefillSeconds: prefill, chunks: chunks, attributedChunks: attributed))
        }
        printBench(results)
        fflush(stdout)   // keep the table whole: XCTest writes its own lines to the same stream
        for r in results {
            XCTAssertGreaterThan(r.walPagesPerCommit, 1, "a chunk commit appends pages")
            XCTAssertTrue(r.pagesByObject.contains { $0.name == "hrSample" }, "frames attributed to the stream tables")
        }
        XCTAssertLessThanOrEqual(results[1].walBytesPerCommit, results[0].walBytesPerCommit * 1.05,
                                 "1 KB pages append no more WAL bytes than 4 KB pages")
    }
    #endif
}
