import Foundation
import XCTest
@testable import Strand

/// Canned-response transport for the Dexcom tests: each request pops the next scripted reply, and an empty
/// script fails the test instead of reaching anything real.
final class FakeDexcomTransport: DexcomHTTPTransport, @unchecked Sendable {

    enum Reply {
        case ok(String)
        case status(Int, String)
        case failure(URLError.Code)
    }

    private let lock = NSLock()
    private var script: [Reply]
    private var captured: [URLRequest] = []

    init(_ script: [Reply] = []) { self.script = script }

    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return captured }
    var paths: [String] { requests.compactMap { $0.url?.lastPathComponent } }

    func enqueue(_ replies: Reply...) { lock.lock(); script.append(contentsOf: replies); lock.unlock() }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.lock()
        captured.append(request)
        let next = script.isEmpty ? nil : script.removeFirst()
        lock.unlock()
        guard let next else {
            XCTFail("Unscripted Dexcom request: \(request.url?.lastPathComponent ?? "?")")
            throw URLError(.notConnectedToInternet)
        }
        let (status, body): (Int, String)
        switch next {
        case .ok(let b): (status, body) = (200, b)
        case .status(let s, let b): (status, body) = (s, b)
        case .failure(let code): throw URLError(code)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }

    static let accountId = "\"11111111-2222-4333-8444-555555555555\""
    static let sessionId = "\"aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee\""
    static let sessionId2 = "\"99999999-bbbb-4ccc-8ddd-eeeeeeeeeeee\""

    /// A readings body with one row per (epoch seconds, mg/dL).
    static func readingsBody(_ rows: [(TimeInterval, Int)], trend: String = "Flat") -> String {
        "[" + rows.map { #"{"WT":"Date(\#(Int64($0.0 * 1000)))","Value":\#($0.1),"Trend":"\#(trend)"}"# }
            .joined(separator: ",") + "]"
    }
}

/// Installs the real-transport trap for the duration of a test case, so any accidental use of the real
/// transport fails loudly.
class DexcomTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        URLSessionDexcomTransport.unitTestTrap = { XCTFail("The real Dexcom transport was used in a unit test") }
    }

    override func tearDown() {
        URLSessionDexcomTransport.unitTestTrap = nil
        super.tearDown()
    }
}
