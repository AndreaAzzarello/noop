import Foundation

// fork: Dexcom Share (unofficial, informational only). Shared target so the pure parts are unit-tested on the macOS
// host; the only UI that reaches it is iOS-only.

/// The Dexcom Share server a publisher account lives on. The account is bound to one region, so a wrong region
/// reads as invalid credentials rather than as a network failure.
enum DexcomRegion: String, CaseIterable, Codable, Sendable {
    case us, ous, jp

    var baseURL: URL {
        switch self {
        case .us:  return URL(string: "https://share2.dexcom.com/ShareWebServices/Services/")!
        case .ous: return URL(string: "https://shareous1.dexcom.com/ShareWebServices/Services/")!
        case .jp:  return URL(string: "https://share.dexcom.jp/ShareWebServices/Services/")!
        }
    }

    var applicationId: String {
        switch self {
        case .us, .ous: return "d89443d2-327c-4a6f-89e5-496bbb0317db"
        case .jp:       return "d8665ade-9673-4e27-9ff6-92db4ce13d13"
        }
    }

    /// The device's region picks the default: US and Japan have their own servers, everything else (Europe
    /// included) is "outside US". Only a starting point: the user can always change it.
    static func `default`(for locale: Locale) -> DexcomRegion {
        switch locale.region?.identifier.uppercased() {
        case "US": return .us
        case "JP": return .jp
        default:   return .ous
        }
    }
}

/// The trend arrow Share sends next to each reading. Share sends a name (`"Flat"`), older payloads a number
/// (`4`), and some clients spell the names with spaces or capitals (`"NOT COMPUTABLE"`); all are accepted.
enum DexcomTrend: String, CaseIterable, Sendable {
    case none, doubleUp, singleUp, fortyFiveUp, flat, fortyFiveDown, singleDown, doubleDown, notComputable, rateOutOfRange

    /// Tolerant parse: case-insensitive, spaces/underscores/dashes ignored. Anything unknown is `.notComputable`,
    /// which shows no arrow, never a wrong one.
    init(share raw: String) {
        let folded = raw.lowercased().filter { $0.isLetter || $0.isNumber }
        if let n = Int(folded) { self.init(shareNumber: n); return }
        self = Self.allCases.first { $0.rawValue.lowercased() == folded } ?? .notComputable
    }

    /// The numeric form (0 = none ... 9 = rate out of range), in the order Share defines it.
    init(shareNumber n: Int) {
        self = Self.allCases.indices.contains(n) ? Self.allCases[n] : .notComputable
    }

    /// SF Symbol for the arrow, or nil when there is no direction to show.
    var symbolName: String? {
        switch self {
        case .doubleUp, .singleUp: return "arrow.up"
        case .fortyFiveUp:         return "arrow.up.right"
        case .flat:                return "arrow.right"
        case .fortyFiveDown:       return "arrow.down.right"
        case .singleDown, .doubleDown: return "arrow.down"
        case .none, .notComputable, .rateOutOfRange: return nil
        }
    }

    /// How many copies of `symbolName` to draw: the double arrows are two side by side.
    var symbolCount: Int {
        switch self {
        case .doubleUp, .doubleDown: return 2
        default: return symbolName == nil ? 0 : 1
        }
    }

    /// Spoken direction for VoiceOver, or nil when there is none to announce.
    var accessibilityLabel: String? {
        switch self {
        case .doubleUp:      return String(localized: "rising quickly", table: "Fork", comment: "VoiceOver: glucose trend, double up arrow.")
        case .singleUp:      return String(localized: "rising", table: "Fork", comment: "VoiceOver: glucose trend, up arrow.")
        case .fortyFiveUp:   return String(localized: "rising slowly", table: "Fork", comment: "VoiceOver: glucose trend, 45-degree up arrow.")
        case .flat:          return String(localized: "steady", table: "Fork", comment: "VoiceOver: glucose trend, flat arrow.")
        case .fortyFiveDown: return String(localized: "falling slowly", table: "Fork", comment: "VoiceOver: glucose trend, 45-degree down arrow.")
        case .singleDown:    return String(localized: "falling", table: "Fork", comment: "VoiceOver: glucose trend, down arrow.")
        case .doubleDown:    return String(localized: "falling quickly", table: "Fork", comment: "VoiceOver: glucose trend, double down arrow.")
        case .none, .notComputable, .rateOutOfRange: return nil
        }
    }
}

/// One CGM reading as Share reports it. Values stay in mg/dL, the unit Share sends; mmol/L is display only.
struct GlucoseReading: Hashable, Sendable {
    let date: Date
    let mgdl: Int
    let trend: DexcomTrend
}

/// Everything the Share path can fail with, already sorted by what the app should do about it.
enum DexcomShareError: Error, Equatable, Sendable {
    /// Wrong username/password or wrong region. Never retried automatically.
    case invalidCredentials
    /// Too many sign-in attempts. Never retried automatically.
    case accountLocked
    /// The session id is no longer valid: one new login and one retry.
    case sessionExpired
    case offline
    case timeout
    /// Any other error code the service returned (`InvalidArgument`, unknown codes, HTTP failures).
    case server(code: String)
    /// A response that is not what Share sends (not JSON, wrong shape).
    case malformed
    /// A successful answer with no readings in it.
    case noReadings

    /// The two errors that must stop every automatic attempt until the user acts.
    var isAccountError: Bool { self == .invalidCredentials || self == .accountLocked }

    /// Maps a Share `{Code, Message}` error body to what it means for the app.
    init(serverCode code: String, message: String?) {
        switch code {
        case "SessionIdNotFound", "SessionNotValid":
            self = .sessionExpired
        case "AccountPasswordInvalid":
            self = .invalidCredentials
        case "SSO_AuthenticateMaxAttemptsExceeded":
            self = .accountLocked
        case "SSO_InternalError" where (message ?? "").localizedCaseInsensitiveContains("Cannot Authenticate"):
            self = .invalidCredentials
        default:
            self = .server(code: code)
        }
    }
}
