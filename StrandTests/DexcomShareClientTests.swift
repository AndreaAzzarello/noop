import XCTest
@testable import Strand

final class DexcomShareClientTests: DexcomTestCase {

    private let session = DexcomSession(accountId: "11111111-2222-4333-8444-555555555555",
                                        sessionId: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", region: .ous)

    private func body(_ r: URLRequest) -> [String: String] {
        (try? JSONSerialization.jsonObject(with: r.httpBody ?? Data())) as? [String: String] ?? [:]
    }

    func testLoginRunsBothStepsAgainstTheRegionServer() async throws {
        let t = FakeDexcomTransport([.ok(FakeDexcomTransport.accountId), .ok(FakeDexcomTransport.sessionId)])
        let s = try await DexcomShareClient(transport: t).login(username: "u", password: "p", region: .ous)
        XCTAssertEqual(s, session)
        XCTAssertEqual(t.paths, ["AuthenticatePublisherAccount", "LoginPublisherAccountById"])
        let reqs = t.requests
        XCTAssertTrue(reqs.allSatisfy { $0.url?.host == "shareous1.dexcom.com" && $0.httpMethod == "POST" })
        XCTAssertEqual(body(reqs[0]), ["accountName": "u", "password": "p",
                                        "applicationId": "d89443d2-327c-4a6f-89e5-496bbb0317db"])
        XCTAssertEqual(body(reqs[1])["accountId"], session.accountId)
        XCTAssertEqual(reqs[0].value(forHTTPHeaderField: "User-Agent"), "NOOP")
        XCTAssertEqual(reqs[0].timeoutInterval, 15)
    }

    func testJapanUsesItsOwnServerAndApplicationId() async throws {
        let t = FakeDexcomTransport([.ok(FakeDexcomTransport.accountId), .ok(FakeDexcomTransport.sessionId)])
        _ = try await DexcomShareClient(transport: t).login(username: "u", password: "p", region: .jp)
        XCTAssertEqual(t.requests.first?.url?.host, "share.dexcom.jp")
        XCTAssertEqual(body(t.requests[0])["applicationId"], "d8665ade-9673-4e27-9ff6-92db4ce13d13")
    }

    func testZeroAccountIdIsInvalidCredentials() async {
        let t = FakeDexcomTransport([.ok("\"00000000-0000-0000-0000-000000000000\"")])
        do {
            _ = try await DexcomShareClient(transport: t).login(username: "u", password: "p", region: .us)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? DexcomShareError, .invalidCredentials)
        }
        XCTAssertEqual(t.requests.count, 1)
    }

    func testWrongPasswordErrorBodyIsNotRetried() async {
        let t = FakeDexcomTransport([.status(500, #"{"Code":"AccountPasswordInvalid","Message":"bad"}"#)])
        do {
            _ = try await DexcomShareClient(transport: t).login(username: "u", password: "p", region: .us)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? DexcomShareError, .invalidCredentials)
        }
        XCTAssertEqual(t.requests.count, 1)
    }

    func testReadingsQueryIsClampedAndCarriesTheSession() async throws {
        let t = FakeDexcomTransport([.ok(FakeDexcomTransport.readingsBody([(1_700_000_000, 120)]))])
        let r = try await DexcomShareClient(transport: t).readings(session: session, minutes: 5000, maxCount: 999)
        XCTAssertEqual(r.map(\.mgdl), [120])
        let items = URLComponents(url: t.requests[0].url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value!) }),
                       ["sessionId": session.sessionId, "minutes": "1440", "maxCount": "288"])
        XCTAssertEqual(t.paths, ["ReadPublisherLatestGlucoseValues"])
    }

    func testExpiredSessionReloginsOnceAndRetriesOnce() async throws {
        let t = FakeDexcomTransport([
            .status(500, #"{"Code":"SessionIdNotFound"}"#),
            .ok(FakeDexcomTransport.sessionId2),
            .ok(FakeDexcomTransport.readingsBody([(1_700_000_000, 130)])),
        ])
        let r = try await DexcomShareClient(transport: t)
            .fetch(session: session, password: "p", minutes: 10, maxCount: 2, mayRelogin: { true })
        XCTAssertTrue(r.didRelogin)
        XCTAssertEqual(r.session.sessionId, "99999999-bbbb-4ccc-8ddd-eeeeeeeeeeee")
        XCTAssertEqual(r.session.accountId, session.accountId)
        XCTAssertEqual(r.readings.map(\.mgdl), [130])
        XCTAssertEqual(t.paths, ["ReadPublisherLatestGlucoseValues", "LoginPublisherAccountById",
                                 "ReadPublisherLatestGlucoseValues"])
    }

    func testExpiredSessionTwiceDoesNotLoop() async {
        let t = FakeDexcomTransport([
            .status(500, #"{"Code":"SessionNotValid"}"#),
            .ok(FakeDexcomTransport.sessionId2),
            .status(500, #"{"Code":"SessionNotValid"}"#),
        ])
        do {
            _ = try await DexcomShareClient(transport: t)
                .fetch(session: session, password: "p", minutes: 10, maxCount: 2, mayRelogin: { true })
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? DexcomShareError, .sessionExpired)
        }
        XCTAssertEqual(t.requests.count, 3)
    }

    func testExpiredSessionWithoutBudgetDoesNotLogin() async {
        let t = FakeDexcomTransport([.status(500, #"{"Code":"SessionIdNotFound"}"#)])
        do {
            _ = try await DexcomShareClient(transport: t)
                .fetch(session: session, password: "p", minutes: 10, maxCount: 2, mayRelogin: { false })
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? DexcomShareError, .sessionExpired)
        }
        XCTAssertEqual(t.requests.count, 1)
    }

    func testReloginWithWrongPasswordStopsThere() async {
        let t = FakeDexcomTransport([
            .status(500, #"{"Code":"SessionIdNotFound"}"#),
            .status(500, #"{"Code":"SSO_AuthenticateMaxAttemptsExceeded"}"#),
        ])
        do {
            _ = try await DexcomShareClient(transport: t)
                .fetch(session: session, password: "p", minutes: 10, maxCount: 2, mayRelogin: { true })
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? DexcomShareError, .accountLocked)
        }
        XCTAssertEqual(t.requests.count, 2)
    }

    func testTransportFailuresMap() async {
        for (code, expected) in [(URLError.Code.notConnectedToInternet, DexcomShareError.offline),
                                 (.timedOut, .timeout),
                                 (.badServerResponse, .server(code: "URLError\(URLError.Code.badServerResponse.rawValue)"))] {
            let t = FakeDexcomTransport([.failure(code)])
            do {
                _ = try await DexcomShareClient(transport: t).readings(session: session, minutes: 10, maxCount: 2)
                XCTFail("expected an error")
            } catch {
                XCTAssertEqual(error as? DexcomShareError, expected)
            }
        }
    }

    func testNonJSONServerErrorAndHTTPFailure() async {
        let t = FakeDexcomTransport([.ok("<html>maintenance</html>"), .status(503, "")])
        let client = DexcomShareClient(transport: t)
        do { _ = try await client.readings(session: session, minutes: 10, maxCount: 2); XCTFail() } catch {
            XCTAssertEqual(error as? DexcomShareError, .malformed)
        }
        do { _ = try await client.readings(session: session, minutes: 10, maxCount: 2); XCTFail() } catch {
            XCTAssertEqual(error as? DexcomShareError, .server(code: "HTTP503"))
        }
    }

    func testRealTransportRefusesTheNetworkUnderTests() async {
        final class Flag: @unchecked Sendable { var hit = false }
        let flag = Flag()
        URLSessionDexcomTransport.unitTestTrap = { flag.hit = true }
        do {
            _ = try await URLSessionDexcomTransport().send(URLRequest(url: DexcomRegion.ous.baseURL))
            XCTFail("expected an error")
        } catch {}
        XCTAssertTrue(flag.hit)
    }
}
