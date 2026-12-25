import CoreLocation
import Foundation
import Observation

// Lawn Bros weather: fetches the Open-Meteo forecast (free, no key) and keeps it for 30 minutes.
// Where: the phone's location when Forge already has location access and Route day starts from
// "My location"; else the Route day home address (geocoded with the same cache); else Hoover.
// Location is never asked for here: Route day is where that permission is requested.

@Observable
@MainActor
final class LBWeatherStore {
    static let shared = LBWeatherStore()

    private(set) var forecast: LBWeatherForecast?
    /// "Current location", "Home address" or "Hoover".
    private(set) var placeLabel = ""
    private(set) var loading = false
    /// Set when the last fetch failed (an older forecast may still show).
    private(set) var failed = false

    private let cacheKey = "lawnbros.weather.cache"
    private let placeKey = "lawnbros.weather.place"
    /// Hoover, AL: the business's home base, used when nothing better is known.
    static let fallback = LBRoutePoint(lat: 33.3762, lon: -86.8113)

    init() {
        if let d = UserDefaults.standard.data(forKey: cacheKey),
           let f = try? JSONDecoder().decode(LBWeatherForecast.self, from: d) {
            forecast = f
            placeLabel = UserDefaults.standard.string(forKey: placeKey) ?? ""
        }
    }

    /// Refreshes when the forecast is older than 30 minutes, for another place, or `force` is set.
    func refresh(force: Bool = false) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let (point, label) = await resolvePlace()
        if !force, let f = forecast, LBWeatherLogic.isFresh(f, lat: point.lat, lon: point.lon) { return }
        guard let url = LBWeatherLogic.url(lat: point.lat, lon: point.lon) else { return }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let f = LBWeatherLogic.parse(data, lat: point.lat, lon: point.lon) else {
                failed = true
                return
            }
            forecast = f
            placeLabel = label
            failed = false
            if let d = try? JSONEncoder().encode(f) { UserDefaults.standard.set(d, forKey: cacheKey) }
            UserDefaults.standard.set(label, forKey: placeKey)
        } catch {
            failed = true
        }
    }

    private func resolvePlace() async -> (LBRoutePoint, String) {
        let d = UserDefaults.standard
        let startMode = d.string(forKey: "lawnbros.route.start") ?? "location"
        let home = (d.string(forKey: "lawnbros.route.home") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let status = CLLocationManager().authorizationStatus
        let allowed = status == .authorizedWhenInUse || status == .authorizedAlways
        if startMode == "location" && allowed, let p = await LBRouteLocator.shared.current() {
            return (p, "Current location")
        }
        if !home.isEmpty, let p = await LBRouteGeocoder.shared.locate(home) {
            return (p, "Home address")
        }
        if allowed, let p = await LBRouteLocator.shared.current() {
            return (p, "Current location")
        }
        return (Self.fallback, "Hoover")
    }
}
