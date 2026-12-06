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
            "%@ at %@": "%1$@ alle %2$@",
            "+%lld min after the end": "+%lld min dalla fine",
            "Partial data: %lld%% of the expected readings. Gaps stay empty, nothing is filled in.":
                "Dati parziali: %lld%% delle letture attese. I buchi restano vuoti, nulla viene interpolato.",
            "Glucose from %@ to %@: minimum %@ at %@, maximum %@ at %@, %@, data %lld%%":
                "Glicemia da %1$@ a %2$@: minimo %3$@ alle %4$@, massimo %5$@ alle %6$@, %7$@, dati %8$lld%%",
            "Incomplete data (%lld%%)": "Dati incompleti (%lld%%)",
            "Not enough data: %lld readings between %@ and %@, at least %lld are needed.":
                "Dati insufficienti: %1$lld letture tra le %2$@ e le %3$@, ne servono almeno %4$lld.",
            "Last night %@ to %@: %lld%% in range, minimum %@, maximum %@, variability %lld%%, data %lld%%":
                "Stanotte dalle %1$@ alle %2$@: %3$lld%% nell'intervallo, minimo %4$@, massimo %5$@, variabilità %6$lld%%, dati %7$lld%%",
            "Based on %lld%% of the expected readings. Gaps stay empty, nothing is filled in.":
                "Calcolato sul %lld%% delle letture attese. I buchi restano vuoti, nulla viene interpolato.",
            "%@ to %@ · 1 h before the start, 2 h after the end":
                "%1$@–%2$@ · da 1 h prima dell'inizio a 2 h dopo la fine",
        ]
        for (key, value) in expected {
            XCTAssertEqual(it.localizedString(forKey: key, value: "MISSING", table: "Fork"), value, key)
        }
    }

    func testPlainKeysResolveInItalian() throws {
        let it = try italianForkBundle()
        for key in ["Glucose", "Updated", "Delayed", "Unavailable", "steady", "Low", "High", "Dexcom glucose",
                    "Outside the US", "Network unavailable.", "Dexcom service unavailable.",
                    "Dexcom refused the sign-in. Link the account again in Settings.",
                    "Glucose around the workout", "Glucose last night", "Variability", "What is variability?", "in range",
                    "Show last night on Today", "Close", "Minimum", "Maximum", "Back to baseline", "Not back within 2 h",
                    "Not computable (missing data)", "Still open", "Window still open: readings up to now.",
                    "No Dexcom readings in this window. NOOP collects them only while the app is open and cannot recover more than 24 hours."] {
            XCTAssertNotEqual(it.localizedString(forKey: key, value: "MISSING", table: "Fork"), "MISSING", key)
        }
    }
}
