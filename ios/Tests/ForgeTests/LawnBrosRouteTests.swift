import XCTest
@testable import Forge

/// Route day ordering: nearest neighbour + 2-opt on straight-line distance, failed geocodes last.
final class LawnBrosRouteTests: XCTestCase {
    private func p(_ lat: Double, _ lon: Double) -> LBRoutePoint { LBRoutePoint(lat: lat, lon: lon) }

    func testDistanceIsRoughlyRight() {
        // One degree of latitude is ~111 km.
        XCTAssertEqual(LBRouteLogic.distanceKm(p(33, -86.8), p(34, -86.8)), 111.2, accuracy: 0.5)
        XCTAssertEqual(LBRouteLogic.distanceKm(p(33.4, -86.8), p(33.4, -86.8)), 0, accuracy: 1e-9)
    }

    func testZeroOneAndTwoStops() {
        let start = p(33.40, -86.80)
        XCTAssertEqual(LBRouteLogic.optimize(points: [], start: start, returnToStart: false), [])
        XCTAssertEqual(LBRouteLogic.optimize(points: [p(33.41, -86.80)], start: start, returnToStart: false), [0])
        XCTAssertEqual(LBRouteLogic.optimize(points: [p(33.41, -86.80)], start: nil, returnToStart: false), [0])
        // Two stops: the closer one first.
        let far = p(33.50, -86.80), near = p(33.41, -86.80)
        XCTAssertEqual(LBRouteLogic.optimize(points: [far, near], start: start, returnToStart: false), [1, 0])
        XCTAssertEqual(LBRouteLogic.order(coords: [], start: start, returnToStart: true), [])
        XCTAssertEqual(LBRouteLogic.pathKm([], points: [], start: start, returnToStart: true), 0)
    }

    func testPointsOnALineAreVisitedInOrder() {
        let start = p(33.40, -86.80)
        let pts = [p(33.43, -86.80), p(33.41, -86.80), p(33.44, -86.80), p(33.42, -86.80)]
        XCTAssertEqual(LBRouteLogic.optimize(points: pts, start: start, returnToStart: false), [1, 3, 0, 2])
    }

    func testTwoOptNeverWorseThanNearestNeighbor() {
        // Deterministic pseudo-random scatter around Hoover.
        var seed: UInt64 = 42
        func rnd() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        for trial in 0..<20 {
            let n = 3 + trial % 10
            let pts = (0..<n).map { _ in p(33.3 + rnd() * 0.2, -86.9 + rnd() * 0.2) }
            let start = p(33.4, -86.8)
            for ret in [false, true] {
                let nn = LBRouteLogic.nearestNeighbor(points: pts, start: start)
                let opt = LBRouteLogic.twoOpt(nn, points: pts, start: start, returnToStart: ret)
                XCTAssertEqual(Set(opt), Set(0..<n), "every stop exactly once")
                XCTAssertEqual(opt.count, n)
                let nnLen = LBRouteLogic.pathKm(nn, points: pts, start: start, returnToStart: ret)
                let optLen = LBRouteLogic.pathKm(opt, points: pts, start: start, returnToStart: ret)
                XCTAssertLessThanOrEqual(optLen, nnLen + 1e-9)
                let full = LBRouteLogic.optimize(points: pts, start: start, returnToStart: ret)
                XCTAssertLessThanOrEqual(LBRouteLogic.pathKm(full, points: pts, start: start, returnToStart: ret), nnLen + 1e-9)
            }
        }
    }

    func testTwoOptFixesACrossing() {
        // Square corners; nearest neighbour from this start crosses itself, 2-opt uncrosses.
        let start = p(0, 0)
        let pts = [p(0, 0.01), p(0.01, 0.0101), p(0.01, 0), p(0.0001, 0.0201)]
        let nn = LBRouteLogic.nearestNeighbor(points: pts, start: start)
        let opt = LBRouteLogic.twoOpt(nn, points: pts, start: start, returnToStart: true)
        XCTAssertLessThanOrEqual(LBRouteLogic.pathKm(opt, points: pts, start: start, returnToStart: true),
                                 LBRouteLogic.pathKm(nn, points: pts, start: start, returnToStart: true) + 1e-9)
    }

    func testFailedGeocodesGoLastInOriginalOrder() {
        let start = p(33.40, -86.80)
        let coords: [LBRoutePoint?] = [nil, p(33.43, -86.80), nil, p(33.41, -86.80)]
        let order = LBRouteLogic.order(coords: coords, start: start, returnToStart: false)
        XCTAssertEqual(order, [3, 1, 0, 2])
        XCTAssertEqual(LBRouteLogic.order(coords: [nil, nil], start: start, returnToStart: false), [0, 1])
    }

    func testNoStartTriesEveryFirstStop() {
        let pts = [p(33.42, -86.80), p(33.40, -86.80), p(33.44, -86.80)]
        let o = LBRouteLogic.optimize(points: pts, start: nil, returnToStart: false)
        // Shortest open path runs end to end: 1,0,2 or 2,0,1.
        XCTAssertTrue(o == [1, 0, 2] || o == [2, 0, 1], "\(o)")
    }

    func testLinksAndAddresses() {
        XCTAssertEqual(LBRouteLogic.fullAddress("123 Main St, Hoover"), "123 Main St, Hoover, AL")
        XCTAssertEqual(LBRouteLogic.fullAddress("123 Main St, Hoover, AL 35244"), "123 Main St, Hoover, AL 35244")
        XCTAssertEqual(LBRouteLogic.cacheKey(" 123  Main St "), LBRouteLogic.cacheKey("123 main st"))
        let apple = LBRouteLogic.appleMapsURL(to: "123 Main St")?.absoluteString ?? ""
        XCTAssertTrue(apple.hasPrefix("https://maps.apple.com/?daddr=123%20Main%20St"))
        let g = LBRouteLogic.googleMapsURL(addresses: ["1 A St", "2 B St", "3 C St"], start: p(33.4, -86.8), returnToStart: false)?.absoluteString ?? ""
        XCTAssertTrue(g.contains("destination=3%20C%20St"))
        XCTAssertTrue(g.contains("waypoints=1%20A%20St%2C%20AL%7C2%20B%20St"))
        XCTAssertTrue(g.contains("origin=33.400000%2C-86.800000"))
        XCTAssertNil(LBRouteLogic.googleMapsURL(addresses: [], start: nil, returnToStart: false))
    }

    func testStopsFromJobs() {
        let a = LBJob(raw: ["id": .string("a"), "customer": .string("Ann"), "date": .string("2026-12-26"), "status": .string("scheduled"),
                            "address": .string("1 A St"), "price": .string("50")])
        let b = LBJob(raw: ["id": .string("b"), "customer": .string("Bo"), "date": .string("2026-12-26"), "status": .string("cancelled")])
        let c = LBJob(raw: ["id": .string("c"), "customer": .string("Cy"), "date": .string("2026-12-28"), "status": .string("scheduled")])
        let day = LBRouteLogic.dayStops([a, b, c], day: "2026-12-26")
        XCTAssertEqual(day.map(\.id), ["job:a"], "cancelled jobs are left out")
        XCTAssertEqual(day.first?.price, 50)
        XCTAssertEqual(LBRouteLogic.otherJobCandidates([a, b, c], day: "2026-12-26").map(\.id), ["c"])
    }
}
