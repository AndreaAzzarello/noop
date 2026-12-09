import XCTest
import GRDB
@testable import WhoopStore

final class ForkMetricSeriesPrefixTests: XCTestCase {

    private func seed(_ store: WhoopStore) async throws {
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-12-01", key: "fork_hrzone_m1", value: 1),
            MetricPoint(day: "2026-12-01", key: "fork_hrzone_fp", value: 7),
            MetricPoint(day: "2026-12-02", key: "fork_hrzone_m2", value: 2),
            MetricPoint(day: "2026-12-03", key: "fork_hrzone_n", value: 99),
            MetricPoint(day: "2026-12-02", key: "fork_hrzone", value: 5),          // shorter than the prefix
            MetricPoint(day: "2026-12-02", key: "fork_hrzonf_m1", value: 6),        // just above the range
            MetricPoint(day: "2026-12-02", key: "fork_hrzoneA", value: 8),          // starts with "fork_hrzone"
            MetricPoint(day: "2026-12-02", key: "sleep_performance", value: 80),
        ], deviceId: "dev-noop")
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-12-02", key: "fork_hrzone_m1", value: 123),
        ], deviceId: "other")
    }

    func testReturnsOnlyKeysWithThePrefixForOneDeviceInOneQuery() async throws {
        let store = try await WhoopStore.inMemory()
        try await seed(store)
        let pts = try await store.metricSeriesPrefix(deviceId: "dev-noop", keyPrefix: "fork_hrzone_",
                                                     from: "2026-12-01", to: "2026-12-31")
        XCTAssertEqual(pts.map { "\($0.day)|\($0.key)|\(Int($0.value))" },
                       ["2026-12-01|fork_hrzone_fp|7", "2026-12-01|fork_hrzone_m1|1",
                        "2026-12-02|fork_hrzone_m2|2", "2026-12-03|fork_hrzone_n|99"])
    }

    func testDayBoundsAreInclusive() async throws {
        let store = try await WhoopStore.inMemory()
        try await seed(store)
        let pts = try await store.metricSeriesPrefix(deviceId: "dev-noop", keyPrefix: "fork_hrzone_",
                                                     from: "2026-12-02", to: "2026-12-02")
        XCTAssertEqual(pts.map(\.key), ["fork_hrzone_m2"])
    }

    func testAnEmptyPrefixMatchesEveryKeyOfTheDevice() async throws {
        let store = try await WhoopStore.inMemory()
        try await seed(store)
        let pts = try await store.metricSeriesPrefix(deviceId: "dev-noop", keyPrefix: "",
                                                     from: "2026-12-01", to: "2026-12-31")
        XCTAssertEqual(pts.count, 8)
    }

    func testNoMatchGivesAnEmptyArray() async throws {
        let store = try await WhoopStore.inMemory()
        try await seed(store)
        let pts = try await store.metricSeriesPrefix(deviceId: "nobody", keyPrefix: "fork_hrzone_",
                                                     from: "2026-12-01", to: "2026-12-31")
        XCTAssertTrue(pts.isEmpty)
    }

    func testTheUpperBoundIsTheNextScalar() {
        XCTAssertEqual(WhoopStore.prefixUpperBound("fork_hrzone_"), "fork_hrzone`")
        XCTAssertNil(WhoopStore.prefixUpperBound(""))
    }
}
