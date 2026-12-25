import CoreLocation
import Foundation
import MapKit

// Route day services: geocoding (cached on device, one request at a time), the phone's location
// (when-in-use, asked only when Route day needs it) and best-effort Apple Maps drive times.
// All free Apple APIs; nothing leaves the phone except the addresses Apple geocodes.

/// Address → coordinate, cached in UserDefaults so each address is looked up once.
@MainActor
final class LBRouteGeocoder {
    static let shared = LBRouteGeocoder()

    private let key = "lawnbros.route.geocache"
    private var cache: [String: [Double]]
    /// Addresses that failed this launch (not saved, so they're retried next time).
    private var failed: Set<String> = []
    private let geocoder = CLGeocoder()
    private var lastRequest: Date?

    init() {
        cache = (UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]]) ?? [:]
    }

    func cached(_ address: String) -> LBRoutePoint? {
        guard let v = cache[LBRouteLogic.cacheKey(address)], v.count == 2 else { return nil }
        return LBRoutePoint(lat: v[0], lon: v[1])
    }

    /// Looks the address up (cache first). Requests are spaced out to stay under Apple's geocoding limit.
    func locate(_ address: String) async -> LBRoutePoint? {
        let k = LBRouteLogic.cacheKey(address)
        guard !k.isEmpty else { return nil }
        if let p = cached(address) { return p }
        if failed.contains(k) { return nil }
        // Wait while another lookup is running (CLGeocoder handles one at a time).
        while geocoder.isGeocoding {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Task.isCancelled { return nil }
        }
        if let p = cached(address) { return p }
        if let last = lastRequest {
            let wait = 1.3 - Date().timeIntervalSince(last)   // ≤ ~45 a minute
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        }
        if Task.isCancelled { return nil }
        lastRequest = Date()
        do {
            let marks = try await geocoder.geocodeAddressString(LBRouteLogic.fullAddress(address))
            guard let c = marks.first?.location?.coordinate else { failed.insert(k); return nil }
            cache[k] = [c.latitude, c.longitude]
            UserDefaults.standard.set(cache, forKey: key)
            return LBRoutePoint(lat: c.latitude, lon: c.longitude)
        } catch {
            // Network errors aren't remembered as failures, so a later try can still work.
            if (error as? CLError)?.code == .geocodeFoundNoResult { failed.insert(k) }
            return nil
        }
    }

    /// Clears remembered failures (e.g. after an address was fixed).
    func retryFailed() { failed.removeAll() }
}

/// One-shot current location (when in use).
@MainActor
final class LBRouteLocator: NSObject, CLLocationManagerDelegate {
    static let shared = LBRouteLocator()

    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<LBRoutePoint?, Never>] = []
    /// Bumped per request, so an old timeout never ends a newer request.
    private var generation = 0

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var isDenied: Bool {
        let s = manager.authorizationStatus
        return s == .denied || s == .restricted
    }

    /// The phone's location, or nil when location is off, denied, or doesn't come within 10 seconds.
    func current() async -> LBRoutePoint? {
        switch manager.authorizationStatus {
        case .denied, .restricted: return nil
        default: break
        }
        if let l = manager.location, Date().timeIntervalSince(l.timestamp) < 120 {
            return LBRoutePoint(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
        }
        return await withCheckedContinuation { (c: CheckedContinuation<LBRoutePoint?, Never>) in
            waiting.append(c)
            generation += 1
            let gen = generation
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                manager.requestLocation()
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let self, self.generation == gen else { return }
                self.finish(nil)
            }
        }
    }

    private func finish(_ p: LBRoutePoint?) {
        let w = waiting
        waiting = []
        w.forEach { $0.resume(returning: p) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard !self.waiting.isEmpty else { return }
            switch status {
            case .authorizedWhenInUse, .authorizedAlways: self.manager.requestLocation()
            case .denied, .restricted: self.finish(nil)
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        let p = LBRoutePoint(lat: c.latitude, lon: c.longitude)
        Task { @MainActor in self.finish(p) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}

/// Apple Maps driving time for one leg (best effort; nil when unavailable).
enum LBRouteETA {
    struct Leg: Sendable { var seconds: Double; var meters: Double }

    @MainActor
    static func leg(from a: LBRoutePoint, to b: LBRoutePoint) async -> Leg? {
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: a.lat, longitude: a.lon)))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: b.lat, longitude: b.lon)))
        req.transportType = .automobile
        do {
            let r = try await MKDirections(request: req).calculateETA()
            return Leg(seconds: r.expectedTravelTime, meters: r.distance)
        } catch {
            return nil
        }
    }
}
