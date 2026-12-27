import XCTest
@testable import Strand

/// fork: the fifth round of iOS polish. Italian is read from the `it` bundle, because the suite runs with
/// `-testLanguage en`.
@MainActor
final class ForkPolish5Tests: XCTestCase {

    private func italian() throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    private func it(_ key: String) throws -> String {
        try italian().localizedString(forKey: key, value: "<missing>", table: "Fork")
    }

    /// Every pairing sentence moved to the `Fork` table. A key that drifts from its call site falls back to
    /// English silently, so each one must resolve and use "abbinare".
    func testPairingWordingIsAbbinare() throws {
        let keys = [
            "Live HR (not fully paired)",
            "Bonded, streaming.",
            "Bonded. You're set.",
            "Can't connect: your strap's pairing was reset",
            "WHOOP 5.0/MG pairs with one app at a time. If a scan finds nothing, unpair it in the official WHOOP app and fully close that app, then Scan again.",
            "WHOOP 5.0/MG pairs with one app at a time. If nothing's found, unpair it in the official WHOOP app and fully close that app, then Scan.",
            "Scan connects to %@. To pair or switch bands, open Devices.",
            "Reconnect drops the current link, if any, and connects to the ring again. To pair or switch bands, open Devices.",
            "Connected to %@. Pair or switch bands in Devices.",
            "Live heart rate is flowing; full strap controls need an encrypted bond.",
            "Turning this switch off only stops NOOP sending the unlock. The flags it already wrote stay on the strap until something clears them. NOOP can write the off value to all 16 now and read each one back so you can see what the strap actually stores. Needs the strap connected and bonded.",
            "Changes the Bluetooth name your WHOOP 4.0 advertises (what you see when pairing). The strap reboots to apply, so the new name appears the next time it connects. WHOOP 4.0 only.",
            "Your strap is paired and sending data. Open Live for a real-time heart rate.",
            "Live heart rate is streaming, but your strap is not fully paired. The encrypted pairing is what carries motion, skin temperature, SpO₂ and respiratory rate — without it, sleep is staged from heart rate alone. Buzz, alarms and history sync need it too.",
            "Connected. Finishing the secure pairing handshake…",
            "You removed your active strap. Choose which paired band provides your live data, or leave none active and pair one later.",
            "NOOP removes this device from your list and deletes its recorded data here. You can re-pair the strap to pull its recent history back.",
            "Which strap are you pairing?",
            "WHOOP straps don't appear in your %@'s Bluetooth settings. They advertise on a custom profile that only apps like NOOP can find, so there's nothing to pair there, and you shouldn't try.",
            "Live heart rate on bands that don't need pairing. Help us test.",
            "WHOOP 5.0 / MG bonds to one device at a time. Unpair it from the official WHOOP app first.",
            "Connect your strap. Calm me is a felt rhythm on the wrist, so it needs a bonded connection.",
        ]
        for key in keys {
            let value = try it(key)
            XCTAssertNotEqual(value, "<missing>", key)
            XCTAssertNil(value.range(of: "associ|accoppi", options: [.regularExpression, .caseInsensitive]), value)
        }
    }

    /// Explore listed "Restorative Sleep" twice; Compare also matches colours by title.
    func testRestMetricNamesAreDistinct() throws {
        // One source only: Mi Band repeats some names, and its rows carry their own source label.
        let rest = MetricCatalog.inCategory("Rest").filter { $0.source == "my-whoop" }
        XCTAssertEqual(rest.first { $0.key == "restorative_pct" }?.title, "Restorative Sleep Share")
        XCTAssertEqual(rest.first { $0.key == "restorative_min" }?.title, "Restorative Sleep Time")
        XCTAssertEqual(Set(rest.map(\.title)).count, rest.count)
        XCTAssertEqual(try it("Restorative Sleep Share"), "Quota di sonno rigenerante")
        XCTAssertEqual(try it("Restorative Sleep Time"), "Tempo di sonno rigenerante")
    }

    /// The Settings pill translates `connectionStatusLabel`, so every state it can return needs an entry.
    func testSettingsStrapPillStates() throws {
        let states: [(connected: Bool, bonded: Bool, encrypted: Bool, italian: String)] = [
            (true, true, true, "Abbinata · flusso attivo"),
            (true, true, false, "FC in diretta (abbinamento non completo)"),
            (true, false, false, "Collegata"),
            (false, false, true, "Abbinata · inattiva"),
            (false, false, false, "Disconnessa"),
        ]
        for state in states {
            let live = LiveState()
            live.connected = state.connected
            live.bonded = state.bonded
            live.encryptedBond = state.encrypted
            XCTAssertEqual(try it(live.connectionStatusLabel), state.italian)
        }
    }
}
