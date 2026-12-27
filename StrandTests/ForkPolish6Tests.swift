import XCTest
@testable import Strand

/// fork: Italian is read from the `it` bundle, because the suite runs with `-testLanguage en`.
final class ForkPolish6Tests: XCTestCase {

    /// "Connessione" is feminine, so its tile value is too.
    func testEncryptedConnectionAgreesInItalian() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "it", ofType: "lproj"))
        let italian = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(italian.localizedString(forKey: "Encrypted", value: "<missing>", table: "Fork"), "Cifrata")
    }
}
