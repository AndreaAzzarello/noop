import XCTest
@testable import Strand

final class DexcomShareParserTests: XCTestCase {

    private func data(_ s: String) -> Data { Data(s.utf8) }

    // MARK: Dates

    func testParseDateWithNegativeOffset() {
        XCTAssertEqual(DexcomShareParser.parseDate("Date(1691455258000-0400)"),
                       Date(timeIntervalSince1970: 1_691_455_258))
    }

    func testParseDateWithPositiveOffsetAndWithout() {
        let expected = Date(timeIntervalSince1970: 1_691_455_258.5)
        XCTAssertEqual(DexcomShareParser.parseDate("Date(1691455258500+0100)"), expected)
        XCTAssertEqual(DexcomShareParser.parseDate("Date(1691455258500)"), expected)
    }

    func testParseDateRejectsGarbage() {
        XCTAssertNil(DexcomShareParser.parseDate("1691455258000"))
        XCTAssertNil(DexcomShareParser.parseDate("Date(abc)"))
        XCTAssertNil(DexcomShareParser.parseDate("Date(1691455258000-04)"))
        XCTAssertNil(DexcomShareParser.parseDate(""))
    }

    // MARK: Readings

    func testParseReadingsSortsOldestFirstAndReadsTrendNames() throws {
        let body = """
        [{"WT":"Date(1700000300000)","ST":"Date(1700000300000)","DT":"Date(1700000300000+0100)","Value":142,"Trend":"Flat"},
         {"WT":"Date(1700000000000)","ST":"Date(1700000000000)","DT":"Date(1700000000000+0100)","Value":150,"Trend":"FortyFiveDown"}]
        """
        let r = try DexcomShareParser.parseReadings(data(body))
        XCTAssertEqual(r, [
            GlucoseReading(date: Date(timeIntervalSince1970: 1_700_000_000), mgdl: 150, trend: .fortyFiveDown),
            GlucoseReading(date: Date(timeIntervalSince1970: 1_700_000_300), mgdl: 142, trend: .flat),
        ])
    }

    func testParseReadingsFallsBackToSTAndDTAndSkipsBrokenRows() throws {
        let body = """
        [{"ST":"Date(1700000000000)","Value":100,"Trend":"SingleUp"},
         {"DT":"Date(1700000300000-0500)","Value":110,"Trend":4},
         {"WT":"nope","Value":120,"Trend":"Flat"},
         {"WT":"Date(1700000600000)","Trend":"Flat"}]
        """
        let r = try DexcomShareParser.parseReadings(data(body))
        XCTAssertEqual(r.map(\.mgdl), [100, 110])
        XCTAssertEqual(r.map(\.trend), [.singleUp, .flat])
    }

    func testParseReadingsEmptyArray() throws {
        XCTAssertEqual(try DexcomShareParser.parseReadings(data("[]")), [])
    }

    func testParseReadingsNonJSONIsMalformed() {
        XCTAssertThrowsError(try DexcomShareParser.parseReadings(data("<html>busy</html>"))) {
            XCTAssertEqual($0 as? DexcomShareError, .malformed)
        }
    }

    func testParseReadingsErrorBodyThrowsMappedError() {
        let body = #"{"Code":"SessionIdNotFound","Message":"Session ID not found"}"#
        XCTAssertThrowsError(try DexcomShareParser.parseReadings(data(body))) {
            XCTAssertEqual($0 as? DexcomShareError, .sessionExpired)
        }
    }

    // MARK: Trend

    func testTrendParsingIsTolerant() {
        XCTAssertEqual(DexcomTrend(share: "DoubleUp"), .doubleUp)
        XCTAssertEqual(DexcomTrend(share: "NOT COMPUTABLE"), .notComputable)
        XCTAssertEqual(DexcomTrend(share: "rate out of range"), .rateOutOfRange)
        XCTAssertEqual(DexcomTrend(share: "FORTY_FIVE_UP"), .fortyFiveUp)
        XCTAssertEqual(DexcomTrend(share: "7"), .doubleDown)
        XCTAssertEqual(DexcomTrend(share: "Sideways"), .notComputable)
        XCTAssertEqual(DexcomTrend(shareNumber: 42), .notComputable)
        XCTAssertEqual(DexcomTrend(shareNumber: 0), DexcomTrend.none)
    }

    func testTrendSymbols() {
        XCTAssertEqual(DexcomTrend.doubleUp.symbolCount, 2)
        XCTAssertEqual(DexcomTrend.singleDown.symbolCount, 1)
        XCTAssertEqual(DexcomTrend.notComputable.symbolCount, 0)
        XCTAssertNil(DexcomTrend.rateOutOfRange.symbolName)
        XCTAssertEqual(DexcomTrend.flat.symbolName, "arrow.right")
    }

    // MARK: UUID

    func testParseUUID() {
        XCTAssertEqual(DexcomShareParser.parseUUID(data("\"1e7a2b0c-0000-4a6f-89e5-496bbb0317db\"")),
                       "1e7a2b0c-0000-4a6f-89e5-496bbb0317db")
        XCTAssertNil(DexcomShareParser.parseUUID(data("\"00000000-0000-0000-0000-000000000000\"")))
        XCTAssertNil(DexcomShareParser.parseUUID(data("\"not-a-uuid\"")))
        XCTAssertNil(DexcomShareParser.parseUUID(data(#"{"Code":"AccountPasswordInvalid"}"#)))
    }

    // MARK: Errors

    func testErrorMapping() {
        func map(_ body: String) -> DexcomShareError? {
            DexcomShareParser.parseError(data(body)).map { DexcomShareError(serverCode: $0.code, message: $0.message) }
        }
        XCTAssertEqual(map(#"{"Code":"SessionNotValid"}"#), .sessionExpired)
        XCTAssertEqual(map(#"{"Code":"AccountPasswordInvalid","Message":"x"}"#), .invalidCredentials)
        XCTAssertEqual(map(#"{"Code":"SSO_AuthenticateMaxAttemptsExceeded"}"#), .accountLocked)
        XCTAssertEqual(map(#"{"Code":"SSO_InternalError","Message":"Cannot Authenticate by AccountName"}"#), .invalidCredentials)
        XCTAssertEqual(map(#"{"Code":"SSO_InternalError","Message":"Something else"}"#), .server(code: "SSO_InternalError"))
        XCTAssertEqual(map(#"{"Code":"InvalidArgument"}"#), .server(code: "InvalidArgument"))
        XCTAssertNil(map("[]"))
        XCTAssertNil(map("not json"))
        XCTAssertTrue(DexcomShareError.invalidCredentials.isAccountError)
        XCTAssertTrue(DexcomShareError.accountLocked.isAccountError)
        XCTAssertFalse(DexcomShareError.sessionExpired.isAccountError)
    }

    func testDefaultRegionFromLocale() {
        XCTAssertEqual(DexcomRegion.default(for: Locale(identifier: "en_US")), .us)
        XCTAssertEqual(DexcomRegion.default(for: Locale(identifier: "ja_JP")), .jp)
        XCTAssertEqual(DexcomRegion.default(for: Locale(identifier: "it_IT")), .ous)
        XCTAssertEqual(DexcomRegion.default(for: Locale(identifier: "en")), .ous)
    }
}
