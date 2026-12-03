import XCTest
import Security
@testable import Strand

/// In-memory `DexcomSecretStore` for the store tests.
final class InMemoryDexcomSecretStore: DexcomSecretStore {
    var credentials: DexcomCredentials?
    var session: DexcomSession?

    init(credentials: DexcomCredentials? = nil, session: DexcomSession? = nil) {
        self.credentials = credentials
        self.session = session
    }

    func loadCredentials() -> DexcomCredentials? { credentials }
    func saveCredentials(_ credentials: DexcomCredentials) -> Bool { self.credentials = credentials; return true }
    func loadSession() -> DexcomSession? { session }
    func saveSession(_ session: DexcomSession) -> Bool { self.session = session; return true }
    func clearSession() { session = nil }
    func clearAll() { credentials = nil; session = nil }
}

final class DexcomCredentialStoreTests: XCTestCase {

    private let creds = DexcomCredentials(username: "publisher@example.com", password: "s3cret")
    private let session = DexcomSession(accountId: "11111111-2222-4333-8444-555555555555",
                                        sessionId: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", region: .ous)

    func testInMemoryDoubleClearAll() {
        let s = InMemoryDexcomSecretStore(credentials: creds, session: session)
        s.clearSession()
        XCTAssertNil(s.loadSession())
        XCTAssertEqual(s.loadCredentials(), creds)
        s.clearAll()
        XCTAssertNil(s.loadCredentials())
    }

    func testDefaultServiceName() {
        XCTAssertEqual(KeychainDexcomSecretStore.defaultService, "com.noop.dexcom")
    }

    /// Real Keychain round trip on the macOS test host, under a throwaway service so the real entries are never
    /// touched. Skipped (not failed) when the host has no usable Keychain, e.g. an unsigned CI runner.
    func testKeychainRoundTrip() throws {
        let store = KeychainDexcomSecretStore(service: "com.noop.dexcom.tests.\(UUID().uuidString)")
        defer { store.clearAll() }
        let status = store.writeStatus(creds)
        guard status == errSecSuccess else {
            throw XCTSkip("Keychain unavailable on this host (OSStatus \(status))")
        }
        XCTAssertEqual(store.loadCredentials(), creds)
        XCTAssertTrue(store.saveSession(session))
        XCTAssertEqual(store.loadSession(), session)

        let replaced = DexcomCredentials(username: "other", password: "new")
        XCTAssertTrue(store.saveCredentials(replaced))
        XCTAssertEqual(store.loadCredentials(), replaced)

        store.clearSession()
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.loadCredentials(), replaced)

        store.clearAll()
        XCTAssertNil(store.loadCredentials())
        XCTAssertNil(store.loadSession())
    }
}
