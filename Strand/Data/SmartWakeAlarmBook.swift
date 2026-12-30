import Foundation

// fork: the list of Smart Wake alarms. Pure Foundation (no AlarmKit, no UI), so it compiles for macOS and iOS and is
// covered by `StrandTests`. Rule of the model: at most ONE enabled alarm per weekday. That makes the list compile to a
// weekday -> alarm map, which is exactly the shape the AlarmKit scheduler already works in (two slots per weekday).

/// One Smart Wake alarm, the way the Clock app shows one: a time, the weekdays it repeats on, a label.
struct SmartWakeAlarm: Codable, Equatable, Identifiable {
    static let windowChoices = [15, 20, 30, 45, 60]
    static let defaultWindowMinutes = 30
    static let maximumLabelLength = 32

    var id: UUID
    /// Optional name ("Work"). Trimmed, at most `maximumLabelLength` characters; empty means none.
    var label: String
    var isEnabled: Bool
    /// Latest wake time, minutes since local midnight.
    var wakeMinutes: Int
    /// Per-weekday times that replace `wakeMinutes`. Only weekdays in `weekdays` count. Kept so the migration from the
    /// single schedule (which had per-day overrides) loses nothing.
    var dayOverrides: [Int: Int]
    /// Calendar weekdays (1 = Sunday ... 7 = Saturday). Never empty in a valid alarm: upstream's "empty = every day"
    /// is spelled out as 1...7 here.
    var weekdays: Set<Int>
    /// Early-wake window before the latest time: 15, 20, 30, 45 or 60.
    var windowMinutes: Int
    /// "Insistent strap alarm" for this alarm: the strap vibrates again every 5 minutes until a double tap.
    var insistent: Bool
    /// Tie-break when stored data disagrees with itself (two enabled alarms on one day): the older one wins.
    var createdAt: Date

    init(id: UUID = UUID(), label: String = "", isEnabled: Bool = true, wakeMinutes: Int = 7 * 60,
         dayOverrides: [Int: Int] = [:], weekdays: Set<Int> = Set(1...7),
         windowMinutes: Int = SmartWakeAlarm.defaultWindowMinutes, insistent: Bool = false,
         createdAt: Date = Date()) {
        self.id = id
        self.label = label
        self.isEnabled = isEnabled
        self.wakeMinutes = wakeMinutes
        self.dayOverrides = dayOverrides
        self.weekdays = weekdays
        self.windowMinutes = windowMinutes
        self.insistent = insistent
        self.createdAt = createdAt
        self = sanitized()
    }

    /// The wake time on `weekday`, or nil when the alarm does not repeat on it.
    func minutes(onWeekday weekday: Int) -> Int? {
        guard weekdays.contains(weekday) else { return nil }
        return dayOverrides[weekday] ?? wakeMinutes
    }

    /// The same alarm with every field forced into its valid range.
    func sanitized() -> SmartWakeAlarm {
        var copy = self
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.label = String(trimmed.prefix(Self.maximumLabelLength))
        copy.wakeMinutes = min(max(wakeMinutes, 0), 24 * 60 - 1)
        copy.weekdays = Set(weekdays.filter { (1...7).contains($0) })
        copy.dayOverrides = dayOverrides.filter {
            copy.weekdays.contains($0.key) && (0..<24 * 60).contains($0.value)
        }
        if !Self.windowChoices.contains(windowMinutes) { copy.windowMinutes = Self.defaultWindowMinutes }
        // Whole seconds, so encode -> decode returns the identical value and the stored bytes never drift.
        copy.createdAt = Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded(.down))
        return copy
    }

    // Overrides are written with string keys and weekdays sorted, so the same alarm always encodes to the same bytes
    // (a `Set` encodes in hash order, which differs between instances; that would defeat `setIfChanged`).
    private enum CodingKeys: String, CodingKey {
        case id, label, isEnabled, wakeMinutes, dayOverrides, weekdays, windowMinutes, insistent, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawOverrides = try c.decodeIfPresent([String: Int].self, forKey: .dayOverrides) ?? [:]
        var overrides: [Int: Int] = [:]
        for (key, value) in rawOverrides { if let day = Int(key) { overrides[day] = value } }
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            label: try c.decodeIfPresent(String.self, forKey: .label) ?? "",
            isEnabled: try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true,
            wakeMinutes: try c.decode(Int.self, forKey: .wakeMinutes),
            dayOverrides: overrides,
            weekdays: Set(try c.decode([Int].self, forKey: .weekdays)),
            windowMinutes: try c.decodeIfPresent(Int.self, forKey: .windowMinutes) ?? Self.defaultWindowMinutes,
            insistent: try c.decodeIfPresent(Bool.self, forKey: .insistent) ?? false,
            createdAt: try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encode(wakeMinutes, forKey: .wakeMinutes)
        try c.encode(Dictionary(uniqueKeysWithValues: dayOverrides.map { (String($0.key), $0.value) }), forKey: .dayOverrides)
        try c.encode(weekdays.sorted(), forKey: .weekdays)
        try c.encode(windowMinutes, forKey: .windowMinutes)
        try c.encode(insistent, forKey: .insistent)
        try c.encode(createdAt, forKey: .createdAt)
    }
}

/// What one weekday resolves to once the list is compiled.
struct SmartWakeEffectiveDay: Equatable {
    let alarmID: UUID
    let label: String
    let minutes: Int
    let windowMinutes: Int
    let insistent: Bool
}

/// The ordered list of alarms, versioned for storage.
struct SmartWakeAlarmBook: Codable, Equatable {
    static let currentVersion = 1

    var version: Int
    var alarms: [SmartWakeAlarm]

    init(version: Int = SmartWakeAlarmBook.currentVersion, alarms: [SmartWakeAlarm] = []) {
        self.version = version
        self.alarms = alarms
    }

    var enabledAlarms: [SmartWakeAlarm] { alarms.filter(\.isEnabled) }

    /// Oldest first, so a conflict in stored data always resolves the same way.
    private var enabledByAge: [SmartWakeAlarm] {
        enabledAlarms.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    /// weekday -> the alarm that rings on it. Only enabled alarms count. If stored data puts two enabled alarms on
    /// one weekday (the UI never does), the older one wins and `doubleBookedDays` reports the day.
    func effectiveDays() -> [Int: SmartWakeEffectiveDay] {
        var days: [Int: SmartWakeEffectiveDay] = [:]
        for alarm in enabledByAge {
            for weekday in alarm.weekdays.sorted() where days[weekday] == nil {
                days[weekday] = SmartWakeEffectiveDay(
                    alarmID: alarm.id, label: alarm.label, minutes: alarm.minutes(onWeekday: weekday) ?? alarm.wakeMinutes,
                    windowMinutes: alarm.windowMinutes, insistent: alarm.insistent)
            }
        }
        return days
    }

    /// Weekdays claimed by more than one enabled alarm. Empty unless stored data is inconsistent.
    func doubleBookedDays() -> Set<Int> {
        var seen = Set<Int>()
        var twice = Set<Int>()
        for alarm in enabledAlarms {
            for weekday in alarm.weekdays { if !seen.insert(weekday).inserted { twice.insert(weekday) } }
        }
        return twice
    }

    /// True when at least one alarm is enabled and has a weekday.
    var hasActiveAlarm: Bool { enabledAlarms.contains { !$0.weekdays.isEmpty } }

    // MARK: Changes (all pure: they return the new book)

    enum Change: Equatable {
        /// The change is valid; this is the resulting book.
        case applied(SmartWakeAlarmBook)
        /// Enabling the alarm would put two alarms on the same weekday. Nothing was changed.
        case conflicts([SmartWakeAlarmOverlap.Conflict])
        /// The alarm has no weekday. Nothing was changed.
        case needsWeekday
        /// fork: a NEW alarm would be the sixth. Nothing was changed.
        case limitReached
    }

    /// fork: the most alarms the list takes. A list that already holds more (stored earlier) keeps them; only adding is refused.
    static let maxAlarms = 5

    /// fork: whether one more alarm may be added.
    var canAdd: Bool { alarms.count < Self.maxAlarms }

    /// Inserts or replaces `alarm` (matched by id). Refuses, changing nothing, when the alarm is enabled and shares a
    /// weekday with another enabled alarm. The caller shows the conflicts and may call `forcing`.
    func saving(_ alarm: SmartWakeAlarm) -> Change {
        let clean = alarm.sanitized()
        guard !clean.weekdays.isEmpty else { return .needsWeekday }
        if !alarms.contains(where: { $0.id == clean.id }), !canAdd { return .limitReached }   // fork
        if clean.isEnabled {
            let conflicts = SmartWakeAlarmOverlap.conflicts(activating: clean, in: alarms)
            if !conflicts.isEmpty { return .conflicts(conflicts) }
        }
        return .applied(upserting(clean))
    }

    /// Like `saving`, but first switches off every alarm that overlaps. Only ever called after the user chose to.
    func forcing(_ alarm: SmartWakeAlarm) -> SmartWakeAlarmBook {
        let clean = alarm.sanitized()
        guard clean.isEnabled else { return upserting(clean) }
        let losing = Set(SmartWakeAlarmOverlap.conflicts(activating: clean, in: alarms).map(\.alarmID))
        var next = self
        for index in next.alarms.indices where losing.contains(next.alarms[index].id) { next.alarms[index].isEnabled = false }
        return next.upserting(clean)
    }

    func deleting(id: UUID) -> SmartWakeAlarmBook {
        var next = self
        next.alarms.removeAll { $0.id == id }
        return next
    }

    private func upserting(_ alarm: SmartWakeAlarm) -> SmartWakeAlarmBook {
        var next = self
        if let index = next.alarms.firstIndex(where: { $0.id == alarm.id }) {
            next.alarms[index] = alarm
        } else {
            next.alarms.append(alarm)
        }
        return next
    }
}

/// The "one alarm per weekday" rule.
enum SmartWakeAlarmOverlap {
    struct Conflict: Equatable {
        let alarmID: UUID
        let label: String
        /// The weekdays both alarms want.
        let days: Set<Int>
    }

    /// The other ENABLED alarms that share a weekday with `alarm`, oldest first. Disabled alarms and `alarm` itself are
    /// never conflicts. Pure.
    static func conflicts(activating alarm: SmartWakeAlarm, in alarms: [SmartWakeAlarm]) -> [Conflict] {
        alarms
            .filter { $0.id != alarm.id && $0.isEnabled }
            .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
            .compactMap { other in
                let shared = other.weekdays.intersection(alarm.weekdays)
                return shared.isEmpty ? nil : Conflict(alarmID: other.id, label: other.label, days: shared)
            }
    }
}

/// First launch with the list: the current single schedule becomes the first alarm.
enum SmartWakeAlarmMigration {
    /// The upstream values the first alarm was made from, kept so the app can tell later whether mirroring the list
    /// back changed them.
    struct UpstreamSnapshot: Codable, Equatable {
        var minutes: Int
        var weekdays: [Int]
        var overrides: [String: Int]

        init(minutes: Int, weekdays: Set<Int>, overrides: [Int: Int]) {
            self.minutes = minutes
            self.weekdays = weekdays.filter { (1...7).contains($0) }.sorted()
            self.overrides = Dictionary(uniqueKeysWithValues: overrides.map { (String($0.key), $0.value) })
        }
    }

    /// One enabled alarm with the same days, per-day times, window and insistence as the current configuration.
    /// An empty weekday set (upstream: every day) becomes 1...7. Overrides of days the alarm does not repeat on are
    /// not part of the alarm (they stay in the upstream store, where the evening reminder reads them).
    static func make(minutes: Int, weekdays: Set<Int>, overrides: [Int: Int], windowMinutes: Int, insistent: Bool,
                     isEnabled: Bool = true, id: UUID = UUID(), now: Date = Date()) -> SmartWakeAlarmBook {
        let valid = Set(weekdays.filter { (1...7).contains($0) })
        let days = (weekdays.isEmpty || valid.isEmpty) ? Set(1...7) : valid
        let alarm = SmartWakeAlarm(id: id, label: "", isEnabled: isEnabled, wakeMinutes: minutes, dayOverrides: overrides,
                                   weekdays: days, windowMinutes: windowMinutes, insistent: insistent, createdAt: now)
        return SmartWakeAlarmBook(alarms: [alarm])
    }
}

/// Storage of the book in UserDefaults. A blob that cannot be read is kept under a second key (never silently
/// replaced) and the caller migrates again from the upstream settings.
///
/// Every byte that goes in comes from `encoder()` and every byte that comes out goes through `decoder()`, so the two
/// can never disagree about the date format or the key order (a stored blob must round-trip to the same bytes, or
/// `setIfChanged` would rewrite it on every save).
enum SmartWakeAlarmBookStorage {
    static let key = "smartWake.alarms.v1"
    static let corruptKey = "smartWake.alarms.v1.corrupt"
    static let preMigrationKey = "smartWake.alarms.preMigrationUpstream"

    enum Loaded: Equatable {
        case absent
        case book(SmartWakeAlarmBook)
        /// Unreadable or from a newer version. The raw bytes were preserved under `corruptKey`.
        case unreadable
    }

    /// The one encoder: sorted keys (deterministic bytes) and dates as seconds since 1970.
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    /// The one decoder: the exact inverse of `encoder()`.
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    static func encode(_ book: SmartWakeAlarmBook) -> Data? {
        try? encoder().encode(book)
    }

    static func decode(_ data: Data) -> SmartWakeAlarmBook? {
        guard let book = try? decoder().decode(SmartWakeAlarmBook.self, from: data),
              book.version == SmartWakeAlarmBook.currentVersion else { return nil }
        return SmartWakeAlarmBook(version: book.version, alarms: book.alarms.map { $0.sanitized() })
    }

    /// Reads the stored list and changes nothing, not even for a blob that cannot be read. For callers on a hot or
    /// byte-for-byte-sensitive path (the strap alarm re-arm).
    static func peek(defaults: UserDefaults = .standard) -> Loaded {
        guard let data = defaults.data(forKey: key) else { return .absent }
        return decode(data).map(Loaded.book) ?? .unreadable
    }

    /// Like `peek`, but a blob that cannot be read is moved to `corruptKey` first, so it is kept and the key is free for
    /// a fresh migration.
    static func load(defaults: UserDefaults = .standard) -> Loaded {
        let loaded = peek(defaults: defaults)
        if loaded == .unreadable, let data = defaults.data(forKey: key) {
            defaults.set(data, forKey: corruptKey)
            defaults.removeObject(forKey: key)
        }
        return loaded
    }

    /// Writes only when the encoded bytes differ. Returns whether it wrote.
    @discardableResult
    static func save(_ book: SmartWakeAlarmBook, defaults: UserDefaults = .standard) -> Bool {
        guard let data = encode(book) else { return false }
        return defaults.setIfChanged(data, forKey: key)
    }

    static func saveSnapshot(_ snapshot: SmartWakeAlarmMigration.UpstreamSnapshot, defaults: UserDefaults = .standard) {
        // Same rule as the book: sorted keys, so the same snapshot is the same bytes.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(snapshot) { defaults.setIfChanged(data, forKey: preMigrationKey) }
    }

    static func loadSnapshot(defaults: UserDefaults = .standard) -> SmartWakeAlarmMigration.UpstreamSnapshot? {
        defaults.data(forKey: preMigrationKey).flatMap { try? JSONDecoder().decode(SmartWakeAlarmMigration.UpstreamSnapshot.self, from: $0) }
    }
}

/// First launch with the list: reads the stored list, or builds it from the current single schedule and stores it.
enum SmartWakeAlarmBookMigrator {
    /// The current single-schedule configuration the first alarm is made from.
    struct Upstream {
        var minutes: Int
        var weekdays: Set<Int>
        var overrides: [Int: Int]
        var windowMinutes: Int
        var insistent: Bool
        /// Whether that single schedule rings today: a first alarm made from a switched-off one stays off.
        var isEnabled = true
    }

    static let importedKey = "smartWake.listAlwaysOn.v1"

    /// fork: once, when the list takes over with Smart Wake off too. Until now that user saw the single schedule, so it
    /// wins: a stored list that disagrees with it is kept switched off, and nothing rings that did not ring before.
    /// With Smart Wake on the list already was the truth and is left alone. Call before `loadOrMigrate`.
    static func importClassic(smartWakeEnabled: Bool, upstream: () -> Upstream, defaults: UserDefaults = .standard,
                              id: UUID = UUID(), now: Date = Date()) {
        guard !defaults.bool(forKey: importedKey) else { return }
        defaults.set(true, forKey: importedKey)
        guard !smartWakeEnabled, case var .book(book) = SmartWakeAlarmBookStorage.load(defaults: defaults) else { return }
        let source = upstream()
        let classic = SmartWakeUpstreamSettings(minutes: source.minutes, weekdays: source.weekdays, overrides: source.overrides)
        let agrees = book.hasActiveAlarm && SmartWakeUpstreamMirror.target(
            current: classic, effectiveMinutes: book.effectiveDays().mapValues(\.minutes)) == classic
        if agrees && source.isEnabled { return }
        for index in book.alarms.indices { book.alarms[index].isEnabled = false }
        if !agrees {
            let alarm = SmartWakeAlarmMigration.make(
                minutes: source.minutes, weekdays: source.weekdays, overrides: source.overrides,
                windowMinutes: source.windowMinutes, insistent: source.insistent, isEnabled: source.isEnabled,
                id: id, now: now).alarms[0]
            if let same = book.alarms.firstIndex(where: {
                $0.wakeMinutes == alarm.wakeMinutes && $0.weekdays == alarm.weekdays && $0.dayOverrides == alarm.dayOverrides
            }) {
                book.alarms[same].isEnabled = source.isEnabled
            } else {
                book.alarms.append(alarm)   // past `maxAlarms` if need be: no time is lost
            }
        }
        SmartWakeAlarmBookStorage.save(book, defaults: defaults)
    }

    /// The list to use, and whether this call created it. A list that already exists is returned without a single
    /// write. When it is absent (or unreadable, in which case `load` has kept the old bytes aside) the first alarm is
    /// made from `upstream`. The snapshot of the upstream values is written only if none exists: it must stay the one
    /// taken at the FIRST migration, also when the list is rebuilt later after an unreadable blob (by then the upstream
    /// settings may already be mirrored values, which would make the "did mirroring change them" test meaningless).
    /// `upstream` is read only when a migration is needed.
    static func loadOrMigrate(upstream: () -> Upstream, defaults: UserDefaults = .standard,
                              id: UUID = UUID(), now: Date = Date()) -> (book: SmartWakeAlarmBook, migrated: Bool) {
        if case let .book(book) = SmartWakeAlarmBookStorage.load(defaults: defaults) { return (book, false) }
        let source = upstream()
        let book = SmartWakeAlarmMigration.make(minutes: source.minutes, weekdays: source.weekdays, overrides: source.overrides,
                                                windowMinutes: source.windowMinutes, insistent: source.insistent,
                                                isEnabled: source.isEnabled, id: id, now: now)
        if SmartWakeAlarmBookStorage.loadSnapshot(defaults: defaults) == nil {
            SmartWakeAlarmBookStorage.saveSnapshot(
                SmartWakeAlarmMigration.UpstreamSnapshot(minutes: source.minutes, weekdays: source.weekdays, overrides: source.overrides),
                defaults: defaults)
        }
        SmartWakeAlarmBookStorage.save(book, defaults: defaults)
        return (book, true)
    }
}

extension SmartWakeAlarmBook {
    /// One line per alarm, then a warning for any weekday two active alarms claim. For the Smart Wake diagnostics.
    func diagnosticLines() -> [String] {
        func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
        var lines = ["Alarm list: \(alarms.count) alarm(s), \(enabledAlarms.count) on"]
        for alarm in alarms {
            let name = alarm.label.isEmpty ? "(no label)" : "\"\(alarm.label)\""
            let days = alarm.weekdays.sorted().map(String.init).joined(separator: ",")
            lines.append("  \(alarm.isEnabled ? "on " : "off") \(clock(alarm.wakeMinutes)) \(name) days \(days) window \(alarm.windowMinutes) min"
                + (alarm.insistent ? " insistent" : "") + (alarm.dayOverrides.isEmpty ? "" : " \(alarm.dayOverrides.count) day override(s)"))
        }
        let twice = doubleBookedDays()
        if !twice.isEmpty { lines.append("  WARNING: weekday(s) \(twice.sorted().map(String.init).joined(separator: ",")) claimed by more than one alarm; the oldest rings") }
        return lines
    }
}

extension SmartWakeAlarmMigration {
    /// Whether the upstream settings now differ from the ones the list was first made from (so the list, mirroring, has
    /// changed them). Empty weekdays and all seven are the same selection. False when no snapshot exists.
    static func mirroredValuesDiffer(snapshot: UpstreamSnapshot?, minutes: Int, weekdays: Set<Int>, overrides: [Int: Int]) -> Bool {
        guard let snapshot else { return false }
        func days(_ set: Set<Int>) -> Set<Int> { set.isEmpty ? Set(1...7) : set }
        let current = UpstreamSnapshot(minutes: minutes, weekdays: weekdays, overrides: overrides)
        return current.minutes != snapshot.minutes
            || days(Set(current.weekdays)) != days(Set(snapshot.weekdays))
            || current.overrides != snapshot.overrides
    }
}
