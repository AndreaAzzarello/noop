import Foundation
import Security

/// The publisher account's sign-in. The username is as private as the password: both live only in the Keychain.
struct DexcomCredentials: Codable, Equatable, Sendable {
    let username: String
    let password: String
}

/// Where the Dexcom secrets live. A protocol so the store and its tests run against an in-memory double.
protocol DexcomSecretStore: AnyObject {
    func loadCredentials() -> DexcomCredentials?
    @discardableResult func saveCredentials(_ credentials: DexcomCredentials) -> Bool
    func loadSession() -> DexcomSession?
    @discardableResult func saveSession(_ session: DexcomSession) -> Bool
    func clearSession()
    /// Removes the credentials and the session: what "Unlink" leaves behind is an empty Keychain entry set.
    func clearAll()
}

/// Keychain implementation, modelled on `AIKeyStore`: generic-password items under one service, readable after
/// the first unlock and only on this device (no iCloud Keychain sync, not carried into a device backup restore).
final class KeychainDexcomSecretStore: DexcomSecretStore {

    static let defaultService = "com.noop.dexcom"
    private static let credentialsAccount = "credentials"
    private static let sessionAccount = "session"

    private let service: String

    /// `service` is injectable so the Keychain round-trip test never touches the real entries.
    init(service: String = KeychainDexcomSecretStore.defaultService) {
        self.service = service
    }

    func loadCredentials() -> DexcomCredentials? { read(Self.credentialsAccount) }
    func saveCredentials(_ credentials: DexcomCredentials) -> Bool { write(credentials, account: Self.credentialsAccount) == errSecSuccess }
    func loadSession() -> DexcomSession? { read(Self.sessionAccount) }
    func saveSession(_ session: DexcomSession) -> Bool { write(session, account: Self.sessionAccount) == errSecSuccess }
    func clearSession() { delete(Self.sessionAccount) }

    func clearAll() {
        delete(Self.credentialsAccount)
        delete(Self.sessionAccount)
    }

    /// The raw Keychain status of a credentials write, for the round-trip test to tell "no Keychain here" from a bug.
    func writeStatus(_ credentials: DexcomCredentials) -> OSStatus { write(credentials, account: Self.credentialsAccount) }

    // MARK: Keychain

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func write<T: Encodable>(_ value: T, account: String) -> OSStatus {
        guard let data = try? JSONEncoder().encode(value) else { return errSecParam }
        delete(account)
        var attrs = query(account)
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attrs as CFDictionary, nil)
    }

    private func read<T: Decodable>(_ account: String) -> T? {
        var q = query(account)
        q[kSecReturnData as String] = kCFBooleanTrue
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
