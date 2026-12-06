import Foundation

/// fork: the on-device archive of Dexcom readings behind the workout, night and trend views. One small binary
/// file in Application Support, never in the SQLite store, so a `.noopbak` backup (which copies the whole database)
/// can never carry a health reading to another device.
///
/// File `readings-v1.bin`: an 8-byte header (magic "NGLU", `UInt16` version, 2 bytes padding) and fixed 8-byte
/// little-endian records: `Int32` epoch seconds (UTC), `UInt16` mg/dL, `UInt8` trend index
/// (`DexcomTrend.allCases`), `UInt8` reserved. Sorted and unique by second; on a duplicate the newer copy wins.
///
/// Retention is `retention` (90 days). The file is written atomically with `.complete` protection and flagged
/// as excluded from backups. A corrupt file or an unknown version is read as empty and renamed to `.corrupt`;
/// a read that fails for any other reason leaves the archive "unavailable" and is never written over, so a
/// transient I/O error cannot lose data.
final class DexcomReadingArchive: @unchecked Sendable {

    static let retention: TimeInterval = 90 * 24 * 3600
    static let fileName = "readings-v1.bin"
    static let magic: [UInt8] = Array("NGLU".utf8)
    static let version: UInt16 = 1
    static let headerSize = 8
    static let recordSize = 8

    /// The default location: `Application Support/Dexcom`.
    static func defaultDirectory(_ fm: FileManager = .default) -> URL {
        let base = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        return base.appendingPathComponent("Dexcom", isDirectory: true)
    }

    private let directory: URL
    private let fileManager: FileManager
    private let lock = NSLock()
    private var cache: [GlucoseReading]?
    /// Set by a failed read: the file may hold data we could not see, so nothing is written over it.
    private var unavailable = false

    init(directory: URL = DexcomReadingArchive.defaultDirectory(), fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    // MARK: Reading

    /// Every stored reading, oldest first. Empty when the archive is empty or unavailable.
    func readings() -> [GlucoseReading] {
        lock.lock(); defer { lock.unlock() }
        return loadLocked()
    }

    /// The readings with `from <= date <= to`, oldest first.
    func readings(from: Date, to: Date) -> [GlucoseReading] {
        readings().filter { $0.date >= from && $0.date <= to }
    }

    /// The newest stored reading's time, nil when there is none.
    func newestDate() -> Date? {
        lock.lock(); defer { lock.unlock() }
        return loadLocked().last?.date
    }

    /// False after a read failed for a reason other than a missing or corrupt file.
    var isAvailable: Bool {
        lock.lock(); defer { lock.unlock() }
        _ = loadLocked()
        return !unavailable
    }

    // MARK: Writing

    /// Merges `new` into the archive, prunes past `retention` and writes the file. Returns false when nothing was
    /// written (nothing new, or the archive is unavailable).
    @discardableResult
    func append(_ new: [GlucoseReading], now: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let old = loadLocked()
        guard !unavailable else { return false }
        let merged = Self.merge(old, new, now: now)
        guard merged != old else { return false }
        do {
            try write(merged)
            cache = merged
            return true
        } catch {
            return false
        }
    }

    /// Deletes the file and the in-memory copy (unlinking the account).
    func removeAll() {
        lock.lock(); defer { lock.unlock() }
        try? fileManager.removeItem(at: fileURL)
        try? fileManager.removeItem(at: corruptURL)
        cache = []
        unavailable = false
    }

    // MARK: Pure helpers

    /// Merged by whole epoch second (the newer copy wins), oldest first, only readings inside the retention and
    /// not in the future by more than a day. Out-of-range timestamps are dropped, never clamped.
    static func merge(_ old: [GlucoseReading], _ new: [GlucoseReading], now: Date) -> [GlucoseReading] {
        let cutoff = now.timeIntervalSince1970 - retention
        let ceiling = now.timeIntervalSince1970 + 24 * 3600
        var bySecond: [Int32: GlucoseReading] = [:]
        for r in old + new {
            let t = r.date.timeIntervalSince1970
            guard t >= max(cutoff, 0), t <= min(ceiling, Double(Int32.max)),
                  r.mgdl >= 0, r.mgdl <= Int(UInt16.max) else { continue }
            let second = Int32(t.rounded(.down))
            bySecond[second] = GlucoseReading(date: Date(timeIntervalSince1970: Double(second)), mgdl: r.mgdl, trend: r.trend)
        }
        return bySecond.keys.sorted().compactMap { bySecond[$0] }
    }

    static func encode(_ readings: [GlucoseReading]) -> Data {
        var data = Data(capacity: headerSize + readings.count * recordSize)
        data.append(contentsOf: magic)
        data.append(contentsOf: [UInt8(version & 0xFF), UInt8(version >> 8), 0, 0])
        for r in readings {
            let t = UInt32(bitPattern: Int32(r.date.timeIntervalSince1970))
            let v = UInt16(r.mgdl)
            let trend = UInt8(DexcomTrend.allCases.firstIndex(of: r.trend) ?? 0)
            data.append(contentsOf: [UInt8(t & 0xFF), UInt8((t >> 8) & 0xFF), UInt8((t >> 16) & 0xFF), UInt8(t >> 24),
                                     UInt8(v & 0xFF), UInt8(v >> 8), trend, 0])
        }
        return data
    }

    /// nil for a header that is not ours (wrong magic, unknown version) or a length that is not whole records.
    static func decode(_ data: Data) -> [GlucoseReading]? {
        let bytes = [UInt8](data)
        guard bytes.count >= headerSize, Array(bytes[0..<4]) == magic,
              UInt16(bytes[4]) | UInt16(bytes[5]) << 8 == version,
              (bytes.count - headerSize) % recordSize == 0 else { return nil }
        var out: [GlucoseReading] = []
        out.reserveCapacity((bytes.count - headerSize) / recordSize)
        var i = headerSize
        while i < bytes.count {
            let raw = UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
            let t = Int32(bitPattern: raw)
            let v = Int(UInt16(bytes[i + 4]) | UInt16(bytes[i + 5]) << 8)
            let trend = Int(bytes[i + 6])
            let trendCase = DexcomTrend.allCases.indices.contains(trend) ? DexcomTrend.allCases[trend] : .notComputable
            out.append(GlucoseReading(date: Date(timeIntervalSince1970: Double(t)), mgdl: v, trend: trendCase))
            i += recordSize
        }
        return out
    }

    // MARK: File

    private var corruptURL: URL { fileURL.appendingPathExtension("corrupt") }

    private func loadLocked() -> [GlucoseReading] {
        if let cache { return cache }
        guard fileManager.fileExists(atPath: fileURL.path) else {
            cache = []
            return []
        }
        let data: Data
        do { data = try Data(contentsOf: fileURL) } catch {
            // Unreadable (for example locked by file protection): not the same as empty, and never rewritten.
            unavailable = true
            return []
        }
        if let decoded = Self.decode(data) {
            cache = decoded
            return decoded
        }
        try? fileManager.removeItem(at: corruptURL)
        try? fileManager.moveItem(at: fileURL, to: corruptURL)
        cache = []
        return []
    }

    private func write(_ readings: [GlucoseReading]) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtection)
        #endif
        try Self.encode(readings).write(to: fileURL, options: options)
        var url = fileURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
