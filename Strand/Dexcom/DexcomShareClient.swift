import Foundation

/// The one seam between the Share client and the network, so tests drive every path with canned responses.
protocol DexcomHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// The real transport: an ephemeral session (no cookies, no URL cache, nothing on disk), a 15 s timeout, and no
/// waiting for connectivity, so an offline phone fails fast and the caller's backoff takes over.
struct URLSessionDexcomTransport: DexcomHTTPTransport {

    /// Test trap: unit tests install an `XCTFail` here. Under XCTest the real transport never opens a socket,
    /// trap installed or not.
    nonisolated(unsafe) static var unitTestTrap: (@Sendable () -> Void)?

    static let timeout: TimeInterval = 15

    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = Self.timeout
        cfg.timeoutIntervalForResource = Self.timeout
        cfg.waitsForConnectivity = false
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            Self.unitTestTrap?()
            throw URLError(.notConnectedToInternet)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

/// What a successful login leaves behind. Kept in the Keychain so a relaunch reuses it instead of signing in again.
struct DexcomSession: Codable, Equatable, Sendable {
    let accountId: String
    let sessionId: String
    let region: DexcomRegion
}

/// Dexcom Share client (publisher account). Never logs, never retries an account error, and retries a session
/// error exactly once after one new login.
actor DexcomShareClient {

    struct FetchResult: Equatable, Sendable {
        let readings: [GlucoseReading]
        /// The session that produced the readings: the same one, or the new one when the old had expired.
        let session: DexcomSession
        let didRelogin: Bool
    }

    static let maxMinutes = 1440
    static let maxCount = 288

    private let transport: DexcomHTTPTransport

    init(transport: DexcomHTTPTransport = URLSessionDexcomTransport()) {
        self.transport = transport
    }

    /// Full sign-in: username to account id, then account id to session id.
    func login(username: String, password: String, region: DexcomRegion) async throws -> DexcomSession {
        let accountData = try await post(region: region, path: "General/AuthenticatePublisherAccount", body: [
            "accountName": username, "password": password, "applicationId": region.applicationId,
        ])
        let accountId = try Self.uuid(accountData)
        return try await login(accountId: accountId, password: password, region: region)
    }

    /// Session renewal from a known account id (one request instead of two).
    func login(accountId: String, password: String, region: DexcomRegion) async throws -> DexcomSession {
        let sessionData = try await post(region: region, path: "General/LoginPublisherAccountById", body: [
            "accountId": accountId, "password": password, "applicationId": region.applicationId,
        ])
        return DexcomSession(accountId: accountId, sessionId: try Self.uuid(sessionData), region: region)
    }

    func readings(session: DexcomSession, minutes: Int, maxCount: Int) async throws -> [GlucoseReading] {
        let data = try await post(region: session.region, path: "Publisher/ReadPublisherLatestGlucoseValues", query: [
            URLQueryItem(name: "sessionId", value: session.sessionId),
            URLQueryItem(name: "minutes", value: String(min(max(minutes, 1), Self.maxMinutes))),
            URLQueryItem(name: "maxCount", value: String(min(max(maxCount, 1), Self.maxCount))),
        ], body: [:])
        return try DexcomShareParser.parseReadings(data)
    }

    /// Readings with the session-expiry recovery: on `sessionExpired`, one login from the stored account id and
    /// one retry. `mayRelogin` is asked right before that login and only then, so the caller can count it against its
    /// automatic-login budget; a false answer rethrows `sessionExpired`. Account errors and every other failure are
    /// thrown as they are.
    func fetch(session: DexcomSession, password: String, minutes: Int, maxCount: Int,
               mayRelogin: @Sendable () async -> Bool) async throws -> FetchResult {
        do {
            let r = try await readings(session: session, minutes: minutes, maxCount: maxCount)
            return FetchResult(readings: r, session: session, didRelogin: false)
        } catch DexcomShareError.sessionExpired {
            guard await mayRelogin() else { throw DexcomShareError.sessionExpired }
            let fresh = try await login(accountId: session.accountId, password: password, region: session.region)
            let r = try await readings(session: fresh, minutes: minutes, maxCount: maxCount)
            return FetchResult(readings: r, session: fresh, didRelogin: true)
        }
    }

    // MARK: Plumbing

    private func post(region: DexcomRegion, path: String, query: [URLQueryItem] = [],
                      body: [String: String]) async throws -> Data {
        var components = URLComponents(url: region.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!, timeoutInterval: URLSessionDexcomTransport.timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("NOOP", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as URLError {
            throw Self.map(error)
        }
        guard (200..<300).contains(response.statusCode) else {
            if let e = DexcomShareParser.parseError(data) { throw DexcomShareError(serverCode: e.code, message: e.message) }
            throw DexcomShareError.server(code: "HTTP\(response.statusCode)")
        }
        return data
    }

    /// A login answer: a UUID, the all-zero UUID (refused: invalid credentials), or an error body.
    private static func uuid(_ data: Data) throws -> String {
        if let id = DexcomShareParser.parseUUID(data) { return id }
        if let e = DexcomShareParser.parseError(data) { throw DexcomShareError(serverCode: e.code, message: e.message) }
        let raw = (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) as? String
        if raw == DexcomShareParser.zeroUUID { throw DexcomShareError.invalidCredentials }
        throw DexcomShareError.malformed
    }

    static func map(_ error: URLError) -> Error {
        switch error.code {
        case .timedOut:
            return DexcomShareError.timeout
        case .cancelled:
            return CancellationError()
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            return DexcomShareError.offline
        default:
            return DexcomShareError.server(code: "URLError\(error.code.rawValue)")
        }
    }
}
