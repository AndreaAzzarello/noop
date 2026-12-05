import Foundation

// fork-perf: TEMP — hourly file scan of the app containers. Remove with `git revert` of the "perf(counters): scan the app containers" commit.

/// Which files of the app's own containers change, and how much, by category. Read-only: it walks the folders and reads
/// each file's size and modification date, it opens nothing and writes nothing. Sizes and dates only; a file's content
/// never reaches a counter, and the report names files by their path inside the container.
enum ForkFileScan { // fork-perf: TEMP

    enum Category: String, CaseIterable {
        case db, wal, shm, strapLog, forkPerf, prefs, caches, appGroup, other

        var touchedCounter: ForkEnergyCounters.Counter {
            switch self {
            case .db: return .fsTouchedDbBytes
            case .wal: return .fsTouchedWalBytes
            case .shm: return .fsTouchedShmBytes
            case .strapLog: return .fsTouchedStrapLogBytes
            case .forkPerf: return .fsTouchedForkPerfBytes
            case .prefs: return .fsTouchedPrefsBytes
            case .caches: return .fsTouchedCachesBytes
            case .appGroup: return .fsTouchedAppGroupBytes
            case .other: return .fsTouchedOtherBytes
            }
        }

        var growthCounter: ForkEnergyCounters.Counter {
            switch self {
            case .db: return .fsGrowthDbBytes
            case .wal: return .fsGrowthWalBytes
            case .shm: return .fsGrowthShmBytes
            case .strapLog: return .fsGrowthStrapLogBytes
            case .forkPerf: return .fsGrowthForkPerfBytes
            case .prefs: return .fsGrowthPrefsBytes
            case .caches: return .fsGrowthCachesBytes
            case .appGroup: return .fsGrowthAppGroupBytes
            case .other: return .fsGrowthOtherBytes
            }
        }
    }

    /// A folder to walk, with the short label the report prints before the path inside it.
    struct Root: Equatable, Sendable {
        var label: String
        var url: URL
        var isAppGroup = false
    }

    struct Entry: Equatable {
        var size: Int
        var modified: TimeInterval
    }

    /// What one scan adds on top of the previous one, per category: bytes of the files whose modification date moved (or
    /// that are new) and the net change of the category's total size (only a positive net is booked).
    struct Delta: Equatable {
        var touched: [Category: Int] = [:]
        var growth: [Category: Int] = [:]
    }

    /// First match wins: SQLite sidecars and databases by name, then the strap log and the audit's own folder, preferences,
    /// caches, the App Group container, the rest.
    static func classify(path: String, appGroup: Bool) -> Category {
        if path.hasSuffix("-wal") { return .wal }
        if path.hasSuffix("-shm") { return .shm }
        if path.hasSuffix(".sqlite") || path.hasSuffix(".sqlite3") || path.hasSuffix(".db") { return .db }
        if path.contains("/strap-log/") { return .strapLog }
        if path.contains("/ForkPerf/") { return .forkPerf }
        if path.contains("/Library/Preferences/") || path.hasSuffix(".plist") { return .prefs }
        if path.contains("/Library/Caches/") { return .caches }
        if appGroup { return .appGroup }
        return .other
    }

    /// Every regular file under `roots` (symbolic links are not followed), keyed by path. A path under two roots counts once.
    static func scan(roots: [Root]) -> [String: (entry: Entry, category: Category)] {
        var out: [String: (entry: Entry, category: Category)] = [:]
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        for root in roots {
            guard let walker = FileManager.default.enumerator(at: root.url, includingPropertiesForKeys: keys,
                                                              options: [.skipsPackageDescendants]) else { continue }
            for case let url as URL in walker {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                let path = url.path
                if out[path] != nil { continue }
                out[path] = (Entry(size: values.fileSize ?? 0, modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0),
                             classify(path: path, appGroup: root.isAppGroup))
            }
        }
        return out
    }

    static func delta(previous: [String: (entry: Entry, category: Category)],
                      current: [String: (entry: Entry, category: Category)]) -> Delta {
        var out = Delta()
        var net: [Category: Int] = [:]
        for (path, now) in current {
            net[now.category, default: 0] += now.entry.size
            if let before = previous[path] {
                net[before.category, default: 0] -= before.entry.size
                if now.entry.modified > before.entry.modified { out.touched[now.category, default: 0] += now.entry.size }
            } else {
                out.touched[now.category, default: 0] += now.entry.size
            }
        }
        for (path, before) in previous where current[path] == nil { net[before.category, default: 0] -= before.entry.size }
        for (category, bytes) in net where bytes > 0 { out.growth[category] = bytes }
        return out
    }

    /// The `limit` largest files modified in the last `window` seconds, as report lines (`size  modified  label/path`).
    /// Computed when the report is exported; nothing is stored.
    static func recentLines(roots: [Root], now: Date, window: TimeInterval = 24 * 3600, limit: Int = 15) -> [String] {
        var rows: [(size: Int, modified: Date, name: String)] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        for root in roots {
            guard let walker = FileManager.default.enumerator(at: root.url, includingPropertiesForKeys: keys,
                                                              options: [.skipsPackageDescendants]) else { continue }
            let base = root.url.resolvingSymlinksInPath().path
            for case let url as URL in walker {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                      let modified = values.contentModificationDate, now.timeIntervalSince(modified) <= window
                else { continue }
                let full = url.resolvingSymlinksInPath().path
                let rest = full.hasPrefix(base) ? String(full.dropFirst(base.count)) : full
                rows.append((values.fileSize ?? 0, modified, root.label + rest))
            }
        }
        guard !rows.isEmpty else { return [] }
        let stamp = ISO8601DateFormatter()
        var lines = ["— recently modified files (last \(Int(window / 3600)) h, largest \(limit)) —"]
        for row in rows.sorted(by: { ($0.size, $1.name) > ($1.size, $0.name) }).prefix(limit) {
            lines.append("\(row.size) bytes  \(stamp.string(from: row.modified))  \(row.name)")
        }
        return lines
    }
}
