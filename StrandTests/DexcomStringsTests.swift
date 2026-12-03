import XCTest
@testable import Strand

/// The Dexcom copy lives in the Fork table. An interpolated `String(localized:)` compiles to a key with `%lld` /
/// `%@` / `%%`, and a key spelled differently in the catalog silently falls back to English: this resolves the
/// compiled Italian table directly, so such a mismatch fails here instead of on a phone.
final class DexcomStringsTests: XCTestCase {

    private func italianForkBundle() throws -> Bundle {
        let hosts = [Bundle.main, Bundle(for: DexcomGlucoseStore.self)]
        for host in hosts {
            if let path = host.path(forResource: "it", ofType: "lproj"), let bundle = Bundle(path: path),
               bundle.path(forResource: "Fork", ofType: "strings") != nil {
                return bundle
            }
        }
        throw XCTSkip("No compiled Italian Fork table in the test host")
    }

    func testInterpolatedKeysResolveInItalian() throws {
        let it = try italianForkBundle()
        let expected: [String: String] = [
            "Glucose %@": "Glicemia %@",
            "Last %lld hours: no readings": "Ultime %lld ore: nessuna lettura",
            "Last %lld hours: minimum %@, maximum %@, %lld%% in range":
                "Ultime %1$lld ore: minimo %2$@, massimo %3$@, %4$lld%% nell'intervallo",
            "at %@ · %@": "alle %1$@ · %2$@",
            "%lld h": "%lld h",
        ]
        for (key, value) in expected {
            XCTAssertEqual(it.localizedString(forKey: key, value: "MISSING", table: "Fork"), value, key)
        }
    }

    func testPlainKeysResolveInItalian() throws {
        let it = try italianForkBundle()
        for key in ["Glucose", "Updated", "Delayed", "Unavailable", "steady", "Low", "High", "Dexcom glucose",
                    "Outside the US", "Network unavailable.", "Dexcom service unavailable.",
                    "Dexcom refused the sign-in. Link the account again in Settings."] {
            XCTAssertNotEqual(it.localizedString(forKey: key, value: "MISSING", table: "Fork"), "MISSING", key)
        }
    }
}
