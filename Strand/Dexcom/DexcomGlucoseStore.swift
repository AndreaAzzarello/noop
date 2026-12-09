import Foundation
import os

/// fork: the live Dexcom readings behind the Today glucose card: the last 24 h in memory, plus a 90-day copy in
/// `DexcomReadingArchive` (a separate file on this device, excluded from backups, deleted on unlink). No reading
/// reaches the SQLite store, the strap log, Apple Health or a `.noopbak`. A relaunch starts with the card empty and
/// asks only for what the archive is missing, at most the last 24 h, in one request.
///
/// Refreshes only while something is running `run()` (the card's `.task`, active scene only), so a phone in the
/// background or on another tab makes no request. Never retries an account error by itself (`authBlocked`
/// persists until the user acts) and makes at most `DexcomLoginBudget.defaultLimit` automatic logins a day.
@MainActor
final class DexcomGlucoseStore: ObservableObject {

    static let shared = DexcomGlucoseStore()

    /// Retention: the chart's widest window.
    static let retention: TimeInterval = 24 * 3600
    static let maxReadings = DexcomShareClient.maxCount
    /// Extra minutes asked for beyond the newest reading, so a late upload is not missed.
    static let queryMarginMinutes = 5
    /// The least time between two catch-ups, and the age of the last fetch below which none is made.
    static let catchUpInterval: TimeInterval = 15 * 60

    @Published private(set) var readings: [GlucoseReading] = []
    @Published private(set) var status: DexcomCardStatus = .notLinked
    @Published private(set) var lastFetch: Date?
    /// The outcome of the most recent request (nil after a success); the card derives its status from it.
    @Published private(set) var lastError: DexcomShareError?
    /// Whether an account is stored. Cached from the Keychain at start and kept current by `link`/`unlink`, so
    /// the Today stack can read it in `body` without a Keychain query per render.
    private(set) var isLinked: Bool

    private let client: DexcomShareClient
    private let secrets: DexcomSecretStore
    private let defaults: UserDefaults
    private let clock: () -> Date
    private let sleeper: (Date) async throws -> Void
    private let counters: ForkEnergyCounters?
    private let archive: DexcomReadingArchive

    private var failures = 0
    private var budget = DexcomLoginBudget()
    /// When the next request is due; `.distantPast` = now, nil = stopped until the user acts.
    private(set) var nextDue: Date? = .distantPast
    private var runners = 0
    private var loopTask: Task<Void, Never>?
    private var fetching = false
    private var lastCatchUp: Date?

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "NOOP", category: "dexcom")

    init(client: DexcomShareClient = DexcomShareClient(),
         secrets: DexcomSecretStore = KeychainDexcomSecretStore(),
         defaults: UserDefaults = .standard,
         clock: @escaping () -> Date = Date.init,
         sleeper: ((Date) async throws -> Void)? = nil,
         counters: ForkEnergyCounters? = .shared,
         archive: DexcomReadingArchive = DexcomReadingArchive()) {
        self.archive = archive
        self.client = client
        self.secrets = secrets
        self.defaults = defaults
        self.clock = clock
        self.sleeper = sleeper ?? { due in
            let seconds = max(0, due.timeIntervalSince(clock()))
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
        self.counters = counters
        self.isLinked = secrets.loadCredentials() != nil
        if DexcomPrefs.authBlocked(defaults) { nextDue = nil }
        refreshStatus()
    }

    // MARK: Foreground refresh

    /// Keeps the store refreshing for as long as the calling task lives. Several callers (two Today hosts) share
    /// one loop: the first starts it, the last to be cancelled stops it.
    func run() async {
        runners += 1
        if runners == 1 { loopTask = Task { [weak self] in await self?.loop() } }
        // Parks until the caller's task is cancelled; Task.sleep throws on cancellation, ending the wait at once.
        while !Task.isCancelled { try? await Task.sleep(nanoseconds: 3_600_000_000_000) }
        runners -= 1
        if runners == 0 { loopTask?.cancel(); loopTask = nil }
    }

    private func loop() async {
        while !Task.isCancelled {
            await fetchIfDue()
            guard let due = nextDue else { return }
            do { try await sleeper(due) } catch { return }
        }
    }

    /// The one catch-up when the app becomes active: a request when the readings are at least `catchUpInterval`
    /// old, so a launch on any screen (not only Today) refills what the archive is missing. Shares `fetch()` and
    /// its in-flight guard with the card's loop, so both together make one request. Never retries a refusal
    /// (`authBlocked`), never runs in the background and asks again no sooner than `catchUpInterval`.
    func catchUpIfStale() async {
        let now = clock()
        guard isLinked, DexcomPrefs.enabled(defaults), !DexcomPrefs.authBlocked(defaults),
              let due = nextDue, now >= due, !fetching else {
            counters?.note(.dexcomCatchUpSkipped) // fork-perf: TEMP
            return
        }
        let last = [lastFetch, lastCatchUp].compactMap { $0 }.max()
        if let last, now.timeIntervalSince(last) < Self.catchUpInterval {
            counters?.note(.dexcomCatchUpSkipped) // fork-perf: TEMP
            return
        }
        lastCatchUp = now
        counters?.note(.dexcomCatchUp) // fork-perf: TEMP
        await fetch(catchUp: true)
    }

    /// One request when one is due and allowed; otherwise nothing.
    func fetchIfDue() async {
        guard isLinked, !DexcomPrefs.authBlocked(defaults), let due = nextDue else {
            nextDue = nil
            refreshStatus()
            return
        }
        guard clock() >= due else { return }
        await fetch()
    }

    private func fetch(catchUp: Bool = false) async {
        guard !fetching else { return }
        fetching = true
        defer { fetching = false }
        guard let creds = secrets.loadCredentials() else {
            isLinked = false
            nextDue = nil
            refreshStatus()
            return
        }
        let start = clock()
        do {
            var session = secrets.loadSession()
            if session == nil {
                guard consumeAutomaticLogin() else { throw DexcomShareError.sessionExpired }
                session = try await login(creds, region: DexcomPrefs.region(defaults))
            }
            guard let current = session else { throw DexcomShareError.sessionExpired }
            let archive = self.archive
            let loadStart = clock() // fork-perf: TEMP
            let archived = await Task.detached(priority: .utility) { archive.newestDate() }.value
            counters?.note(.dexcomArchiveLoadMs, by: max(0, Int(clock().timeIntervalSince(loadStart) * 1000)), at: clock()) // fork-perf: TEMP
            let newest = [readings.last?.date, archived].compactMap { $0 }.max()
            let (minutes, maxCount) = Self.window(now: start, newest: newest)
            let result = try await client.fetch(session: current, password: creds.password, minutes: minutes,
                                                maxCount: maxCount, mayRelogin: { [weak self] in
                await self?.consumeAutomaticLogin() ?? false
            })
            if result.didRelogin {
                secrets.saveSession(result.session)
                counters?.note(.dexcomLogin)
            }
            counters?.note(.dexcomFetch, millis: .dexcomFetchMs, since: start, at: clock())
            if catchUp, let first = result.readings.map(\.date).min(), let last = result.readings.map(\.date).max() { // fork-perf: TEMP
                counters?.noteLatest(.dexcomCatchUpRows, value: result.readings.count, at: clock()) // fork-perf: TEMP
                counters?.noteLatest(.dexcomCatchUpSpanMin, value: Int(last.timeIntervalSince(first) / 60), at: clock()) // fork-perf: TEMP
            } // fork-perf: TEMP
            let stored = result.readings
            let storedAt = clock()
            let writeStart = clock() // fork-perf: TEMP
            let wrote = await Task.detached(priority: .utility) { archive.append(stored, now: storedAt) }.value
            if wrote { // fork-perf: TEMP
                counters?.note(.dexcomArchiveWrite, millis: .dexcomArchiveWriteMs, since: writeStart, at: clock()) // fork-perf: TEMP
                counters?.note(.dexcomReadingsSaved, by: stored.count, at: clock()) // fork-perf: TEMP
            } // fork-perf: TEMP
            succeed(with: result.readings)
        } catch is CancellationError {
            return
        } catch {
            counters?.note(.dexcomFetch, millis: .dexcomFetchMs, since: start, at: clock())
            fail(error as? DexcomShareError ?? .server(code: "unknown"))
        }
    }

    private func login(_ creds: DexcomCredentials, region: DexcomRegion) async throws -> DexcomSession {
        counters?.note(.dexcomLogin)
        let session = try await client.login(username: creds.username, password: creds.password, region: region)
        secrets.saveSession(session)
        return session
    }

    /// Checks the daily automatic-login budget and, when it allows one, spends it.
    private func consumeAutomaticLogin() -> Bool {
        let now = clock()
        guard budget.allows(now: now) else { return false }
        budget.record(now: now)
        return true
    }

    private func succeed(with fresh: [GlucoseReading]) {
        let now = clock()
        // fork-perf: assigned only when they change. An @Published write publishes even for an equal value.
        let merged = Self.merge(readings, fresh, now: now)
        if merged != readings { readings = merged }
        lastFetch = now
        if lastError != nil { lastError = nil }
        failures = 0
        nextDue = DexcomCardState.nextFetch(now: now, lastReading: readings.last?.date, failures: 0, lastError: nil)
        refreshStatus()
    }

    private func fail(_ error: DexcomShareError) {
        let now = clock()
        counters?.note(.dexcomError)
        if lastError != error { lastError = error } // fork-perf: no publish for an equal value
        failures += 1
        if error.isAccountError {
            defaults.set(true, forKey: DexcomPrefs.authBlockedKey)
            secrets.clearSession()
        } else if error == .sessionExpired {
            // The stored session is dead and no login was allowed now: the next attempt must log in afresh.
            secrets.clearSession()
        }
        nextDue = DexcomCardState.nextFetch(now: now, lastReading: readings.last?.date, failures: failures, lastError: error)
        refreshStatus()
    }

    private func refreshStatus() {
        let next = status(at: clock())
        guard next != status else { return }
        status = next
        Self.log.info("dexcom state: \(Self.category(next), privacy: .public)")
    }

    /// The status at `now`: the card re-evaluates it as time passes, so "delayed" appears without a request.
    func status(at now: Date) -> DexcomCardStatus {
        DexcomCardState.status(now: now, readings: readings, lastError: lastError, linked: isLinked,
                               authBlocked: DexcomPrefs.authBlocked(defaults))
    }

    // MARK: Archive

    /// The archived readings in `from...to`, read off the main thread. Empty when there are none or the archive
    /// cannot be read (a views' "no readings" message is then the honest answer).
    func archivedReadings(from: Date, to: Date) async -> [GlucoseReading] {
        let archive = self.archive
        let started = clock() // fork-perf: TEMP
        defer { counters?.note(.dexcomArchiveLoadMs, by: max(0, Int(clock().timeIntervalSince(started) * 1000)), at: clock()) } // fork-perf: TEMP
        return await Task.detached(priority: .utility) { archive.readings(from: from, to: to) }.value
    }

    // MARK: Link / unlink

    /// The manual "Link" tap: exactly one login attempt and one fetch, never counted against the automatic budget.
    /// Credentials are stored only when the login succeeds. Returns the error, or nil once linked.
    @discardableResult
    func link(username: String, password: String, region: DexcomRegion) async -> DexcomShareError? {
        let creds = DexcomCredentials(username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        do {
            _ = try await login(creds, region: region)
        } catch {
            let e = error as? DexcomShareError ?? .server(code: "unknown")
            counters?.note(.dexcomError)
            return e
        }
        secrets.saveCredentials(creds)
        defaults.set(region.rawValue, forKey: DexcomPrefs.regionKey)
        defaults.set(false, forKey: DexcomPrefs.authBlockedKey)
        defaults.set(true, forKey: DexcomPrefs.enabledKey)
        isLinked = true
        lastError = nil
        failures = 0
        readings = []
        nextDue = .distantPast
        await fetch()
        return nil
    }

    /// The stored username, to prefill Settings when the account must be linked again. Read on demand from the
    /// Keychain, never cached or logged.
    func storedUsername() -> String? { secrets.loadCredentials()?.username }

    /// Forgets everything: Keychain entries, readings (memory and the on-device archive file), the blocked flag,
    /// and hides the card.
    func unlink() {
        loopTask?.cancel()
        loopTask = nil
        secrets.clearAll()
        archive.removeAll()
        readings = []
        lastFetch = nil
        lastError = nil
        failures = 0
        budget = DexcomLoginBudget()
        nextDue = nil
        isLinked = false
        defaults.set(false, forKey: DexcomPrefs.enabledKey)
        defaults.set(false, forKey: DexcomPrefs.authBlockedKey)
        refreshStatus()
    }

    // MARK: Pure helpers

    /// The request window: the full day on the first fetch, then just past the newest reading.
    static func window(now: Date, newest: Date?) -> (minutes: Int, maxCount: Int) {
        guard let newest else { return (DexcomShareClient.maxMinutes, DexcomShareClient.maxCount) }
        let since = Int((now.timeIntervalSince(newest) / 60).rounded(.up)) + queryMarginMinutes
        let minutes = min(max(since, 1), DexcomShareClient.maxMinutes)
        return (minutes, min(DexcomShareClient.maxCount, minutes / 5 + 1))
    }

    /// Merged by timestamp (a later copy of the same instant wins), oldest first, last 24 h only, at most 288.
    static func merge(_ old: [GlucoseReading], _ new: [GlucoseReading], now: Date) -> [GlucoseReading] {
        var byDate: [Date: GlucoseReading] = [:]
        for r in old { byDate[r.date] = r }
        for r in new { byDate[r.date] = r }
        let cutoff = now.addingTimeInterval(-retention)
        let kept = byDate.values.filter { $0.date >= cutoff }.sorted { $0.date < $1.date }
        return Array(kept.suffix(maxReadings))
    }

    /// The category name logged on a state change: never a value, never an account detail.
    static func category(_ status: DexcomCardStatus) -> String {
        switch status {
        case .fresh: return "fresh"
        case .delayed: return "delayed"
        case .notLinked: return "notLinked"
        case .unavailable(let r):
            switch r {
            case .invalidCredentials: return "invalidCredentials"
            case .accountLocked: return "accountLocked"
            case .offline: return "offline"
            case .noRecentData: return "noRecentData"
            case .serviceError: return "serviceError"
            case .signInRefused: return "signInRefused"
            }
        }
    }
}
