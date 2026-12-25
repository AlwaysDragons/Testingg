import Foundation

// Lawn Bros weather check: pure parsing and rain logic for the Open-Meteo forecast (free, no key).
// No network or UI here, so it's unit-tested in LawnBrosWeatherTests.
// Times from Open-Meteo come in the location's local time ("2026-12-25T14:00", timezone=auto),
// so days and hours are kept as plain "YYYY-MM-DD" strings and hour numbers, like the jobs.

/// One forecast hour.
struct LBWeatherHour: Codable, Hashable, Sendable {
    /// "YYYY-MM-DD" (local to the forecast location).
    var day: String
    /// 0...23
    var hour: Int
    /// Chance of rain, 0...100.
    var rainChance: Int
    /// Millimetres in that hour.
    var precipMM: Double
    var tempF: Double?
    var code: Int?
}

/// One forecast day.
struct LBWeatherDay: Codable, Hashable, Sendable {
    var day: String
    var code: Int?
    var highF: Double?
    var lowF: Double?
    var precipMM: Double
    /// Highest chance of rain that day, 0...100.
    var rainChance: Int
}

struct LBWeatherForecast: Codable, Hashable, Sendable {
    var hours: [LBWeatherHour]
    var days: [LBWeatherDay]
    var fetchedAt: Date
    var lat: Double
    var lon: Double
}

/// A run of work hours where rain is likely. `endHour` is exclusive (14, 15, 16 → 14..<17, "2–5 PM").
struct LBRainWindow: Hashable, Sendable {
    var startHour: Int
    var endHour: Int
    /// Highest chance of rain in the window.
    var peak: Int
    var hours: Int { endHour - startHour }
}

enum LBWeatherLogic {
    /// Work hours checked for rain: 7 AM to 7 PM.
    static let workStart = 7
    static let workEnd = 19
    /// An hour counts as rainy at this chance or higher.
    static let rainThreshold = 50
    /// The forecast is reused for this long before it's fetched again.
    static let cacheSeconds: TimeInterval = 30 * 60

    // MARK: Request / response

    static func url(lat: Double, lon: Double) -> URL? {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        c?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.3f", lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.3f", lon)),
            URLQueryItem(name: "hourly", value: "precipitation_probability,precipitation,temperature_2m,weathercode"),
            URLQueryItem(name: "daily", value: "weathercode,temperature_2m_max,temperature_2m_min,precipitation_sum,precipitation_probability_max"),
            URLQueryItem(name: "temperature_unit", value: "fahrenheit"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "7"),
        ]
        return c?.url
    }

    private struct Response: Decodable {
        struct Hourly: Decodable {
            var time: [String]
            var rain: [Double?]?
            var precip: [Double?]?
            var temp: [Double?]?
            var code: [Double?]?
            var code2: [Double?]?
            enum CodingKeys: String, CodingKey {
                case time, precip = "precipitation", rain = "precipitation_probability", temp = "temperature_2m"
                case code = "weathercode", code2 = "weather_code"
            }
        }
        struct Daily: Decodable {
            var time: [String]
            var code: [Double?]?
            var code2: [Double?]?
            var high: [Double?]?
            var low: [Double?]?
            var precip: [Double?]?
            var rain: [Double?]?
            enum CodingKeys: String, CodingKey {
                case time, code = "weathercode", code2 = "weather_code", high = "temperature_2m_max", low = "temperature_2m_min"
                case precip = "precipitation_sum", rain = "precipitation_probability_max"
            }
        }
        var hourly: Hourly?
        var daily: Daily?
    }

    private static func at(_ a: [Double?]?, _ i: Int) -> Double? {
        guard let a, i < a.count else { return nil }
        return a[i]
    }

    /// "2026-12-25T14:00" → ("2026-12-25", 14).
    static func splitTime(_ s: String) -> (day: String, hour: Int)? {
        let parts = s.split(separator: "T")
        guard parts.count == 2, parts[0].count == 10, let h = Int(parts[1].prefix(2)), (0..<24).contains(h) else { return nil }
        return (String(parts[0]), h)
    }

    /// Parses an Open-Meteo forecast. Nil when the body isn't a forecast.
    static func parse(_ data: Data, lat: Double, lon: Double, now: Date = Date()) -> LBWeatherForecast? {
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        var hours: [LBWeatherHour] = []
        if let h = r.hourly {
            for (i, t) in h.time.enumerated() {
                guard let st = splitTime(t) else { continue }
                let code = at(h.code, i) ?? at(h.code2, i)
                hours.append(LBWeatherHour(day: st.day, hour: st.hour,
                                           rainChance: Int((at(h.rain, i) ?? 0).rounded()),
                                           precipMM: max(0, at(h.precip, i) ?? 0),
                                           tempF: at(h.temp, i),
                                           code: code.map { Int($0) }))
            }
        }
        var days: [LBWeatherDay] = []
        if let d = r.daily {
            for (i, t) in d.time.enumerated() where t.count == 10 {
                let code = at(d.code, i) ?? at(d.code2, i)
                days.append(LBWeatherDay(day: t, code: code.map { Int($0) }, highF: at(d.high, i), lowF: at(d.low, i),
                                         precipMM: max(0, at(d.precip, i) ?? 0),
                                         rainChance: Int((at(d.rain, i) ?? 0).rounded())))
            }
        }
        guard !hours.isEmpty || !days.isEmpty else { return nil }
        return LBWeatherForecast(hours: hours, days: days, fetchedAt: now, lat: lat, lon: lon)
    }

    static func isFresh(_ f: LBWeatherForecast, lat: Double, lon: Double, now: Date = Date()) -> Bool {
        now.timeIntervalSince(f.fetchedAt) < cacheSeconds && now >= f.fetchedAt
            && abs(f.lat - lat) < 0.02 && abs(f.lon - lon) < 0.02
    }

    // MARK: Rain

    /// The day's hours inside work hours, in order.
    static func workHours(_ f: LBWeatherForecast, day: String) -> [LBWeatherHour] {
        f.hours.filter { $0.day == day && $0.hour >= workStart && $0.hour < workEnd }.sorted { $0.hour < $1.hour }
    }

    /// Runs of consecutive hours at or above `threshold`.
    static func rainWindows(_ hours: [LBWeatherHour], threshold: Int = rainThreshold) -> [LBRainWindow] {
        var out: [LBRainWindow] = []
        var current: LBRainWindow?
        for h in hours.sorted(by: { $0.hour < $1.hour }) {
            if h.rainChance >= threshold {
                if var c = current, c.endHour == h.hour {
                    c.endHour = h.hour + 1
                    c.peak = max(c.peak, h.rainChance)
                    current = c
                } else {
                    if let c = current { out.append(c) }
                    current = LBRainWindow(startHour: h.hour, endHour: h.hour + 1, peak: h.rainChance)
                }
            } else if let c = current {
                out.append(c)
                current = nil
            }
        }
        if let c = current { out.append(c) }
        return out
    }

    /// The window worth warning about: highest chance, then longest, then earliest.
    static func mainRainWindow(_ f: LBWeatherForecast, day: String) -> LBRainWindow? {
        rainWindows(workHours(f, day: day)).max { a, b in
            if a.peak != b.peak { return a.peak < b.peak }
            if a.hours != b.hours { return a.hours < b.hours }
            return a.startHour > b.startHour
        }
    }

    /// Rain most of the work day: 3+ likely-rain work hours, or 2.5 mm+ during work hours.
    /// Without hourly data, falls back to the daily numbers (60%+ and 2 mm+).
    static func isRainy(_ f: LBWeatherForecast, day: String) -> Bool {
        let hrs = workHours(f, day: day)
        if !hrs.isEmpty {
            let likely = hrs.filter { $0.rainChance >= rainThreshold }.count
            let mm = hrs.reduce(0) { $0 + $1.precipMM }
            return likely >= 3 || mm >= 2.5
        }
        guard let d = f.days.first(where: { $0.day == day }) else { return false }
        return d.rainChance >= 60 && d.precipMM >= 2
    }

    /// A good day to work: every work hour under 30% and under 1 mm in total.
    static func isDry(_ f: LBWeatherForecast, day: String) -> Bool {
        let hrs = workHours(f, day: day)
        if !hrs.isEmpty {
            return (hrs.map(\.rainChance).max() ?? 0) < 30 && hrs.reduce(0) { $0 + $1.precipMM } < 1
        }
        guard let d = f.days.first(where: { $0.day == day }) else { return false }
        return d.rainChance < 30 && d.precipMM < 1
    }

    /// The first dry forecast day after `day` (Sundays skipped unless `skipSundays` is false).
    static func nextDryDay(after day: String, in f: LBWeatherForecast, skipSundays: Bool = true, calendar: Calendar = .current) -> String? {
        let days = Set(f.days.map(\.day)).union(f.hours.map(\.day)).filter { $0 > day }.sorted()
        return days.first { d in
            if skipSundays, let date = LawnBrosLogic.date(fromDay: d, calendar: calendar), calendar.component(.weekday, from: date) == 1 { return false }
            return isDry(f, day: d)
        }
    }

    /// Timed jobs that overlap a rain window (a job lasts its duration, at least an hour).
    static func jobsInWindow(_ jobs: [LBJob], window: LBRainWindow) -> [LBJob] {
        jobs.filter { j in
            let p = j.time.split(separator: ":").compactMap { Int($0) }
            guard let h = p.first, (0..<24).contains(h) else { return false }
            let start = h * 60 + (p.count > 1 ? p[1] : 0)
            let end = start + max(j.duration, 60)
            return start < window.endHour * 60 && end > window.startHour * 60
        }
    }

    /// Open jobs on `day` moved to `to` (everything else on each job is kept).
    static func moved(_ jobs: [LBJob], from day: String, to: String) -> [LBJob] {
        jobs.filter { $0.date == day && $0.isOpen }.map { j in
            var m = j
            m.date = to
            return m
        }
    }

    /// The first rainy day from `today` through `days` days ahead that has open jobs.
    static func upcomingRainyDayWithJobs(_ jobs: [LBJob], forecast f: LBWeatherForecast, today: String, days: Int = 6) -> (day: String, count: Int)? {
        for i in 0...max(0, days) {
            let d = LawnBrosLogic.addDays(today, i)
            let n = jobs.filter { $0.date == d && $0.isOpen }.count
            if n > 0 && isRainy(f, day: d) { return (d, n) }
        }
        return nil
    }

    // MARK: Text

    /// 14 → "2 PM", 0 → "12 AM".
    static func hourLabel(_ h: Int) -> String {
        let hh = ((h % 24) + 24) % 24
        let h12 = hh % 12 == 0 ? 12 : hh % 12
        return "\(h12) \(hh < 12 ? "AM" : "PM")"
    }

    /// "2–5 PM", "11 AM–2 PM".
    static func rangeText(_ w: LBRainWindow) -> String {
        let s = ((w.startHour % 24) + 24) % 24, e = ((w.endHour % 24) + 24) % 24
        let sameHalf = (s < 12) == (e < 12) && e != 0
        if sameHalf {
            let s12 = s % 12 == 0 ? 12 : s % 12
            return "\(s12)–" + hourLabel(e)
        }
        return hourLabel(s) + "–" + hourLabel(e)
    }

    /// "Rain likely 2–5 PM (70%)".
    static func warningText(_ w: LBRainWindow) -> String {
        "Rain likely \(rangeText(w)) (\(w.peak)%)"
    }

    /// WMO weather code → short text.
    static func conditionText(_ code: Int?) -> String {
        guard let c = code else { return "" }
        switch c {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51, 53, 55, 56, 57: return "Drizzle"
        case 61, 63, 66: return "Rain"
        case 65, 67: return "Heavy rain"
        case 71, 73, 75, 77: return "Snow"
        case 80, 81: return "Showers"
        case 82: return "Heavy showers"
        case 85, 86: return "Snow showers"
        case 95, 96, 99: return "Thunderstorms"
        default: return ""
        }
    }

    /// WMO weather code → SF Symbol.
    static func symbol(_ code: Int?) -> String {
        guard let c = code else { return "cloud" }
        switch c {
        case 0, 1: return "sun.max"
        case 2: return "cloud.sun"
        case 3: return "cloud"
        case 45, 48: return "cloud.fog"
        case 51, 53, 55, 56, 57: return "cloud.drizzle"
        case 61, 63, 65, 66, 67, 80, 81, 82: return "cloud.rain"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow"
        case 95, 96, 99: return "cloud.bolt.rain"
        default: return "cloud"
        }
    }

    /// "72°" (rounded), "" when unknown.
    static func tempText(_ f: Double?) -> String {
        guard let f else { return "" }
        return "\(Int(f.rounded()))°"
    }
}
