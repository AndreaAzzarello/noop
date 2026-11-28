import XCTest
import Combine
@testable import Strand

// fork-perf: TEMP — pairs with LiveUIGate.

@MainActor
final class LiveUIGateTests: XCTestCase {

    private final class Host: ObservableObject {
        @UIGated var value: Int = 0
        @UIGated var other: Int = 0
        @Published var ungated: Int = 0
    }

    private var saved: LiveUIGate!
    private var counts: [ForkEnergyCounters.Counter: Int] = [:]
    private var bag = Set<AnyCancellable>()

    override func setUp() {
        saved = LiveUIGate.current
        counts = [:]
        LiveUIGate.current = LiveUIGate(note: { [unowned self] in self.counts[$0, default: 0] += 1 })
    }

    override func tearDown() {
        LiveUIGate.current = saved
        bag.removeAll()
    }

    private func notices(_ host: Host) -> () -> Int {
        var n = 0
        host.objectWillChange.sink { n += 1 }.store(in: &bag)
        return { n }
    }

    func testShouldEmitRule() {
        XCTAssertTrue(LiveUIGate.shouldEmit(state: .active, disabled: false))
        XCTAssertTrue(LiveUIGate.shouldEmit(state: .inactive, disabled: false))
        XCTAssertFalse(LiveUIGate.shouldEmit(state: .background, disabled: false))
        XCTAssertTrue(LiveUIGate.shouldEmit(state: .background, disabled: true))
    }

    func testActiveAndInactiveEmitNormally() {
        let host = Host(); let n = notices(host)
        host.value = 1
        LiveUIGate.current.setState(.inactive)
        host.value = 2
        XCTAssertEqual(n(), 2)
        XCTAssertEqual(counts[.uiGatedPublishes] ?? 0, 0)
    }

    func testBackgroundHoldsNoticesButEverySubscriberStillReceivesValues() {
        let host = Host(); let n = notices(host)
        var seen: [Int] = []
        host.$value.sink { seen.append($0) }.store(in: &bag)
        LiveUIGate.current.setState(.background)
        host.value = 1; host.value = 2; host.value = 3
        XCTAssertEqual(n(), 0)
        XCTAssertEqual(seen, [0, 1, 2, 3])
        XCTAssertEqual(host.value, 3)
        XCTAssertEqual(counts[.uiGatedPublishes], 3)
    }

    func testReturningActiveSendsExactlyOneNoticePerOwner() {
        let a = Host(), b = Host()
        let na = notices(a), nb = notices(b)
        LiveUIGate.current.setState(.background)
        a.value = 1; a.other = 2; a.value = 3
        b.value = 1
        LiveUIGate.current.setState(.active)
        XCTAssertEqual(na(), 1)
        XCTAssertEqual(nb(), 1)
        XCTAssertEqual(counts[.uiGateFlushes], 2)
        // Nothing is owed any more.
        LiveUIGate.current.setState(.background)
        LiveUIGate.current.setState(.active)
        XCTAssertEqual(na(), 1)
    }

    func testReturningToInactiveAlsoFlushes() {
        let host = Host(); let n = notices(host)
        LiveUIGate.current.setState(.background)
        host.value = 1
        LiveUIGate.current.setState(.inactive)
        XCTAssertEqual(n(), 1)
    }

    func testSwitchingTheGateOffEmitsAndFlushes() {
        let host = Host(); let n = notices(host)
        LiveUIGate.current.setState(.background)
        host.value = 1
        XCTAssertEqual(n(), 0)
        LiveUIGate.current.setDisabled(true)
        XCTAssertEqual(n(), 1)
        host.value = 2   // still backgrounded, but the gate is off
        XCTAssertEqual(n(), 2)
        LiveUIGate.current.setDisabled(false)
        host.value = 3
        XCTAssertEqual(n(), 2)
    }

    func testSinkRunsBeforeTheValueLandsLikePublished() {
        let host = Host()
        var oldSeen: [Int] = []
        host.$value.dropFirst().sink { _ in oldSeen.append(host.value) }.store(in: &bag)
        host.value = 5
        host.value = 6
        XCTAssertEqual(oldSeen, [0, 5])
    }

    func testNewSubscriberGetsTheCurrentValue() {
        let host = Host()
        host.value = 7
        var first: Int?
        host.$value.sink { first = $0 }.store(in: &bag)
        XCTAssertEqual(first, 7)
    }

    func testUngatedPropertiesKeepEmittingInBackground() {
        let host = Host(); let n = notices(host)
        LiveUIGate.current.setState(.background)
        host.ungated = 1
        XCTAssertEqual(n(), 1)
    }

    func testLiveStateGatesUIPropertiesButNotConnected() {
        let live = LiveState()
        var notices = 0, hrSeen: [Int?] = [], rrSeqSeen: [Int] = []
        live.objectWillChange.sink { notices += 1 }.store(in: &bag)
        live.$heartRate.dropFirst().sink { hrSeen.append($0) }.store(in: &bag)
        live.$rrSeq.dropFirst().sink { rrSeqSeen.append($0) }.store(in: &bag)
        LiveUIGate.current.setState(.background)
        live.heartRate = 60
        live.setRRIntervals([900, 910])
        live.setBattery(80)
        XCTAssertEqual(notices, 0)
        XCTAssertEqual(hrSeen, [60])
        XCTAssertEqual(rrSeqSeen, [1])
        XCTAssertEqual(live.rr, [900, 910])
        live.connected = true
        XCTAssertEqual(notices, 1)
        LiveUIGate.current.setState(.active)
        XCTAssertEqual(notices, 2)
    }

    func testRRSinkOnRrSeqSeesTheNewPacket() {
        let live = LiveState()
        var packets: [[Int]] = []
        live.$rrSeq.dropFirst().sink { _ in packets.append(live.rr) }.store(in: &bag)
        LiveUIGate.current.setState(.background)
        live.setRRIntervals([800])
        live.setRRIntervals([800])
        XCTAssertEqual(packets, [[800], [800]])
    }
}
