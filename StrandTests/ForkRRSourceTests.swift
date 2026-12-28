import XCTest
import WhoopProtocol
@testable import Strand

/// fork: a WHOOP sends the same beats over several transports; Live takes one of them at a time.
@MainActor
final class ForkRRSourceTests: XCTestCase {

    private let window = LiveState.heartRateSilenceSeconds

    func testSameBeatsFromBothTransportsCountOnceInEitherOrder() {
        for standardFirst in [true, false] {
            let live = LiveState()
            for (i, beat) in [1456, 1156, 1256].enumerated() {
                let order: [LiveState.RRSource] = standardFirst ? [.standard, .realtime] : [.realtime, .standard]
                for source in order { live.offerRRIntervals([beat], from: source, now: Double(i)) }
            }
            XCTAssertEqual(live.rrRecent, [1456, 1156, 1256], "standard first: \(standardFirst)")
        }
    }

    func testStandardAloneLosesNothingAndKeepsEqualBeats() {
        let live = LiveState()
        live.offerRRIntervals([800], from: .standard, now: 0)
        live.offerRRIntervals([800], from: .standard, now: 1)
        live.offerRRIntervals([800, 800], from: .standard, now: 2)
        XCTAssertEqual(live.rrRecent, [800, 800, 800, 800])
    }

    func testAFallbackAloneFlowsAfterTheWindow() {
        for source in [LiveState.RRSource.realtime, .raw] {
            let live = LiveState()
            live.offerRRIntervals([700], from: source, now: 0)
            live.offerRRIntervals([710], from: source, now: window - 1)
            XCTAssertEqual(live.rrRecent, [])
            live.offerRRIntervals([720], from: source, now: window)
            live.offerRRIntervals([720], from: source, now: window + 1)
            XCTAssertEqual(live.rrRecent, [720, 720])
        }
    }

    func testRealtimeOutranksRaw() {
        let live = LiveState()
        for t in stride(from: 0.0, through: window + 2, by: 1) {
            live.offerRRIntervals([900], from: .realtime, now: t)
            live.offerRRIntervals([901], from: .raw, now: t)
        }
        XCTAssertEqual(live.rrRecent, [900, 900, 900])
    }

    func testFallbackTakesOverWhenStandardStopsAndStandardTakesBack() {
        let live = LiveState()
        live.offerRRIntervals([800], from: .standard, now: 0)
        live.offerRRIntervals([810], from: .realtime, now: window - 1)
        live.offerRRIntervals([820], from: .realtime, now: window)
        live.offerRRIntervals([830], from: .standard, now: window + 1)
        live.offerRRIntervals([840], from: .realtime, now: window + 2)
        XCTAssertEqual(live.rrRecent, [800, 820, 830])
    }

    /// Packets with no interval do not hold a fallback off; unreadable beats do, without being shown.
    func testOnlyRealIntervalsMuteAndRejectedBeatsAreNotReplayed() {
        let live = LiveState()
        live.offerRRIntervals([800], from: .realtime, now: 0)
        live.offerRRIntervals([], from: .standard, now: window)
        live.offerRRIntervals([0], from: .standard, now: window)
        live.offerRRIntervals([800], from: .realtime, now: window)
        XCTAssertEqual(live.rrRecent, [800])

        live.offerRRIntervals([650], from: .standard, publish: false, now: window + 1)
        live.offerRRIntervals([650], from: .realtime, now: window + 2)
        XCTAssertEqual(live.rrRecent, [800])
    }

    func testDisconnectStartsAfresh() {
        let live = LiveState()
        live.offerRRIntervals([800], from: .realtime, now: 0)
        live.clearBiometrics()
        live.offerRRIntervals([810], from: .realtime, now: window)
        XCTAssertEqual(live.rrRecent, [], "a new link waits for the standard profile again")
    }

    /// The captured WHOOP 5 realtime frame paired with a standard notification carrying the same words.
    func testCapturedRealtimeFrameDoesNotRepeatTheStandardBeats() throws {
        struct Fixture: Decodable {
            struct Pair: Decodable { let kind: String; let native_hex: String }
            let cases: [Pair]
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "whoop5_rr_paired_capture", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let chars = Array(try XCTUnwrap(fixture.cases.first { $0.kind == "type40" }).native_hex)
        let frame = stride(from: 0, to: chars.count, by: 2).map { UInt8(String(chars[$0...$0+1]), radix: 16)! }
        let beats = try XCTUnwrap(parseFrame(frame, family: .whoop5).parsed["rr_intervals"]?.intArrayValue)
        XCTAssertEqual(beats.count, 2)

        let live = LiveState()
        let router = FrameRouter(state: live)
        router.family = .whoop5
        live.offerRRIntervals(beats, from: .standard)
        router.handle(frame: frame)
        XCTAssertEqual(live.rrRecent, beats)
    }
}
