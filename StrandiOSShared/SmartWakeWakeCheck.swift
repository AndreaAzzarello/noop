import Foundation

/// Pure "am I really awake?" check run after a Smart Wake double tap (confirmation alarm).
///
/// A confirmation alarm is armed at `doubleTapAt + delay`; this rule decides whether there is positive
/// evidence of wakefulness in time to cancel it. It is a dead-man switch: missing, sparse or low data is
/// never evidence, so the alarm rings by default. Foundation only, so the replay tool can compile it.
struct SmartWakeWakeCheck {
    enum Outcome: Equatable {
        case waiting
        /// Sustained elevated heart rate; `at` is the timestamp of the sample that completed the proof.
        case confirmedAwake(at: Date)
        /// No proof before the confirmation alarm is due. No action: the alarm rings by itself.
        case deadlinePassed
    }

    struct Configuration: Equatable {
        /// Samples this soon after the tap are the gesture's own artefact.
        var ignoredAfterTap: TimeInterval = 30
        var window: TimeInterval = 120
        var riseThresholdBPM: Double = 12
        var minimumElevatedFraction: Double = 0.8
        var minimumSamples: Int = 100
        var maximumSampleGap: TimeInterval = 30
        /// Delay between the tap and the confirmation alarm (N).
        var delay: TimeInterval = 7 * 60
        /// The confirmation alarm is skipped when it would ring this close to the maximum alarm.
        var maximumGuard: TimeInterval = 2 * 60

        static let standard = Configuration()
    }

    let doubleTapAt: Date
    let maximumWakeTime: Date
    let sleepBaselineBPM: Double?
    let configuration: Configuration
    /// Kind of run the tap ended: at the maximum time nothing was moved, so awake proof only cancels the confirmation.
    let runKind: RunKind

    private var recent: [(timestamp: Date, isElevated: Bool)] = []
    private var seriesStart: Date?
    private var lastTimestamp: Date?
    private var result: Outcome?

    init(
        doubleTapAt: Date,
        maximumWakeTime: Date,
        sleepBaselineBPM: Double?,
        configuration: Configuration = .standard,
        runKind: RunKind = .early
    ) {
        self.doubleTapAt = doubleTapAt
        self.maximumWakeTime = maximumWakeTime
        self.sleepBaselineBPM = sleepBaselineBPM
        self.configuration = configuration
        self.runKind = runKind
    }

    /// When the confirmation alarm rings.
    var deadline: Date { doubleTapAt.addingTimeInterval(configuration.delay) }

    /// True when a confirmation alarm should be scheduled at all: if `tap + delay` falls within
    /// `maximumGuard` of the maximum alarm, the maximum alarm itself is the confirmation.
    static func shouldSchedule(
        doubleTapAt: Date,
        maximumWakeTime: Date,
        configuration: Configuration = .standard
    ) -> Bool {
        let ring = doubleTapAt.addingTimeInterval(configuration.delay)
        return ring <= maximumWakeTime.addingTimeInterval(-configuration.maximumGuard)
    }

    /// Which kind of run the double tap ended.
    enum RunKind: Equatable { case early, maximumTime }
    enum SkipReason: String, Equatable { case switchOff, dayOff, tooCloseToMaximum }
    enum Plan: Equatable {
        case schedule(at: Date)
        case skip(SkipReason)
    }

    /// The single decision: ring a confirmation alarm after this tap, and when. An early run keeps the
    /// `shouldSchedule` guard; a run at the maximum time has no later limit, so the tap time alone decides.
    static func plan(
        runKind: RunKind,
        doubleTapAt: Date,
        maximumWakeTime: Date,
        switchOn: Bool,
        dayEnabled: Bool,
        configuration: Configuration = .standard
    ) -> Plan {
        guard switchOn else { return .skip(.switchOff) }
        guard dayEnabled else { return .skip(.dayOff) }
        if runKind == .early,
           !shouldSchedule(doubleTapAt: doubleTapAt, maximumWakeTime: maximumWakeTime, configuration: configuration) {
            return .skip(.tooCloseToMaximum)
        }
        return .schedule(at: doubleTapAt.addingTimeInterval(configuration.delay))
    }

    /// Feed one newly received sample at `now`. Once an outcome other than `.waiting` is reached it is
    /// sticky.
    mutating func ingest(bpm: Int, at timestamp: Date, now: Date) -> Outcome {
        if let result { return result }
        if now >= deadline {
            result = .deadlinePassed
            return .deadlinePassed
        }

        let first = doubleTapAt.addingTimeInterval(configuration.ignoredAfterTap)
        let last = deadline.addingTimeInterval(-configuration.ignoredAfterTap)
        guard let sleepBaselineBPM,
              (30...220).contains(bpm),
              timestamp >= first,
              timestamp <= last,
              timestamp <= now
        else { return .waiting }

        // Duplicate or out-of-order timestamps are dropped for every valid sample.
        if let lastTimestamp, timestamp <= lastTimestamp { return .waiting }
        lastTimestamp = timestamp

        // A hole restarts the series: missing samples are never evidence.
        if let previous = recent.last,
           timestamp.timeIntervalSince(previous.timestamp) > configuration.maximumSampleGap {
            recent.removeAll(keepingCapacity: true)
            seriesStart = nil
        }
        if seriesStart == nil { seriesStart = timestamp }

        recent.append((timestamp, Double(bpm) >= sleepBaselineBPM + configuration.riseThresholdBPM))
        let cutoff = timestamp.addingTimeInterval(-configuration.window)
        recent.removeAll { $0.timestamp < cutoff }

        guard let seriesStart,
              timestamp.timeIntervalSince(seriesStart) >= configuration.window,
              recent.count >= configuration.minimumSamples
        else { return .waiting }

        let elevated = recent.filter(\.isElevated).count
        if Double(elevated) / Double(recent.count) >= configuration.minimumElevatedFraction {
            result = .confirmedAwake(at: timestamp)
            return .confirmedAwake(at: timestamp)
        }
        return .waiting
    }

    /// Clock tick without a new sample (e.g. the band went silent): only the deadline can fire.
    mutating func evaluate(at now: Date) -> Outcome {
        if let result { return result }
        if now >= deadline {
            result = .deadlinePassed
            return .deadlinePassed
        }
        return .waiting
    }
}

/// State of one morning's confirmation cycle, persisted (JSON) so a relaunch cannot reset the caps. At most one
/// confirmation alarm is pending at a time (`pendingID`); each closure schedules the next link.
struct SmartWakeRecheckChain: Codable, Equatable {
    var maximumWakeTime: Date
    /// True when the cycle started from an early wake (today's maximum alarm was still armed at the first link).
    var isEarly: Bool
    /// Confirmation alarms scheduled so far. 0 = only the early-wake backup is pending (a stub).
    var links = 0
    /// Links scheduled at or after the maximum time (the capped ones).
    var linksFromMaximum = 0
    var pendingID: String?
    /// True while the pending alarm's stop moves today's maximum alarm to next week.
    var pendingSkipsMaximum = false
    /// True once a closed alarm of this cycle moved (or may have moved) today's maximum alarm away.
    var maximumMoved = false
    /// `SmartWakeRecheck.End` raw value; nil while the cycle is open.
    var endReason: String?
    /// Pre-window sleep baseline pinned for the whole cycle: the live controller recomputes it from a buffer that
    /// is trimmed once the day rolls over (relaunch, schedule refresh), so later links would otherwise lose it.
    var sleepBaselineBPM: Double?

    var isOpen: Bool { endReason == nil }

    /// The first known baseline sticks; a later value (or nil) never replaces it. Returns the one to use.
    mutating func adoptBaseline(_ fresh: Double?) -> Double? {
        if sleepBaselineBPM == nil { sleepBaselineBPM = fresh }
        return sleepBaselineBPM
    }

    /// The pending alarm `id` was closed. True only for the pending ID of an open cycle: a closure reported twice
    /// (phone and strap) or for any other alarm changes nothing and schedules nothing.
    mutating func close(id: String) -> Bool {
        guard isOpen, pendingID == id else { return false }
        if pendingSkipsMaximum { maximumMoved = true }
        pendingID = nil
        pendingSkipsMaximum = false
        return true
    }

    /// Ends an open cycle (sticky: the first reason stays). True when this call ended it.
    mutating func end(_ reason: SmartWakeRecheck.End) -> Bool {
        guard isOpen else { return false }
        endReason = reason.rawValue
        pendingID = nil
        pendingSkipsMaximum = false
        return true
    }
}

/// Pure rules of the confirmation cycle: when the next link rings, and when the cycle ends.
enum SmartWakeRecheck {
    enum End: String, Equatable {
        case switchOff, dayOff, linkCap, timeCap, tooLate, awake, scheduleFailed
    }

    enum Step: Equatable {
        /// Ring a confirmation alarm at `at`; `strap` says whether the strap's firmware alarm is armed for it too.
        case schedule(at: Date, strap: Bool)
        case end(End)
    }

    struct Limits: Equatable {
        /// Wait between a closure and the next link (N).
        var delay = SmartWakeWakeCheck.Configuration.standard.delay
        var maximumGuard = SmartWakeWakeCheck.Configuration.standard.maximumGuard
        /// Links allowed at or after the maximum time. Before it the window bounds the count.
        var maxLinksFromMaximum = 3
        var maxAfterMaximum: TimeInterval = 60 * 60
        /// The firmware alarm override is only honoured up to 15 min ahead (`SmartWakeFirmwareWake.maximumAhead`).
        var strapReach: TimeInterval = 14 * 60

        static let standard = Limits()
    }

    /// Whether the pending confirmation alarm must be withdrawn now because the switch or the day went off.
    /// Never for a closed cycle, a stub (`links == 0`: that pending alarm is the early-wake backup) or no pending alarm.
    static func withdrawal(chain: SmartWakeRecheckChain, switchOn: Bool, dayEnabled: Bool) -> End? {
        guard chain.isOpen, chain.links > 0, chain.pendingID != nil else { return nil }
        if !switchOn { return .switchOff }
        if !dayEnabled { return .dayOff }
        return nil
    }

    /// Whether the strap can be armed for `at`: usable link, and close enough for the firmware override.
    static func strapReaches(usable: Bool, at: Date, closedAt: Date, limits: Limits = .standard) -> Bool {
        usable && at.timeIntervalSince(closedAt) <= limits.strapReach
    }

    /// The link that follows a closure at `closedAt`.
    static func nextLink(
        chain: SmartWakeRecheckChain, closedAt: Date, switchOn: Bool, dayEnabled: Bool, strapUsable: Bool,
        limits: Limits = .standard
    ) -> Step {
        guard switchOn else { return .end(.switchOff) }
        guard dayEnabled else { return .end(.dayOff) }
        let maximum = chain.maximumWakeTime
        var at = closedAt.addingTimeInterval(limits.delay)
        // The maximum alarm is still armed and would ring in the middle of this link: let it ring, confirm after it.
        if !chain.maximumMoved, at >= maximum.addingTimeInterval(-limits.maximumGuard),
           at < maximum.addingTimeInterval(limits.delay) {
            at = maximum.addingTimeInterval(limits.delay)
        }
        if at > maximum.addingTimeInterval(limits.maxAfterMaximum) { return .end(.timeCap) }
        if at >= maximum, chain.linksFromMaximum >= limits.maxLinksFromMaximum { return .end(.linkCap) }
        return .schedule(at: at, strap: strapReaches(usable: strapUsable, at: at, closedAt: closedAt, limits: limits))
    }

    /// The first link of a plain maximum-time ring (nothing was tapped): `maximum + N`, unless that is already past.
    static func maximumStart(
        maximumWakeTime: Date, now: Date, switchOn: Bool, dayEnabled: Bool, strapUsable: Bool,
        limits: Limits = .standard
    ) -> Step {
        guard switchOn else { return .end(.switchOff) }
        guard dayEnabled else { return .end(.dayOff) }
        let at = maximumWakeTime.addingTimeInterval(limits.delay)
        guard now < at else { return .end(.tooLate) }
        return .schedule(at: at, strap: strapReaches(usable: strapUsable, at: at, closedAt: maximumWakeTime, limits: limits))
    }
}
