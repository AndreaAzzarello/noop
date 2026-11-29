import Foundation

// fork-perf: TEMP — which SwiftUI bodies are evaluated while the app is in the background. Remove with the TEMP commit.

/// Counts body evaluations per view name and per hour, only while the app is `.background`. Called from inside a `body`
/// as `let _ = ForkBgBodies.note("Name")`, so it runs exactly when SwiftUI evaluates that body.
///
/// The foreground cost is one read of `LiveUIGate`'s cached state: no `UIApplication` call, no lock, no allocation. On
/// macOS the state never leaves `.active`, so nothing is ever counted.
enum ForkBgBodies {

    /// Names kept per hour; a name past the cap goes to "(other)" so the total stays right.
    static let namesPerHour = 120
    static let keptHours = 7 * 24
    static let persistInterval: TimeInterval = 300
    static let otherName = "(other)"

    @discardableResult
    static func note(_ name: String) -> Bool {
        guard LiveUIGate.current.state == .background else { return true }
        store.add(name, hour: ForkEnergyCounters.bucket(for: Date(), timeZone: .current))
        return true
    }

    // MARK: Pure: report lines

    /// "<day> bg bodies: total=N | 1) Name=n | …": the 20 most evaluated views of the day, then
    /// "<day> bg bodies by hour: 03h=n …". Empty with nothing counted that day.
    static func lines(day: String, hours: [String: [String: Int]], top: Int = 20, label: String = "bg bodies") -> [String] {
        var perName: [String: Int] = [:]
        var perHour: [(hour: String, n: Int)] = []
        for key in hours.keys.sorted() where key.hasPrefix(day) {
            let counts = hours[key] ?? [:]
            for (name, n) in counts { perName[name, default: 0] += n }
            perHour.append((String(key.suffix(2)), counts.values.reduce(0, +)))
        }
        let total = perName.values.reduce(0, +)
        guard total > 0 else { return [] }
        let ranked = perName.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(top)
            .enumerated().map { "\($0 + 1)) \($1.key)=\($1.value)" }.joined(separator: " | ")
        return ["\(day) \(label): total=\(total) | \(ranked)",
                "\(day) \(label) by hour: " + perHour.map { "\($0.hour)h=\($0.n)" }.joined(separator: " ")]
    }

    static func reportLines(day: String) -> [String] { lines(day: day, hours: store.snapshot()) }

    /// Writes the file now (app going to background, report being exported).
    static func flush() { store.persist() }

    // MARK: Store

    final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var hours: [String: [String: Int]] = [:]
        private var loaded = false
        private var dirty = false
        private var lastPersist = Date.distantPast
        private let fileURL: URL?

        init(fileURL: URL?) { self.fileURL = fileURL }

        private func loadLocked() {
            guard !loaded else { return }
            loaded = true
            guard let fileURL, let data = try? Data(contentsOf: fileURL),
                  let decoded = try? JSONDecoder().decode([String: [String: Int]].self, from: data) else { return }
            for (hour, counts) in decoded {
                for (name, n) in counts { hours[hour, default: [:]][name, default: 0] += n }
            }
        }

        func add(_ name: String, hour: String, now: Date = Date()) {
            lock.lock()
            loadLocked()
            var counts = hours[hour] ?? [:]
            let key = counts[name] != nil || counts.count < ForkBgBodies.namesPerHour ? name : ForkBgBodies.otherName
            counts[key, default: 0] += 1
            hours[hour] = counts
            dirty = true
            let due = now.timeIntervalSince(lastPersist) >= ForkBgBodies.persistInterval
            lock.unlock()
            if due { persist(now: now) }
        }

        func snapshot() -> [String: [String: Int]] {
            lock.lock(); defer { lock.unlock() }
            loadLocked()
            return hours
        }

        func reset() {
            lock.lock(); defer { lock.unlock() }
            hours = [:]; loaded = true; dirty = false
        }

        func persist(now: Date = Date()) {
            lock.lock()
            loadLocked()
            for key in hours.keys.sorted().dropLast(ForkBgBodies.keptHours) { hours[key] = nil }
            lastPersist = now
            guard dirty, let fileURL else { lock.unlock(); return }
            let copy = hours
            dirty = false
            lock.unlock()
            if let data = try? JSONEncoder().encode(copy) { try? data.write(to: fileURL, options: .atomic) }
        }
    }

    static let store = Store(fileURL: ForkEnergyCounters.defaultFileURL()?
        .deletingLastPathComponent().appendingPathComponent("bg-bodies.json"))
}
