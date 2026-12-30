import Foundation

/// Daily Smart Wake schedule. Its maximum time, weekdays, and per-day overrides mirror
/// the existing WHOOP alarm settings; the early window is independently adjustable.
struct SmartWakeSchedule: Equatable, Codable {
    let wakeMinutes: Int
    let weekdays: Set<Int>
    let overrides: [Int: Int]
    /// The window every weekday uses unless `windowOverrides` names its own.
    let windowDuration: TimeInterval
    let baselineLookback: TimeInterval
    // fork: per-weekday data for the Smart Wake alarm list. All empty for a schedule built from the single WHOOP
    // alarm settings, in which case it behaves, and encodes, exactly as before the list existed.
    /// weekday -> early window, for the weekdays whose alarm has its own.
    let windowOverrides: [Int: TimeInterval]
    /// weekday -> label of the alarm that rings that day (shown in the alert title, widget and Night card).
    let labels: [Int: String]
    /// Weekdays whose alarm has "Insistent strap alarm" on.
    let insistentDays: Set<Int>

    static let standard = SmartWakeSchedule(
        wakeMinutes: 7 * 60,
        windowDuration: 30 * 60,
        baselineLookback: 60 * 60
    )

    init(
        wakeMinutes: Int = 7 * 60,
        weekdays: Set<Int> = [],
        overrides: [Int: Int] = [:],
        windowDuration: TimeInterval = 30 * 60,
        baselineLookback: TimeInterval = 60 * 60,
        windowOverrides: [Int: TimeInterval] = [:],
        labels: [Int: String] = [:],
        insistentDays: Set<Int> = []
    ) {
        self.wakeMinutes = min(max(wakeMinutes, 0), 24 * 60 - 1)
        self.weekdays = Set(weekdays.filter { (1...7).contains($0) })
        self.overrides = overrides.filter {
            (1...7).contains($0.key) && (0..<24 * 60).contains($0.value)
        }
        self.windowDuration = min(max(0, windowDuration), 3 * 60 * 60)
        self.baselineLookback = min(max(0, baselineLookback), 6 * 60 * 60)
        self.windowOverrides = windowOverrides
            .filter { (1...7).contains($0.key) }
            .mapValues { min(max(0, $0), 3 * 60 * 60) }
        var cleanLabels: [Int: String] = [:]
        for (day, text) in labels where (1...7).contains(day) {
            let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
            if !trimmed.isEmpty { cleanLabels[day] = trimmed }
        }
        self.labels = cleanLabels
        self.insistentDays = Set(insistentDays.filter { (1...7).contains($0) })
    }

    // The five original keys keep the form the synthesized coder gave them, so a stored or shared snapshot from before
    // the list still decodes. The three new ones are optional on read and written only when set (string keys and a
    // sorted array, so equal schedules encode to equal bytes).
    private enum CodingKeys: String, CodingKey {
        case wakeMinutes, weekdays, overrides, windowDuration, baselineLookback
        case windowOverrides, labels, insistentDays
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func day(_ key: String) -> Int? { Int(key) }
        let rawWindows = try c.decodeIfPresent([String: TimeInterval].self, forKey: .windowOverrides) ?? [:]
        let rawLabels = try c.decodeIfPresent([String: String].self, forKey: .labels) ?? [:]
        self.init(
            wakeMinutes: try c.decode(Int.self, forKey: .wakeMinutes),
            weekdays: try c.decode(Set<Int>.self, forKey: .weekdays),
            overrides: try c.decode([Int: Int].self, forKey: .overrides),
            windowDuration: try c.decode(TimeInterval.self, forKey: .windowDuration),
            baselineLookback: try c.decode(TimeInterval.self, forKey: .baselineLookback),
            // A hand-edited blob with "1" and "01" must not trap: the last one read wins.
            windowOverrides: Dictionary(rawWindows.compactMap { key, value in day(key).map { ($0, value) } }, uniquingKeysWith: { $1 }),
            labels: Dictionary(rawLabels.compactMap { key, value in day(key).map { ($0, value) } }, uniquingKeysWith: { $1 }),
            insistentDays: Set(try c.decodeIfPresent([Int].self, forKey: .insistentDays) ?? []))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(wakeMinutes, forKey: .wakeMinutes)
        // A `Set` encodes in hash order, which differs between instances: sorted, equal schedules are equal bytes. Still a
        // plain array of weekdays, so an older reader decodes it as before.
        try c.encode(weekdays.sorted(), forKey: .weekdays)
        try c.encode(overrides, forKey: .overrides)
        try c.encode(windowDuration, forKey: .windowDuration)
        try c.encode(baselineLookback, forKey: .baselineLookback)
        if !windowOverrides.isEmpty {
            try c.encode(Dictionary(uniqueKeysWithValues: windowOverrides.map { (String($0.key), $0.value) }), forKey: .windowOverrides)
        }
        if !labels.isEmpty {
            try c.encode(Dictionary(uniqueKeysWithValues: labels.map { (String($0.key), $0.value) }), forKey: .labels)
        }
        if !insistentDays.isEmpty { try c.encode(insistentDays.sorted(), forKey: .insistentDays) }
    }

    /// The early window on `weekday`: that day's own, else the schedule-wide one.
    func windowDuration(onWeekday weekday: Int) -> TimeInterval {
        windowOverrides[weekday] ?? windowDuration
    }

    /// The early window of the alarm that rings at `maximumWakeTime` (its weekday decides).
    func windowDuration(for maximumWakeTime: Date, calendar: Calendar) -> TimeInterval {
        windowDuration(onWeekday: calendar.component(.weekday, from: maximumWakeTime))
    }

    /// The longest early window of any day the schedule rings on. Sample retention uses it so a sample another day's
    /// alarm still needs is never dropped.
    var longestWindowDuration: TimeInterval {
        let days = weekdays.isEmpty ? Set(1...7) : weekdays
        return days.map { windowDuration(onWeekday: $0) }.max() ?? windowDuration
    }

    /// The label of the alarm that rings on `weekday`, if it has one.
    func label(onWeekday weekday: Int) -> String? { labels[weekday] }

    /// Whether the alarm that rings on `weekday` has "Insistent strap alarm" on.
    func isInsistent(onWeekday weekday: Int) -> Bool { insistentDays.contains(weekday) }

    /// Compatibility initializer for deterministic tests and explicit time-of-day schedules.
    init(
        wakeHour: Int,
        wakeMinute: Int,
        windowDuration: TimeInterval = 30 * 60,
        baselineLookback: TimeInterval = 60 * 60
    ) {
        self.init(
            wakeMinutes: min(max(wakeHour, 0), 23) * 60 + min(max(wakeMinute, 0), 59),
            windowDuration: windowDuration,
            baselineLookback: baselineLookback
        )
    }

    func isEnabled(onWeekday weekday: Int) -> Bool {
        weekdays.isEmpty || weekdays.contains(weekday)
    }

    func wakeMinutes(onWeekday weekday: Int) -> Int {
        overrides[weekday] ?? wakeMinutes
    }

    func nextMaximumWakeTime(after date: Date, calendar: Calendar) -> Date? {
        let start = calendar.startOfDay(for: date)
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let candidate = maximumWakeTime(on: day, calendar: calendar),
                  candidate > date
            else { continue }
            return candidate
        }
        return nil
    }

    func maximumWakeTime(on day: Date, calendar: Calendar) -> Date? {
        let weekday = calendar.component(.weekday, from: day)
        guard isEnabled(onWeekday: weekday) else { return nil }
        let minutes = wakeMinutes(onWeekday: weekday)
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = minutes / 60
        components.minute = minutes % 60
        components.second = 0
        return calendar.date(from: components)
    }
}

// MARK: - fork: compiling the Smart Wake alarm list into a schedule

/// What one weekday asks of Smart Wake once the alarm list is compiled (one alarm per weekday at most).
struct SmartWakeDaySpec: Equatable {
    let minutes: Int
    let windowMinutes: Int
    let label: String
    let insistent: Bool

    init(minutes: Int, windowMinutes: Int = 30, label: String = "", insistent: Bool = false) {
        self.minutes = minutes
        self.windowMinutes = windowMinutes
        self.label = label
        self.insistent = insistent
    }
}

extension SmartWakeSchedule {
    /// The schedule for a weekday -> alarm map, or nil when no weekday has an alarm (Smart Wake then has nothing to
    /// arm; an empty `weekdays` here would mean "every day", the opposite).
    ///
    /// The schedule-wide time and window are the most frequent ones (ties go to the earlier time / shorter window);
    /// only the weekdays that differ carry an override, and a label or insistence is recorded only where set. When all
    /// seven weekdays ring, `weekdays` is the empty set, the form the single-schedule code always used for "every
    /// day", so a configuration that has not changed compiles to a schedule with an unchanged projection.
    /// With `earlyWake` false (Smart Wake off) every window is zero: the detector never wakes early and still reports the
    /// maximum time, which the insistent strap alarm and the wake confirmation start from.
    static func compiled(days: [Int: SmartWakeDaySpec], earlyWake: Bool = true,
                         baselineLookback: TimeInterval = 60 * 60) -> SmartWakeSchedule? {
        let valid = days.filter { (1...7).contains($0.key) }
        guard !valid.isEmpty else { return nil }
        func mostFrequent(_ values: [Int]) -> Int {
            let counts = Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +)
            return counts.max { ($0.value, -$0.key) < ($1.value, -$1.key) }!.key
        }
        let base = mostFrequent(valid.values.map(\.minutes))
        let baseWindow = earlyWake ? mostFrequent(valid.values.map(\.windowMinutes)) : 0
        var overrides: [Int: Int] = [:]
        var windowOverrides: [Int: TimeInterval] = [:]
        var labels: [Int: String] = [:]
        var insistent: Set<Int> = []
        for (day, spec) in valid {
            if spec.minutes != base { overrides[day] = spec.minutes }
            if earlyWake, spec.windowMinutes != baseWindow { windowOverrides[day] = TimeInterval(spec.windowMinutes * 60) }
            if !spec.label.isEmpty { labels[day] = spec.label }
            if spec.insistent { insistent.insert(day) }
        }
        let active = Set(valid.keys)
        return SmartWakeSchedule(
            wakeMinutes: base, weekdays: active.count == 7 ? [] : active, overrides: overrides,
            windowDuration: TimeInterval(baseWindow * 60), baselineLookback: baselineLookback,
            windowOverrides: windowOverrides, labels: labels, insistentDays: insistent)
    }

    /// What actually goes into a system alarm for one weekday. Window and insistence are NOT here: they change what
    /// the detector and the strap do, not the alarm AlarmKit holds.
    struct AlarmSlot: Equatable {
        let minutes: Int
        let label: String?
    }

    /// weekday -> the alarm that must exist for it.
    var alarmProjection: [Int: AlarmSlot] {
        let days = weekdays.isEmpty ? Set(1...7) : weekdays
        return Dictionary(uniqueKeysWithValues: days.map { ($0, AlarmSlot(minutes: wakeMinutes(onWeekday: $0), label: labels[$0])) })
    }
}

/// What the scheduler has to do to get from the saved schedule to a new one. Pure: the scheduler executes exactly
/// `installDays` and `removeDays`, so "no AlarmKit call" is `isEmpty` on both.
enum SmartWakeSyncPlan: Equatable {
    /// Same schedule as saved: nothing to do.
    case nothing
    /// The schedule differs from the saved one (a window, insistence, a different spelling of the same days) but every
    /// system alarm is already right. The saved copy is replaced; AlarmKit is not called.
    case metadataOnly
    /// Install (through the idle slot) these weekdays' alarms, cancel these.
    case alarms(install: Set<Int>, remove: Set<Int>)

    var installDays: Set<Int> {
        if case let .alarms(install, _) = self { return install }
        return []
    }

    var removeDays: Set<Int> {
        if case let .alarms(_, remove) = self { return remove }
        return []
    }

    /// `previous` is the saved schedule (nil when none was saved), `osChanged` an iOS build that differs from the one
    /// the alarms were installed under (every alarm is reinstalled, as before).
    static func make(previous: SmartWakeSchedule?, next: SmartWakeSchedule, osChanged: Bool) -> SmartWakeSyncPlan {
        let wanted = next.alarmProjection
        let everyDay = Set(1...7)
        guard let previous, !osChanged else {
            return .alarms(install: Set(wanted.keys), remove: everyDay.subtracting(wanted.keys))
        }
        let saved = previous.alarmProjection
        let install = Set(wanted.filter { saved[$0.key] != $0.value }.keys)
        let remove = Set(saved.keys).subtracting(wanted.keys)
        if install.isEmpty && remove.isEmpty { return previous == next ? .nothing : .metadataOnly }
        return .alarms(install: install, remove: remove)
    }
}

/// What the heart-rate stream actually delivered during one Smart Wake window: counts and times
/// only, so a log can show whether 0x2A37 keeps arriving with the phone locked.
struct SmartWakeWindowStats: Equatable, Codable {
    var sampleCount = 0
    var firstSampleAt: Date?
    var lastSampleAt: Date?
    var maximumGap: TimeInterval = 0
    var foregroundCount = 0
    var backgroundCount = 0

    mutating func add(at timestamp: Date, isForeground: Bool?) {
        if let lastSampleAt {
            maximumGap = max(maximumGap, timestamp.timeIntervalSince(lastSampleAt))
        }
        if firstSampleAt == nil { firstSampleAt = timestamp }
        lastSampleAt = timestamp
        sampleCount += 1
        if let isForeground {
            if isForeground { foregroundCount += 1 } else { backgroundCount += 1 }
        }
    }

    var summary: String {
        func time(_ date: Date?) -> String {
            date.map { $0.formatted(date: .omitted, time: .standard) } ?? "none"
        }
        return "samples=\(sampleCount) first=\(time(firstSampleAt)) last=\(time(lastSampleAt)) "
            + "maxGap=\(Int(maximumGap.rounded()))s foreground=\(foregroundCount) background=\(backgroundCount)"
    }
}

/// Connects readable WHOOP HR notifications to the pure Smart Wake detector.
///
/// The short HR baseline is retained locally across process restarts and midnight. If it is
/// unavailable or incomplete, early wake is disabled for that cycle; the separately scheduled
/// AlarmKit deadline remains the fail-safe.
final class SmartWakeLiveController {
    private let calendar: Calendar
    private let defaults: UserDefaults
    private static let baselineStorageKey = "smartWake.localBaseline.v1"
    private let maximumBufferedSamples = 4_000
    /// Every write to UserDefaults notifies each `didChangeNotification` observer in the app, and the
    /// baseline can reach 4,000 samples of JSON, so it is written rarely. `flushPersistence()` covers
    /// the app going to the background, which is when an unsaved tail could otherwise be lost.
    private let persistenceInterval: TimeInterval = 300

    private(set) var schedule: SmartWakeSchedule
    private var activeDay: Date?
    /// The maximum wake time of the day being watched (nil when no weekday is enabled).
    private(set) var maximumWakeTime: Date?
    private var baselineSamples: [SmartWakeHeartRateSample] = []
    private var lastReceivedTimestamp: Date?
    private var lastPersistedTimestamp: Date?
    private var engine: SmartWakeEngine
    /// The causal light-sleep rule for the current window; built together with `engine` and dropped when the
    /// window's statistics are finalised.
    private var lightSleepDetector: SmartWakeLightSleepDetector?

    private(set) var latestDecision: SmartWakeDecision = .waiting
    private var engineNotStarted = true

    /// Stream statistics for the current window, and the key under which the latest summary is kept
    /// for the diagnostics section.
    private(set) var windowStats = SmartWakeWindowStats()
    static let windowSummaryStorageKey = "smartWake.diagnostics.windowStats"
    private var lastWindowStatsPersistedAt: Date?
    /// Called once with the summary when a window ends.
    var onWindowSummary: ((String) -> Void)?

    init(
        schedule: SmartWakeSchedule = .standard,
        calendar: Calendar = .current,
        defaults: UserDefaults = .standard
    ) {
        self.calendar = calendar
        self.defaults = defaults
        self.schedule = schedule
        let loadedBaseline = Self.loadBaseline(from: defaults, key: Self.baselineStorageKey)
        self.baselineSamples = loadedBaseline
        self.lastReceivedTimestamp = loadedBaseline.last?.timestamp
        self.engine = SmartWakeEngine(
            configuration: .standard(maximumWakeTime: .distantFuture),
            baselineSamples: []
        )
    }

    func updateSchedule(_ schedule: SmartWakeSchedule) {
        guard self.schedule != schedule else { return }
        finalizeWindowStats()
        self.schedule = schedule
        activeDay = nil
        maximumWakeTime = nil
        engineNotStarted = true
        latestDecision = .waiting
    }

    /// `rr` is the RR intervals (ms) that arrived with this heart-rate notification, if any; only the light-sleep
    /// rule uses them.
    @discardableResult
    func ingest(bpm: Int, at timestamp: Date, rr: [Int] = [], isForeground: Bool? = nil) -> SmartWakeDecision {
        guard (30...220).contains(bpm) else { return latestDecision }
        prepareDay(containing: timestamp)

        // Ignore duplicate or out-of-order notifications rather than biasing the baseline.
        if let lastReceivedTimestamp, timestamp <= lastReceivedTimestamp {
            return latestDecision
        }
        lastReceivedTimestamp = timestamp

        let sample = SmartWakeHeartRateSample(bpm: bpm, timestamp: timestamp)
        guard let maximumWakeTime else {
            appendBaselineSample(sample, retainingFrom: timestamp.addingTimeInterval(-max(2 * 60 * 60, schedule.baselineLookback)))
            return latestDecision
        }

        let windowStart = maximumWakeTime.addingTimeInterval(-windowDuration(for: maximumWakeTime))
        if timestamp < windowStart {
            appendBaselineSample(
                sample,
                retainingFrom: windowStart.addingTimeInterval(-schedule.baselineLookback)
            )
            return latestDecision
        }

        if timestamp >= maximumWakeTime {
            finalizeWindowStats()
        } else {
            windowStats.add(at: timestamp, isForeground: isForeground)
            persistWindowStatsIfNeeded(at: timestamp)
        }

        if engineNotStarted {
            startEngine(maximumWakeTime: maximumWakeTime)
        }

        let engineDecision = engine.ingest(sample, at: timestamp)
        if engineDecision == .waiting,
           lightSleepDetector?.ingest(bpm: bpm, at: timestamp, rr: rr) == true {
            latestDecision = engine.markTriggered(.lightSleep)
        } else {
            latestDecision = engineDecision
        }
        return latestDecision
    }

    /// Writes the baseline and, while a window is open, its running statistics right now.
    /// Called when the app moves to the background; same keys and format as the periodic writes.
    func flushPersistence() {
        persistBaselineIfNeeded(at: lastReceivedTimestamp ?? Date(), force: true)
        if windowStats.sampleCount > 0 {
            defaults.set("in progress: \(windowStats.summary)", forKey: Self.windowSummaryStorageKey)
            lastWindowStatsPersistedAt = windowStats.lastSampleAt
        }
    }

    /// Ends the current window's statistics: reports the summary once and keeps it for the diagnostics section.
    func finalizeWindowStats() {
        guard windowStats.sampleCount > 0 else { return }
        var summary = windowStats.summary
        // Why the light-sleep rule did or did not wake early, in the same line so the window is reported once.
        if let lightSleepDetector { summary += " | light-sleep: \(lightSleepDetector.summary)" }
        lightSleepDetector = nil
        defaults.set("ended: \(summary)", forKey: Self.windowSummaryStorageKey)
        windowStats = SmartWakeWindowStats()
        onWindowSummary?("HR window ended: \(summary)")
    }

    private func persistWindowStatsIfNeeded(at date: Date) {
        if let lastWindowStatsPersistedAt,
           date.timeIntervalSince(lastWindowStatsPersistedAt) < persistenceInterval {
            return
        }
        defaults.set("in progress: \(windowStats.summary)", forKey: Self.windowSummaryStorageKey)
        lastWindowStatsPersistedAt = date
    }

    /// Allows deterministic tests and foreground reconciliation to evaluate the hard deadline.
    /// The real deadline is independently enforced by AlarmKit, not by an in-process timer.
    @discardableResult
    func evaluate(at date: Date) -> SmartWakeDecision {
        prepareDay(containing: date)
        guard let maximumWakeTime else { return latestDecision }
        if engineNotStarted {
            startEngine(maximumWakeTime: maximumWakeTime)
        }
        latestDecision = engine.evaluate(at: date)
        return latestDecision
    }

    /// The early window of the alarm that rings at `maximumWakeTime` (that weekday's own).
    private func windowDuration(for maximumWakeTime: Date) -> TimeInterval {
        schedule.windowDuration(for: maximumWakeTime, calendar: calendar)
    }

    /// Builds the engine and the light-sleep rule for this window from the retained baseline.
    private func startEngine(maximumWakeTime: Date) {
        engine = makeEngine(maximumWakeTime: maximumWakeTime)
        let windowStart = maximumWakeTime.addingTimeInterval(-windowDuration(for: maximumWakeTime))
        let baselineStart = windowStart.addingTimeInterval(-schedule.baselineLookback)
        var detector = SmartWakeLightSleepDetector(
            maximumWakeTime: maximumWakeTime,
            windowDuration: windowDuration(for: maximumWakeTime)
        )
        detector.seed(baselineSamples.filter { $0.timestamp >= baselineStart && $0.timestamp < windowStart })
        lightSleepDetector = detector
        engineNotStarted = false
    }

    /// Median of the pre-window sleep baseline for the window ending at `maximumWakeTime`, computed by the
    /// same engine rule (same samples, same validity filter). Read-only: nothing is stored or mutated.
    func sleepBaselineMedian(for maximumWakeTime: Date) -> Double? {
        makeEngine(maximumWakeTime: maximumWakeTime).baselineMedianBPM
    }

    private func makeEngine(maximumWakeTime: Date) -> SmartWakeEngine {
        let windowStart = maximumWakeTime.addingTimeInterval(-windowDuration(for: maximumWakeTime))
        let baselineStart = windowStart.addingTimeInterval(-schedule.baselineLookback)
        let relevantBaseline = baselineSamples.filter {
            $0.timestamp >= baselineStart && $0.timestamp < windowStart
        }
        return SmartWakeEngine(
            configuration: .standard(
                maximumWakeTime: maximumWakeTime,
                windowDuration: windowDuration(for: maximumWakeTime)
            ),
            baselineSamples: relevantBaseline
        )
    }

    private func prepareDay(containing date: Date) {
        let dayStart = calendar.startOfDay(for: date)
        guard activeDay != dayStart else { return }

        finalizeWindowStats()
        activeDay = dayStart
        maximumWakeTime = schedule.nextMaximumWakeTime(after: date, calendar: calendar)
        engineNotStarted = true
        latestDecision = .waiting

        // Keep enough prior-day data for a window that crosses midnight.
        let retention = max(2 * 60 * 60, schedule.longestWindowDuration + schedule.baselineLookback)
        let cutoff = date.addingTimeInterval(-retention)
        baselineSamples.removeAll { $0.timestamp < cutoff }
        lastReceivedTimestamp = baselineSamples.last?.timestamp
        persistBaselineIfNeeded(at: date, force: true)

        if let maximumWakeTime {
            engine = makeEngine(maximumWakeTime: maximumWakeTime)
        }
    }

    private func appendBaselineSample(_ sample: SmartWakeHeartRateSample, retainingFrom cutoff: Date) {
        baselineSamples.append(sample)
        baselineSamples.removeAll { $0.timestamp < cutoff }
        if baselineSamples.count > maximumBufferedSamples {
            baselineSamples.removeFirst(baselineSamples.count - maximumBufferedSamples)
        }
        persistBaselineIfNeeded(at: sample.timestamp)
    }

    private func persistBaselineIfNeeded(at date: Date, force: Bool = false) {
        if let lastPersistedTimestamp,
           !force,
           date.timeIntervalSince(lastPersistedTimestamp) < persistenceInterval {
            return
        }
        guard let data = try? JSONEncoder().encode(baselineSamples) else { return }
        defaults.set(data, forKey: Self.baselineStorageKey)
        lastPersistedTimestamp = date
    }

    private static func loadBaseline(from defaults: UserDefaults, key: String) -> [SmartWakeHeartRateSample] {
        guard let data = defaults.data(forKey: key),
              let samples = try? JSONDecoder().decode([SmartWakeHeartRateSample].self, from: data)
        else { return [] }
        return Array(samples
            .filter { (30...220).contains($0.bpm) }
            .sorted { $0.timestamp < $1.timestamp }
            .suffix(4_000))
    }
}

/// Decides what to do with each weekday's two fallback slots, given which of them the system alarm
/// list currently holds. Pure, so the "never zero, never a loop" rules are testable without AlarmKit.
///
/// `occupied[weekday]` is the set of slots (0 = A, 1 = B) found in the alarm list; `activeSlots` is the
/// slot the scheduler recorded as live (a missing entry means slot 0).
struct SmartWakeFallbackReconciler {
    enum Action: Equatable {
        /// One slot is armed and it is not the recorded one: record it.
        case adoptSlot(weekday: Int, slot: Int)
        /// Both slots are armed: remove the one that is not recorded as live.
        case cancelIdle(weekday: Int, slot: Int)
        /// The day is no longer selected: remove whatever is armed for it.
        case cancelDeselected(weekday: Int, slots: [Int])
        /// Nothing is armed for a selected day.
        case rearm(weekday: Int)
    }

    /// Minimum time between two re-arms of the same weekday. A re-arm itself changes the alarm list
    /// and so wakes the alarm observer; without this a list that never shows the new alarm would loop.
    static let rearmDebounce: TimeInterval = 60

    private var lastRearm: [Int: Date] = [:]

    mutating func decide(
        occupied: [Int: Set<Int>],
        selectedDays: Set<Int>,
        activeSlots: [Int: Int],
        now: Date
    ) -> [Action] {
        var actions: [Action] = []
        for weekday in 1...7 {
            let slots = occupied[weekday] ?? []
            guard selectedDays.contains(weekday) else {
                if !slots.isEmpty { actions.append(.cancelDeselected(weekday: weekday, slots: slots.sorted())) }
                continue
            }
            let live = activeSlots[weekday] ?? 0
            switch slots.count {
            case 0:
                if let last = lastRearm[weekday], now.timeIntervalSince(last) < Self.rearmDebounce { continue }
                lastRearm[weekday] = now
                actions.append(.rearm(weekday: weekday))
            case 1:
                if let slot = slots.first, slot != live { actions.append(.adoptSlot(weekday: weekday, slot: slot)) }
            default:
                actions.append(.cancelIdle(weekday: weekday, slot: 1 - live))
            }
        }
        return actions
    }
}

/// Lets a given diagnostic event through once per weekday per calendar day, so a repeating condition
/// cannot flood the log or the UserDefaults ring buffer behind it.
struct SmartWakeLogThrottle {
    private var lastDay: [String: Date] = [:]

    mutating func shouldLog(_ event: String, weekday: Int, now: Date, calendar: Calendar = .current) -> Bool {
        let key = "\(event)#\(weekday)"
        let day = calendar.startOfDay(for: now)
        if lastDay[key] == day { return false }
        lastDay[key] = day
        return true
    }
}

/// Which "Insistent strap alarm" setting applies to a morning.
enum SmartWakeInsistence {
    /// With no alarm list the answer is nil and the one global switch decides, as before the list existed. With a list, the
    /// alarm that rings that morning decides (a day with no schedule entry is not insistent); the global switch no longer counts.
    static func resolve(bookExists: Bool, scheduleSaysInsistent: Bool?) -> Bool? {
        guard bookExists else { return nil }
        return scheduleSaysInsistent ?? false
    }
}
