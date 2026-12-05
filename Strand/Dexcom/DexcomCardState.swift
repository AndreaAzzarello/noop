import Foundation

/// Why the card has nothing current to show. Warm-up, no active follower and a phone that is not uploading all
/// reach the app as the same empty answer, so they share `.noRecentData` and one message naming the three causes.
enum DexcomUnavailableReason: Equatable, Sendable {
    case invalidCredentials, accountLocked, offline, noRecentData, serviceError
    /// Share refused the account before a relaunch: `authBlocked` persists, which of the two account errors it was
    /// does not, so the card names the refusal without claiming a cause it cannot attribute.
    case signInRefused
}

enum DexcomCardStatus: Equatable, Sendable {
    case fresh
    /// The newest reading is older than `DexcomCardState.delayedAfter`.
    case delayed
    case unavailable(DexcomUnavailableReason)
    case notLinked
}

/// Pure decisions behind the glucose card: which status it shows and when the next request is due.
enum DexcomCardState {

    /// A reading older than this reads as delayed.
    static let delayedAfter: TimeInterval = 10 * 60
    /// The G7 cadence.
    static let cadence: TimeInterval = 5 * 60
    /// Upload slack after the next expected reading.
    static let uploadMargin: TimeInterval = 20
    /// Never ask more often than this.
    static let minInterval: TimeInterval = 60
    /// Waits after consecutive network or service failures: 1, 2, 5, 10, then 30 minutes.
    static let backoff: [TimeInterval] = [60, 120, 300, 600, 1800]

    static func reason(for error: DexcomShareError) -> DexcomUnavailableReason {
        switch error {
        case .invalidCredentials: return .invalidCredentials
        case .accountLocked: return .accountLocked
        case .offline, .timeout: return .offline
        case .noReadings: return .noRecentData
        case .sessionExpired, .server, .malformed: return .serviceError
        }
    }

    /// `lastError` is the outcome of the most recent request (nil after a success). An account error always wins,
    /// and so does the persisted `authBlocked` flag; any other failure is shown as it is, because a value that can no
    /// longer be refreshed should not look current.
    static func status(now: Date, readings: [GlucoseReading], lastError: DexcomShareError?, linked: Bool,
                       authBlocked: Bool = false) -> DexcomCardStatus {
        guard linked else { return .notLinked }
        if let lastError { return .unavailable(reason(for: lastError)) }
        if authBlocked { return .unavailable(.signInRefused) }
        guard let latest = readings.last else { return .unavailable(.noRecentData) }
        return now.timeIntervalSince(latest.date) > delayedAfter ? .delayed : .fresh
    }

    /// When to ask next, or nil to stop until the user acts (account errors).
    ///
    /// After a success: the next reading is due 5 min after the last one, plus 20 s of upload slack, never sooner
    /// than 60 s from now; once the newest reading is over 10 min old, every 5 min. After a failure: the backoff
    /// step for `failures` consecutive failures.
    static func nextFetch(now: Date, lastReading: Date?, failures: Int, lastError: DexcomShareError?) -> Date? {
        if let lastError {
            if lastError.isAccountError { return nil }
            let step = backoff[min(max(failures, 1), backoff.count) - 1]
            return now.addingTimeInterval(step)
        }
        guard let lastReading, now.timeIntervalSince(lastReading) <= delayedAfter else {
            return now.addingTimeInterval(cadence)
        }
        return max(lastReading.addingTimeInterval(cadence + uploadMargin), now.addingTimeInterval(minInterval))
    }
}

/// At most `limit` automatic logins in any `window`, counted in memory. A manual "Link" tap is not counted: it is
/// always exactly one attempt per tap.
struct DexcomLoginBudget: Equatable, Sendable {
    static let defaultLimit = 3
    static let defaultWindow: TimeInterval = 24 * 3600

    let limit: Int
    let window: TimeInterval
    private(set) var stamps: [Date] = []

    init(limit: Int = DexcomLoginBudget.defaultLimit, window: TimeInterval = DexcomLoginBudget.defaultWindow) {
        self.limit = limit
        self.window = window
    }

    func allows(now: Date) -> Bool {
        stamps.filter { now.timeIntervalSince($0) < window }.count < limit
    }

    mutating func record(now: Date) {
        stamps = stamps.filter { now.timeIntervalSince($0) < window } + [now]
    }
}

/// What the Data Sources card says about the Dexcom link: the same four states a user can tell apart.
enum DexcomSourceState: Equatable, Sendable {
    case notLinked
    case linked
    case delayed
    case error(DexcomUnavailableReason)
}

extension DexcomCardState {
    /// The Data Sources card's state, resolved from the status the Today card already uses, so the two screens
    /// cannot disagree. A feature that is switched off reads as not linked whatever the store holds.
    static func sourceState(enabled: Bool, status: DexcomCardStatus) -> DexcomSourceState {
        guard enabled else { return .notLinked }
        switch status {
        case .notLinked: return .notLinked
        case .fresh: return .linked
        case .delayed: return .delayed
        case .unavailable(let reason): return .error(reason)
        }
    }
}
