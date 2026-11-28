#if os(macOS)
import XCTest
import SwiftUI
import AppKit
import WhoopStore
@testable import Strand

/// Regression for the Night card that never appeared: its `.task` hung off an empty `Group`, so the load never
/// started. Hosting the card in a window and waiting for `onLoaded` proves the load now runs at all, whatever the
/// day or the alarm settings.
@MainActor
final class NightSummaryCardLoadTests: XCTestCase {

    func testTheLoadStartsOnAnEmptyFirstRender() {
        let loaded = expectation(description: "night summary load started")
        loaded.assertForOverFulfill = false
        let card = NightSummaryCard(style: .full, onLoaded: { loaded.fulfill() })
            .environmentObject(Repository(deviceId: "test-night-card-\(UUID().uuidString)"))
            .environmentObject(BehaviorStore())
        let host = NSHostingView(rootView: card)
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 400)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false // ARC owns it; the default double-releases on close
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        wait(for: [loaded], timeout: 10)
    }

    private func host(_ card: some View, repo: Repository) -> NSWindow {
        let view = NSHostingView(rootView: card.environmentObject(repo).environmentObject(BehaviorStore()))
        view.frame = NSRect(x: 0, y: 0, width: 360, height: 400)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        return window
    }

    private func seededCount() -> Int {
        ForkEnergyCounters.shared.snapshot().values.reduce(0) { $0 + ($1[ForkEnergyCounters.Counter.nightCardSeeded.rawValue] ?? 0) }
    }

    private func session(endingAt end: Date) -> CachedSleepSession {
        CachedSleepSession(startTs: Int(end.timeIntervalSince1970) - 8 * 3600, endTs: Int(end.timeIntervalSince1970),
                           efficiency: 0.9, restingHr: 50, avgHrv: 60, stagesJSON: nil)
    }

    func testTheCardIsSeededFromMemoryBeforeTheStoreRead() {
        let repo = Repository(deviceId: "test-night-seed-\(UUID().uuidString)")
        repo.sleeps = [session(endingAt: Date().addingTimeInterval(-3600))]
        let before = seededCount()
        let loaded = expectation(description: "load completed")
        loaded.assertForOverFulfill = false
        let window = host(NightSummaryCard(style: .full, onLoaded: { loaded.fulfill() }), repo: repo)
        defer { window.close() }
        wait(for: [loaded], timeout: 10)
        XCTAssertGreaterThan(seededCount(), before, "drawn from repo.sleeps before the load finished")
    }

    func testSessionsThatArriveAfterAnEmptyLoadStartAnotherLoad() {
        let repo = Repository(deviceId: "test-night-retry-\(UUID().uuidString)")
        let twice = expectation(description: "a second load after new sleep data")
        twice.expectedFulfillmentCount = 2
        twice.assertForOverFulfill = false
        var delivered = false
        let window = host(NightSummaryCard(style: .full, onLoaded: {
            twice.fulfill()
            if !delivered {
                delivered = true
                repo.sleeps = [self.session(endingAt: Date().addingTimeInterval(-600))]
            }
        }), repo: repo)
        defer { window.close() }
        wait(for: [twice], timeout: 15)
    }
}
#endif
