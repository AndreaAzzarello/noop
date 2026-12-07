import XCTest
@testable import Strand

@MainActor
final class DexcomGlucoseStoreTests: DexcomTestCase {

    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_700_000_000)
    }

    // XCTest builds a fresh instance per test, so these start clean for every test.
    private let clock = Clock()
    private let defaults = UserDefaults(suiteName: "DexcomGlucoseStoreTests.\(UUID().uuidString)")!
    private let secrets = InMemoryDexcomSecretStore()
    private let transport = FakeDexcomTransport()
    private let creds = DexcomCredentials(username: "publisher", password: "pw")
    private let archiveDir = FileManager.default.temporaryDirectory.appendingPathComponent("DexcomStoreTests-\(UUID().uuidString)")
    private lazy var archive = DexcomReadingArchive(directory: archiveDir)

    override func tearDown() {
        try? FileManager.default.removeItem(at: archiveDir)
        super.tearDown()
    }

    private func makeStore(sleeper: ((Date) async throws -> Void)? = nil, counters: ForkEnergyCounters? = nil) -> DexcomGlucoseStore {
        let c = clock
        return DexcomGlucoseStore(client: DexcomShareClient(transport: transport), secrets: secrets, defaults: defaults,
                                  clock: { c.now }, sleeper: sleeper, counters: counters, archive: archive)
    }

    private func t(_ minutesAgo: Double) -> TimeInterval { clock.now.timeIntervalSince1970 - minutesAgo * 60 }

    private func linkedStore(rows: [(TimeInterval, Int)]) async -> DexcomGlucoseStore {
        transport.enqueue(.ok(FakeDexcomTransport.accountId), .ok(FakeDexcomTransport.sessionId),
                          .ok(FakeDexcomTransport.readingsBody(rows)))
        let store = makeStore()
        let error = await store.link(username: " publisher ", password: "pw", region: .ous)
        XCTAssertNil(error)
        return store
    }

    // MARK: Pure helpers

    func testMergeDedupsPrunesAndCaps() {
        let now = clock.now
        let old = [GlucoseReading(date: now.addingTimeInterval(-25 * 3600), mgdl: 90, trend: .flat),
                   GlucoseReading(date: now.addingTimeInterval(-600), mgdl: 100, trend: .flat)]
        let new = [GlucoseReading(date: now.addingTimeInterval(-600), mgdl: 101, trend: .singleUp),
                   GlucoseReading(date: now.addingTimeInterval(-300), mgdl: 110, trend: .flat)]
        let merged = DexcomGlucoseStore.merge(old, new, now: now)
        XCTAssertEqual(merged.map(\.mgdl), [101, 110])

        let many = (0..<400).map { GlucoseReading(date: now.addingTimeInterval(Double(-$0) * 60), mgdl: $0, trend: .flat) }
        let capped = DexcomGlucoseStore.merge([], many, now: now)
        XCTAssertEqual(capped.count, 288)
        XCTAssertEqual(capped.last?.mgdl, 0, "the newest readings are kept")
        XCTAssertEqual(capped, capped.sorted { $0.date < $1.date })
    }

    func testRequestWindow() {
        let now = clock.now
        XCTAssertEqual(DexcomGlucoseStore.window(now: now, newest: nil).minutes, 1440)
        XCTAssertEqual(DexcomGlucoseStore.window(now: now, newest: nil).maxCount, 288)
        let w = DexcomGlucoseStore.window(now: now, newest: now.addingTimeInterval(-330))
        XCTAssertEqual(w.minutes, 11)
        XCTAssertEqual(w.maxCount, 3)
        XCTAssertEqual(DexcomGlucoseStore.window(now: now, newest: now.addingTimeInterval(-3 * 86400)).minutes, 1440)
    }

    // MARK: Link

    func testLinkStoresCredentialsFetchesADayAndEnables() async {
        let store = await linkedStore(rows: [(t(7), 120), (t(2), 125)])
        XCTAssertEqual(secrets.credentials, creds)
        XCTAssertNotNil(secrets.session)
        XCTAssertTrue(store.isLinked)
        XCTAssertTrue(DexcomPrefs.enabled(defaults))
        XCTAssertEqual(DexcomPrefs.region(defaults), .ous)
        XCTAssertEqual(store.readings.map(\.mgdl), [120, 125])
        XCTAssertEqual(store.status, .fresh)
        let query = URLComponents(url: transport.requests[2].url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertTrue(query.contains(URLQueryItem(name: "minutes", value: "1440")))
    }

    func testFailedLinkStoresNothing() async {
        transport.enqueue(.status(500, #"{"Code":"AccountPasswordInvalid"}"#))
        let store = makeStore()
        let error = await store.link(username: "publisher", password: "bad", region: .ous)
        XCTAssertEqual(error, .invalidCredentials)
        XCTAssertNil(secrets.credentials)
        XCTAssertFalse(store.isLinked)
        XCTAssertFalse(DexcomPrefs.enabled(defaults))
        XCTAssertEqual(transport.requests.count, 1)
    }

    // MARK: Refresh cadence

    func testFetchIfDueWaitsForTheNextReadingThenAsksIncrementally() async {
        let store = await linkedStore(rows: [(t(2), 120)])
        await store.fetchIfDue()
        XCTAssertEqual(transport.requests.count, 3, "not due yet")

        clock.now = clock.now.addingTimeInterval(200)   // past last + 5 min + 20 s
        transport.enqueue(.ok(FakeDexcomTransport.readingsBody([(t(0), 130)])))
        await store.fetchIfDue()
        XCTAssertEqual(transport.requests.count, 4)
        let query = URLComponents(url: transport.requests[3].url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertTrue(query.contains(URLQueryItem(name: "minutes", value: "11")))
        XCTAssertEqual(store.readings.map(\.mgdl), [120, 130])
    }

    func testEmptyIncrementalAnswerKeepsReadings() async {
        let store = await linkedStore(rows: [(t(2), 120)])
        clock.now = clock.now.addingTimeInterval(200)
        transport.enqueue(.ok("[]"))
        await store.fetchIfDue()
        XCTAssertEqual(store.readings.map(\.mgdl), [120])
        XCTAssertNil(store.lastError)
    }

    func testOfflineBacksOffThenRecovers() async {
        let store = await linkedStore(rows: [(t(2), 120)])
        clock.now = clock.now.addingTimeInterval(200)
        transport.enqueue(.failure(.notConnectedToInternet))
        await store.fetchIfDue()
        XCTAssertEqual(store.status, .unavailable(.offline))
        XCTAssertEqual(store.nextDue, clock.now.addingTimeInterval(60))
        XCTAssertEqual(store.readings.count, 1, "readings survive a failure")

        clock.now = clock.now.addingTimeInterval(60)
        transport.enqueue(.ok(FakeDexcomTransport.readingsBody([(t(0), 140)])))
        await store.fetchIfDue()
        XCTAssertEqual(store.status, .fresh)
    }

    // MARK: Account errors

    func testAccountErrorStopsAndSurvivesRelaunch() async {
        let store = await linkedStore(rows: [(t(2), 120)])
        clock.now = clock.now.addingTimeInterval(200)
        transport.enqueue(.status(500, #"{"Code":"SessionIdNotFound"}"#),
                          .status(500, #"{"Code":"AccountPasswordInvalid"}"#))
        await store.fetchIfDue()
        XCTAssertEqual(store.status, .unavailable(.invalidCredentials))
        XCTAssertTrue(DexcomPrefs.authBlocked(defaults))
        XCTAssertNil(store.nextDue)
        let count = transport.requests.count

        clock.now = clock.now.addingTimeInterval(3 * 3600)
        await store.fetchIfDue()
        let relaunched = makeStore()
        await relaunched.fetchIfDue()
        XCTAssertEqual(transport.requests.count, count, "no request after an account error, even after a relaunch")
        XCTAssertNil(relaunched.nextDue)
        XCTAssertEqual(relaunched.status, .unavailable(.signInRefused), "the cause is not known after a relaunch")
        XCTAssertEqual(relaunched.storedUsername(), "publisher")
    }

    func testAutomaticLoginsAreCappedAtThreeADay() async {
        let store = await linkedStore(rows: [(t(2), 120)])
        for _ in 0..<3 {
            clock.now = clock.now.addingTimeInterval(600)
            transport.enqueue(.status(500, #"{"Code":"SessionIdNotFound"}"#), .ok(FakeDexcomTransport.sessionId2),
                              .ok(FakeDexcomTransport.readingsBody([(t(0), 120)])))
            await store.fetchIfDue()
        }
        XCTAssertEqual(transport.paths.filter { $0 == "LoginPublisherAccountById" }.count, 4, "link + 3 automatic")

        clock.now = clock.now.addingTimeInterval(600)
        transport.enqueue(.status(500, #"{"Code":"SessionIdNotFound"}"#))
        await store.fetchIfDue()
        XCTAssertEqual(transport.paths.filter { $0 == "LoginPublisherAccountById" }.count, 4, "the fourth is refused")
        XCTAssertEqual(store.status, .unavailable(.serviceError))
        XCTAssertNil(secrets.session)

        // Still within the day: the next attempts make no request at all.
        let count = transport.requests.count
        clock.now = clock.now.addingTimeInterval(1800)
        await store.fetchIfDue()
        XCTAssertEqual(transport.requests.count, count)
    }

    // MARK: Unlink

    func testUnlinkClearsEverything() async {
        let store = await linkedStore(rows: [(t(2), 120)])
        defaults.set(true, forKey: DexcomPrefs.authBlockedKey)
        store.unlink()
        XCTAssertNil(secrets.credentials)
        XCTAssertNil(secrets.session)
        XCTAssertTrue(store.readings.isEmpty)
        XCTAssertFalse(store.isLinked)
        XCTAssertFalse(DexcomPrefs.enabled(defaults))
        XCTAssertFalse(DexcomPrefs.authBlocked(defaults))
        XCTAssertEqual(store.status, .notLinked)
        XCTAssertNil(store.lastFetch)
        let count = transport.requests.count
        await store.fetchIfDue()
        XCTAssertEqual(transport.requests.count, count)
    }

    func testUnlinkDeletesTheArchiveFile() async {
        let store = await linkedStore(rows: [(t(7), 120), (t(2), 125)])
        XCTAssertEqual(archive.readings().map(\.mgdl), [120, 125])
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.fileURL.path))
        store.unlink()
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.fileURL.path))
        XCTAssertTrue(archive.readings().isEmpty)
    }

    func testRelaunchAsksOnlyForWhatTheArchiveIsMissing() async {
        _ = await linkedStore(rows: [(t(7), 120), (t(2), 125)])
        let requestsBefore = transport.requests.count
        clock.now = clock.now.addingTimeInterval(1200)
        let relaunched = makeStore()
        XCTAssertTrue(relaunched.readings.isEmpty, "memory starts empty after a relaunch")
        transport.enqueue(.ok(FakeDexcomTransport.readingsBody([(t(0), 130)])))
        await relaunched.fetchIfDue()
        XCTAssertEqual(transport.requests.count, requestsBefore + 1, "one request, no extra ones for the archive")
        let query = URLComponents(url: transport.requests.last!.url!, resolvingAgainstBaseURL: false)!.queryItems!
        // Newest archived reading is 22 min old at fetch time: 22 + 5 margin, not the full 1440.
        XCTAssertTrue(query.contains(URLQueryItem(name: "minutes", value: "27")))
        XCTAssertEqual(archive.readings().map(\.mgdl), [120, 125, 130])
    }

    // MARK: Catch-up

    func testCatchUpRespectsFifteenMinutesAndNeverDoubles() async {
        let store = await linkedStore(rows: [(t(2), 120)])
        let base = transport.requests.count
        clock.now = clock.now.addingTimeInterval(600)
        await store.catchUpIfStale()
        XCTAssertEqual(transport.requests.count, base, "the last fetch is under 15 min old")

        clock.now = clock.now.addingTimeInterval(400)   // 16 min 40 s after the link
        transport.enqueue(.ok(FakeDexcomTransport.readingsBody([(t(0), 130)])))
        async let first: Void = store.catchUpIfStale()
        async let second: Void = store.catchUpIfStale()
        _ = await (first, second)
        XCTAssertEqual(transport.requests.count, base + 1, "two simultaneous catch-ups make one request")

        await store.catchUpIfStale()
        XCTAssertEqual(transport.requests.count, base + 1, "and none right after")
    }

    func testCatchUpBooksOnlyTheRowCountAndSpanOfItsNewestAnswerWithReadings() async {
        let utc = TimeZone(identifier: "UTC")!
        let counters = ForkEnergyCounters(fileURL: nil, timeZone: utc)
        transport.enqueue(.ok(FakeDexcomTransport.accountId), .ok(FakeDexcomTransport.sessionId),
                          .ok(FakeDexcomTransport.readingsBody([(t(2), 120)])))
        let store = makeStore(counters: counters)
        let error = await store.link(username: "publisher", password: "pw", region: .ous)
        XCTAssertNil(error)
        func probe() -> [String: Int] {
            // Hours oldest first, as `report` folds them: the third answer lands in the next hour (23:03 UTC),
            // and a Dictionary's own order is random per process.
            counters.snapshot().sorted { $0.key < $1.key }.reduce(into: [:]) { acc, entry in
                for key in ["dexcomCatchUpRows", "dexcomCatchUpSpanMin"] { if let v = entry.value[key] { acc[key] = v } }
            }
        }
        XCTAssertTrue(probe().isEmpty, "the link's own request is not a catch-up")

        clock.now = clock.now.addingTimeInterval(1000)
        transport.enqueue(.ok(FakeDexcomTransport.readingsBody([(t(20), 100), (t(10), 110), (t(0), 120)])))
        await store.catchUpIfStale()
        XCTAssertEqual(probe(), ["dexcomCatchUpRows": 3, "dexcomCatchUpSpanMin": 20])

        clock.now = clock.now.addingTimeInterval(1000)
        transport.enqueue(.ok(FakeDexcomTransport.readingsBody([])))
        await store.catchUpIfStale()
        XCTAssertEqual(probe(), ["dexcomCatchUpRows": 3, "dexcomCatchUpSpanMin": 20], "an empty answer keeps the last values")

        clock.now = clock.now.addingTimeInterval(1000)
        transport.enqueue(.ok(FakeDexcomTransport.readingsBody([(t(0), 130)])))
        await store.catchUpIfStale()
        XCTAssertEqual(probe(), ["dexcomCatchUpRows": 1, "dexcomCatchUpSpanMin": 0], "the newest answer replaces, never adds")
    }

    func testCatchUpDoesNothingWhenNotLinkedOrBlocked() async {
        let store = makeStore()
        await store.catchUpIfStale()
        XCTAssertTrue(transport.requests.isEmpty)

        let linked = await linkedStore(rows: [(t(2), 120)])
        defaults.set(true, forKey: DexcomPrefs.authBlockedKey)
        let count = transport.requests.count
        clock.now = clock.now.addingTimeInterval(3600)
        await linked.catchUpIfStale()
        XCTAssertEqual(transport.requests.count, count)
    }

    func testNotLinkedStoreMakesNoRequest() async {
        let store = makeStore()
        await store.fetchIfDue()
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertEqual(store.status, .notLinked)
    }

    // MARK: Loop

    func testTwoRunnersShareOneLoop() async {
        secrets.credentials = creds
        secrets.session = DexcomSession(accountId: "11111111-2222-4333-8444-555555555555",
                                        sessionId: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", region: .ous)
        transport.enqueue(.ok(FakeDexcomTransport.readingsBody([(t(2), 120)])),
                          .ok(FakeDexcomTransport.readingsBody([(t(-3), 125)])))
        let done = expectation(description: "loop stopped")
        let c = clock
        var sleeps = 0
        let store = makeStore(sleeper: { due in
            sleeps += 1
            if sleeps == 2 { done.fulfill(); throw CancellationError() }
            c.now = due
        })
        let a = Task { await store.run() }
        let b = Task { await store.run() }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(transport.paths, ["ReadPublisherLatestGlucoseValues", "ReadPublisherLatestGlucoseValues"],
                       "one loop, not one per runner")
        a.cancel(); b.cancel()
        await a.value
        await b.value
    }
}
