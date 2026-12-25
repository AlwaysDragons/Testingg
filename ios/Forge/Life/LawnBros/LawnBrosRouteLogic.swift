import Foundation

// Route day: pure ordering and link logic (no CoreLocation / MapKit here, so it's unit-tested).
// Stops are ordered by straight-line distance: nearest neighbour, then 2-opt until no swap helps.

/// A latitude / longitude pair in degrees.
struct LBRoutePoint: Hashable, Codable, Sendable {
    var lat: Double
    var lon: Double
}

/// One stop on a route day: a job already on the day, an open job from another day, or a customer.
struct LBRouteStop: Identifiable, Hashable, Sendable {
    enum Kind: String, Hashable, Sendable { case dayJob, otherJob, customer }

    /// "job:<id>" or "cust:<key>".
    var id: String
    var kind: Kind
    var jobId: String?
    var customerKey: String?
    var customer: String
    var phone: String
    var address: String
    var service: String
    /// The job's price, or for a customer their latest job's price (0 when unknown).
    var price: Double
    /// The job's date ("" for a customer).
    var date: String
    var time: String
    var status: String

    var isDone: Bool { status == "completed" }
    var hasAddress: Bool { !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

enum LBRouteLogic {
    // MARK: Distance

    /// Great-circle distance in kilometres.
    static func distanceKm(_ a: LBRoutePoint, _ b: LBRoutePoint) -> Double {
        let r = 6371.0
        let dLat = (b.lat - a.lat) * .pi / 180
        let dLon = (b.lon - a.lon) * .pi / 180
        let la1 = a.lat * .pi / 180, la2 = b.lat * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(la1) * cos(la2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    static func miles(_ km: Double) -> Double { km * 0.621371 }

    /// Length of a path through `points` in the given order, from `start` (if any) and back to it when `returnToStart`.
    static func pathKm(_ order: [Int], points: [LBRoutePoint], start: LBRoutePoint?, returnToStart: Bool) -> Double {
        guard !order.isEmpty else { return 0 }
        var total = 0.0
        if let start { total += distanceKm(start, points[order[0]]) }
        if order.count > 1 {
            for i in 1..<order.count { total += distanceKm(points[order[i - 1]], points[order[i]]) }
        }
        if returnToStart, let start, let last = order.last { total += distanceKm(points[last], start) }
        return total
    }

    // MARK: Ordering

    /// Nearest neighbour from `start` (or from `first` when there's no start).
    static func nearestNeighbor(points: [LBRoutePoint], start: LBRoutePoint?, first: Int = 0) -> [Int] {
        let n = points.count
        guard n > 0 else { return [] }
        var left = Set(0..<n)
        var order: [Int] = []
        var here: LBRoutePoint
        if let start {
            here = start
        } else {
            let f = min(max(0, first), n - 1)
            order.append(f)
            left.remove(f)
            here = points[f]
        }
        while !left.isEmpty {
            // Ties go to the lower index so the result is stable.
            let next = left.min { a, b in
                let da = distanceKm(here, points[a]), db = distanceKm(here, points[b])
                return da == db ? a < b : da < db
            }!
            order.append(next)
            left.remove(next)
            here = points[next]
        }
        return order
    }

    /// 2-opt: reverse any segment that shortens the path, until none does (or `maxPasses` runs out).
    static func twoOpt(_ order: [Int], points: [LBRoutePoint], start: LBRoutePoint?, returnToStart: Bool, maxPasses: Int = 50) -> [Int] {
        guard order.count > 2 || (order.count == 2 && start != nil) else { return order }
        var best = order
        var bestLen = pathKm(best, points: points, start: start, returnToStart: returnToStart)
        var passes = 0
        var improved = true
        while improved && passes < maxPasses {
            improved = false
            passes += 1
            for i in 0..<(best.count - 1) {
                for j in (i + 1)..<best.count {
                    var candidate = best
                    candidate[i...j].reverse()
                    let len = pathKm(candidate, points: points, start: start, returnToStart: returnToStart)
                    if len < bestLen - 1e-9 {
                        best = candidate
                        bestLen = len
                        improved = true
                    }
                }
            }
        }
        return best
    }

    /// Best visiting order for `points`: nearest neighbour then 2-opt. With no start, every point is tried as the first stop.
    static func optimize(points: [LBRoutePoint], start: LBRoutePoint?, returnToStart: Bool) -> [Int] {
        guard points.count > 1 else { return Array(points.indices) }
        if start != nil {
            return twoOpt(nearestNeighbor(points: points, start: start), points: points, start: start, returnToStart: returnToStart)
        }
        var best: [Int] = []
        var bestLen = Double.infinity
        for f in points.indices {
            let o = twoOpt(nearestNeighbor(points: points, start: nil, first: f), points: points, start: nil, returnToStart: false)
            let len = pathKm(o, points: points, start: nil, returnToStart: false)
            if len < bestLen - 1e-9 { best = o; bestLen = len }
        }
        return best
    }

    /// Order for stops whose coordinates may be missing: located stops are optimized, the rest follow in their original order.
    /// Returns indices into `coords`.
    static func order(coords: [LBRoutePoint?], start: LBRoutePoint?, returnToStart: Bool) -> [Int] {
        let located = coords.indices.filter { coords[$0] != nil }
        let missing = coords.indices.filter { coords[$0] == nil }
        let pts = located.map { coords[$0]! }
        let inner = optimize(points: pts, start: start, returnToStart: returnToStart)
        return inner.map { located[$0] } + missing
    }

    // MARK: Estimates

    /// Rough driving minutes from straight-line km: roads run ~1.35× the crow-flies distance at ~30 mph in town.
    /// Shown as an estimate only; replaced by Apple Maps ETAs when those come back.
    static func roughDriveMinutes(km: Double) -> Double {
        let roadMiles = miles(km) * 1.35
        return roadMiles / 30 * 60
    }

    static func durationText(minutes: Double) -> String {
        let m = Int(minutes.rounded())
        if m < 60 { return "\(m) min" }
        return "\(m / 60) h \(m % 60) min"
    }

    static func milesText(km: Double) -> String {
        let mi = miles(km)
        return mi < 10 ? String(format: "%.1f mi", mi) : "\(Int(mi.rounded())) mi"
    }

    // MARK: Addresses and links

    /// The address as geocoder / maps text: adds ", AL" when no state or ZIP is given (same rule as the job links).
    static func fullAddress(_ a: String) -> String {
        let t = a.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return t }
        return t.range(of: "\\b(AL|Alabama)\\b|\\b\\d{5}\\b", options: [.regularExpression, .caseInsensitive]) != nil ? t : t + ", AL"
    }

    /// Cache key for a geocoded address.
    static func cacheKey(_ a: String) -> String {
        fullAddress(a).lowercased().split(whereSeparator: { $0 == " " || $0 == "\n" }).joined(separator: " ")
    }

    static func coordText(_ p: LBRoutePoint) -> String { String(format: "%.6f,%.6f", p.lat, p.lon) }

    /// Apple Maps driving directions to one address (Apple Maps links take one destination).
    static func appleMapsURL(to address: String, from start: LBRoutePoint? = nil) -> URL? {
        var s = "https://maps.apple.com/?daddr=" + LawnBrosLogic.encode(fullAddress(address)) + "&dirflg=d"
        if let start { s += "&saddr=" + LawnBrosLogic.encode(coordText(start)) }
        return URL(string: s)
    }

    /// Google Maps directions through every stop (opens the Google Maps app when it's installed, else the website).
    /// Google keeps up to 9 waypoints on phones, so longer routes are cut to origin + 9 + destination.
    static func googleMapsURL(addresses: [String], start: LBRoutePoint?, returnToStart: Bool) -> URL? {
        var stops = addresses.map(fullAddress).filter { !$0.isEmpty }
        guard !stops.isEmpty else { return nil }
        var destination: String
        if returnToStart, let start {
            destination = coordText(start)
        } else {
            destination = stops.removeLast()
        }
        let waypoints = Array(stops.prefix(9))
        var s = "https://www.google.com/maps/dir/?api=1&travelmode=driving&destination=" + LawnBrosLogic.encode(destination)
        if let start { s += "&origin=" + LawnBrosLogic.encode(coordText(start)) }
        if !waypoints.isEmpty { s += "&waypoints=" + LawnBrosLogic.encode(waypoints.joined(separator: "|")) }
        return URL(string: s)
    }

    // MARK: Stops from Lawn Bros data

    static func stop(job j: LBJob, kind: LBRouteStop.Kind) -> LBRouteStop {
        LBRouteStop(id: "job:" + j.id, kind: kind, jobId: j.id, customerKey: nil, customer: j.customer, phone: j.phone,
                    address: j.address, service: j.service, price: j.price, date: j.date, time: j.time, status: j.status)
    }

    static func stop(customer c: LBCustomer) -> LBRouteStop {
        let latest = c.jobs.first
        return LBRouteStop(id: "cust:" + c.key, kind: .customer, jobId: nil, customerKey: c.key, customer: c.name, phone: c.phone,
                           address: c.address, service: latest?.service ?? c.services.first ?? "", price: latest?.price ?? 0,
                           date: "", time: "", status: "scheduled")
    }

    /// Jobs on `day` (cancelled left out), in time order.
    static func dayStops(_ jobs: [LBJob], day: String) -> [LBRouteStop] {
        LawnBrosLogic.jobs(on: day, jobs).filter(\.isActive).map { stop(job: $0, kind: .dayJob) }
    }

    /// Open jobs on other days that could be pulled into `day`, soonest first (overdue ones first of all).
    static func otherJobCandidates(_ jobs: [LBJob], day: String) -> [LBJob] {
        jobs.filter { $0.isOpen && $0.date != day }.sorted(by: LawnBrosLogic.byTime)
    }

    /// Customers with an address and no job on `day`; due-for-rebook first, then by name.
    static func customerCandidates(_ customers: [LBCustomer], jobs: [LBJob], day: String) -> [LBCustomer] {
        let busy = Set(LawnBrosLogic.jobs(on: day, jobs).filter(\.isActive).map { LawnBrosLogic.customerKey(name: $0.customer, phone: $0.phone) })
        return customers
            .filter { !$0.address.trimmingCharacters(in: .whitespaces).isEmpty && !busy.contains($0.key) }
            .sorted { a, b in a.due != b.due ? a.due : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending }
    }
}
