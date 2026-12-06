import Foundation

// fork-perf: TEMP — passive WAL checkpoint probe. Remove with `git revert` of the "perf(counters): book WAL checkpoint resets" commit.

/// Reads the state SQLite keeps in a database's `-wal` header and `-shm` index, to see checkpoints the page counters
/// cannot (`SQLITE_DBSTATUS_CACHE_WRITE` counts pages appended to the WAL, not pages copied back into the main file).
///
/// Measurement only: `open(O_RDONLY)` plus `pread`, no SQLite connection, no `sqlite3_wal_hook` (SQLite implements the
/// autocheckpoint with it, so registering one would change behaviour) and no `PRAGMA wal_checkpoint` (it checkpoints).
enum ForkWalProbe { // fork-perf: TEMP

    /// What one look at a database's files says.
    struct Reading: Equatable {
        /// `-wal` header, offset 12, big-endian: checkpoint sequence, bumped when the WAL restarts after a full checkpoint.
        var sequence: UInt32
        /// `-shm` `WalCkptInfo.nBackfill`: frames of the current WAL already copied into the database file.
        var backfill: UInt32
        /// `-shm` `WalIndexHdr.mxFrame`: frames in the current WAL.
        var maxFrame: UInt32
        var walBytes: Int
        var dbBytes: Int
    }

    /// What a reading adds on top of the previous one.
    struct Delta: Equatable {
        var resets = 0
        var backfillPages = 0
        var dbGrowthBytes = 0
    }

    /// The most restarts one reading pair can honestly span; a larger difference is a rewritten header, not restarts.
    private static let maxResetsPerReading = 1024

    private static let walSequenceOffset: off_t = 12
    private static let shmMaxFrameOffset: off_t = 16
    private static let shmBackfillOffset: off_t = 96

    /// nil when the database has no `-wal` or `-shm` (journal mode not WAL, or not opened yet) or a read fails.
    static func read(databasePath: String) -> Reading? {
        guard let dbBytes = fileSize(databasePath),
              let walBytes = fileSize(databasePath + "-wal"),
              let walHeader = pread4(databasePath + "-wal", at: walSequenceOffset),
              let maxFrame = pread4(databasePath + "-shm", at: shmMaxFrameOffset),
              let backfill = pread4(databasePath + "-shm", at: shmBackfillOffset)
        else { return nil }
        return Reading(sequence: UInt32(bigEndian: walHeader), backfill: backfill.nativeEndian,
                       maxFrame: maxFrame.nativeEndian, walBytes: walBytes, dbBytes: dbBytes)
    }

    /// Resets and backfilled pages between two readings of the same database. A changed sequence closes the previous
    /// cycle (a WAL only restarts once it is fully backfilled, so what that cycle had left is `maxFrame - backfill`) and
    /// opens a new one that has backfilled `current.backfill` so far. Several resets between two readings count as
    /// resets, but only the first cycle's remainder and the last cycle's progress are known. A backfill counter that went
    /// down with the same sequence (the index was rebuilt) is a new baseline and books nothing.
    static func delta(previous: Reading, current: Reading) -> Delta {
        var out = Delta()
        out.dbGrowthBytes = max(0, current.dbBytes - previous.dbBytes)
        if current.sequence != previous.sequence {
            // Signed: a connection holding a stale sequence rewrites a LOWER number, and the unsigned difference booked
            // 4294967295 resets (5 Dec). A changed sequence proves at least one restart; backwards or absurd counts as one.
            let step = Int32(bitPattern: current.sequence &- previous.sequence)
            out.resets = (1...maxResetsPerReading).contains(Int(step)) ? Int(step) : 1
            out.backfillPages = Int(previous.maxFrame &- min(previous.backfill, previous.maxFrame)) + Int(current.backfill)
        } else if current.backfill > previous.backfill {
            out.backfillPages = Int(current.backfill - previous.backfill)
        }
        return out
    }

    /// The `*.sqlite` files directly inside `directory`.
    static func databases(in directory: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".sqlite") }.sorted().map { directory.appendingPathComponent($0).path }
    }

    private static func fileSize(_ path: String) -> Int? {
        var st = stat()
        return stat(path, &st) == 0 ? Int(st.st_size) : nil
    }

    private static func pread4(_ path: String, at offset: off_t) -> UInt32? {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var value: UInt32 = 0
        let n = withUnsafeMutableBytes(of: &value) { pread(fd, $0.baseAddress, 4, offset) }
        return n == 4 ? value : nil
    }
}

private extension UInt32 {
    /// The value as stored: `-shm` is written in the host's byte order, and the probe runs on the same host.
    var nativeEndian: UInt32 { self }
}
