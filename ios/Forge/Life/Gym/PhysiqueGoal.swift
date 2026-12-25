import Foundation

/// Physique goal settings, stored on this device only (UserDefaults JSON). Weights in kg, height in cm.
/// Nothing is prefilled unless real data exists.
struct PhysiqueGoal: Codable, Equatable {
    var targetKg: Double?
    var targetDate: Date
    var heightCm: Double?
    var startKg: Double?
    var startDate: Date?
    var note: String = ""

    /// Dec 31 2026 (local calendar).
    static var defaultTargetDate: Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31)) ?? Date()
    }

    static let storageKey = "physique.goal"

    static func load(_ defaults: UserDefaults = .standard) -> PhysiqueGoal? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(PhysiqueGoal.self, from: data)
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// Bodyweight trend math for the physique goal. Pure.
enum PhysiqueMath {
    struct WeighIn: Equatable {
        let date: Date
        let kg: Double
    }

    struct WeekAverage: Equatable, Identifiable {
        var id: Date { weekStart }
        let weekStart: Date
        let kg: Double
        let count: Int
    }

    enum Status: Equatable { case reached, ahead, onTrack, behind, notEnoughData }

    struct Progress: Equatable {
        /// 7-day average ending at the latest weigh-in.
        let currentKg: Double
        /// kg per week from the last 4 weeks (negative = losing); nil with too little data.
        let ratePerWeek: Double?
        /// kg per week needed from now to hit the target by its date; nil when the date has passed.
        let neededPerWeek: Double?
        /// When the target is reached at the current rate; nil when not moving toward it.
        let projectedDate: Date?
        let status: Status
    }

    /// Readings within this of the target count as reached.
    static let reachedToleranceKg = 0.5
    /// Projected this many days before the target date or more → ahead.
    static let aheadDays = 14

    /// One weigh-in per day (the latest reading of the day) from Apple Health, stored metrics and measurements.
    static func merge(_ sources: [[WeighIn]], calendar: Calendar = .current) -> [WeighIn] {
        var byDay: [Date: WeighIn] = [:]
        for w in sources.joined() where w.kg > 0 {
            let day = calendar.startOfDay(for: w.date)
            if let e = byDay[day], e.date >= w.date { continue }
            byDay[day] = w
        }
        return byDay.values.sorted { $0.date < $1.date }
    }

    /// A weight with its unit in kg; nil for non-weight units. No unit counts as kg (Apple Health's stored unit).
    static func kg(_ value: Double, unit: String?) -> Double? {
        switch (unit ?? "kg").lowercased() {
        case "kg", "kgs", "kilogram", "kilograms", "": return value
        case "lb", "lbs", "pound", "pounds": return value / Fmt.kgToLb
        default: return nil
        }
    }

    /// Average per week (weeks start on the calendar's first weekday), oldest first.
    static func weeklyAverages(_ points: [WeighIn], calendar: Calendar = .current) -> [WeekAverage] {
        var groups: [Date: [Double]] = [:]
        for p in points {
            let start = calendar.dateInterval(of: .weekOfYear, for: p.date)?.start ?? calendar.startOfDay(for: p.date)
            groups[start, default: []].append(p.kg)
        }
        return groups.map { WeekAverage(weekStart: $0.key, kg: $0.value.reduce(0, +) / Double($0.value.count), count: $0.value.count) }
            .sorted { $0.weekStart < $1.weekStart }
    }

    /// Average of readings in the 7 days ending at the latest one.
    static func current(_ points: [WeighIn]) -> Double? {
        guard let latest = points.map(\.date).max() else { return nil }
        let recent = points.filter { latest.timeIntervalSince($0.date) < 7 * 86_400 }
        return recent.isEmpty ? nil : recent.map(\.kg).reduce(0, +) / Double(recent.count)
    }

    /// Least-squares slope in kg per week over the last `days` days before the latest reading.
    /// Nil with fewer than 3 readings or less than 7 days between first and last.
    static func ratePerWeek(_ points: [WeighIn], days: Int = 28) -> Double? {
        guard let latest = points.map(\.date).max() else { return nil }
        let window = points.filter { latest.timeIntervalSince($0.date) <= Double(days) * 86_400 }
        guard window.count >= 3, let first = window.map(\.date).min(), latest.timeIntervalSince(first) >= 7 * 86_400 else { return nil }
        let xs = window.map { $0.date.timeIntervalSince(first) / (7 * 86_400) }
        let ys = window.map(\.kg)
        let n = Double(window.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        let sxx = zip(xs, xs).map { ($0 - mx) * ($1 - mx) }.reduce(0, +)
        guard sxx > 0 else { return nil }
        let sxy = zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +)
        return sxy / sxx
    }

    /// kg per week needed to go from `current` to `target` by `date`; nil when the date isn't in the future.
    static func neededPerWeek(current: Double, target: Double, by date: Date, now: Date) -> Double? {
        let weeks = date.timeIntervalSince(now) / (7 * 86_400)
        guard weeks > 0 else { return nil }
        return (target - current) / weeks
    }

    /// Date the target is reached at `rate`; nil when the rate is zero or points away from the target.
    static func projectedDate(current: Double, target: Double, rate: Double?, now: Date) -> Date? {
        guard let rate, abs(rate) > 0.01 else { return nil }
        let delta = target - current
        guard delta * rate > 0 else { return nil }
        return now.addingTimeInterval(delta / rate * 7 * 86_400)
    }

    static func progress(points: [WeighIn], target: Double, by date: Date, now: Date = Date()) -> Progress? {
        guard let cur = current(points) else { return nil }
        let rate = ratePerWeek(points)
        let needed = neededPerWeek(current: cur, target: target, by: date, now: now)
        let projected = projectedDate(current: cur, target: target, rate: rate, now: now)
        let status: Status
        if abs(target - cur) <= reachedToleranceKg {
            status = .reached
        } else if rate == nil {
            status = .notEnoughData
        } else if let projected, projected <= date {
            status = date.timeIntervalSince(projected) >= Double(aheadDays) * 86_400 ? .ahead : .onTrack
        } else {
            status = .behind
        }
        return Progress(currentKg: cur, ratePerWeek: rate, neededPerWeek: needed, projectedDate: projected, status: status)
    }

    /// A weigh-in is due when the last one is 7 or more days old (or there is none).
    static func weighInDue(last: Date?, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let last else { return true }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: now)).day ?? 0
        return days >= 7
    }

    /// BMI from kg and cm; nil without a height.
    static func bmi(kg: Double, heightCm: Double?) -> Double? {
        guard let h = heightCm, h > 0 else { return nil }
        let m = h / 100
        return kg / (m * m)
    }
}
