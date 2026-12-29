import XCTest
@testable import Forge

/// The per-area index must give every area exactly what filtering all rows used to.
final class LifeIndexTests: XCTestCase {
    private let gym = UUID()
    private let health = UUID()

    private func metric(_ area: UUID, _ name: String, daysAgo: Double, value: Double = 1) -> Metric {
        Metric(id: UUID(), areaId: area, name: name, value: value, unit: nil,
               recordedAt: Date(timeIntervalSince1970: 1_800_000_000 - daysAgo * 86_400), data: .emptyObject, source: "test")
    }

    func testGroupsKeepOrderWithinEachArea() {
        let rows = [metric(gym, "a", daysAgo: 3), metric(health, "b", daysAgo: 2), metric(gym, "c", daysAgo: 1)]
        let index = LifeIndex(rows) { $0.areaId }
        XCTAssertEqual(index[gym].map(\.name), ["a", "c"])
        XCTAssertEqual(index[health].map(\.name), ["b"])
        XCTAssertEqual(index[UUID()].count, 0)
    }

    func testOptionalKeysAreSkipped() {
        struct IndexRow: Sendable { let area: UUID?; let n: Int }
        let a = UUID()
        let index = LifeIndex([IndexRow(area: a, n: 1), IndexRow(area: nil, n: 2), IndexRow(area: a, n: 3)]) { $0.area }
        XCTAssertEqual(index[a].map(\.n), [1, 3])
    }

    func testReadinessGateOnceOverAllMatchesPerArea() {
        // Gym has a readiness point with no body data behind it (hidden); Health has one backed by HRV (shown).
        let rows = [metric(gym, "readiness", daysAgo: 1), metric(gym, "bodyweight", daysAgo: 1),
                    metric(health, "hrv", daysAgo: 1), metric(health, "readiness", daysAgo: 1), metric(health, "steps", daysAgo: 0)]
        let index = LifeIndex(ReadinessGate.supportedMetrics(rows)) { $0.areaId }
        for area in [gym, health] {
            let old = ReadinessGate.supportedMetrics(rows.filter { $0.areaId == area })
            XCTAssertEqual(index[area], old)
        }
        XCTAssertEqual(index[gym].map(\.name), ["bodyweight"])
    }
}
