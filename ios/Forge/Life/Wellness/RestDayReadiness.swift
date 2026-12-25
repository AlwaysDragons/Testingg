import Foundation

/// Daily "train hard / train light / rest day" call, 0–100, from HRV and resting HR against your own
/// 30-day baseline, last night's sleep against your need, recent Hevy training load (sets in 48h and
/// training days in a row) and an optional 1–5 soreness / energy check-in stored on this device.
/// Pure: every input is passed in, nothing is guessed. A missing input is left out of the score and
/// named in `missing`; with no body signal and no check-in there is no score at all.
enum RestDayReadiness {
    enum Verdict: String, Equatable {
        case trainHard = "Train hard"
        case trainLight = "Train light"
        case rest = "Rest day"

        static func from(score: Int) -> Verdict {
            score >= 70 ? .trainHard : score >= 45 ? .trainLight : .rest
        }
    }

    /// Everything the score can use. nil = no data (never 0).
    struct Inputs: Equatable {
        var hrvToday: Double? = nil
        var hrvBaseline: Double? = nil
        var restingHrToday: Double? = nil
        var restingHrBaseline: Double? = nil
        var sleepHours: Double? = nil
        var sleepNeed: Double = RestDayReadiness.defaultSleepNeed
        /// nil when there's no Hevy history at all.
        var setsLast48h: Int? = nil
        var consecutiveTrainingDays: Int = 0
        var musclesLast48h: [String] = []
        /// 1 = not sore, 5 = very sore.
        var soreness: Int? = nil
        /// 1 = drained, 5 = great.
        var energy: Int? = nil
        /// Plain-words notes for inputs that exist but can't be used yet (e.g. "HRV: 3 of 5 days for a baseline").
        var missing: [String] = []
    }

    struct Factor: Equatable, Identifiable {
        var id: String { name }
        let name: String
        let score: Int
        let weight: Double
        /// "HRV 12% below your normal"
        let reason: String
        /// "HRV low", for the one-line assistant context.
        let tag: String
        /// How far this factor pulls the total from neutral (70), weighted. Negative pulls down.
        var pull: Double { weight * Double(score - 70) }
    }

    struct Result: Equatable {
        let score: Int
        let verdict: Verdict
        let factors: [Factor]
        let missing: [String]

        /// The two factors that moved the score most, in the direction of the verdict.
        var topReasons: [Factor] {
            let sorted: [Factor]
            if verdict == .trainHard {
                sorted = factors.sorted { $0.pull > $1.pull }
            } else {
                sorted = factors.filter { $0.pull < 0 }.sorted { $0.pull < $1.pull }
            }
            return Array(sorted.prefix(2))
        }

        /// "Readiness: 72 Train light (HRV low)"
        var contextLine: String {
            let tags = topReasons.map(\.tag)
            return "Readiness: \(score) \(verdict.rawValue)" + (tags.isEmpty ? "" : " (\(tags.joined(separator: ", ")))")
        }
    }

    static let defaultSleepNeed = 7.5
    static let minBaselineDays = 5
    static let baselineDays = 30

    static let weights: [String: Double] = [
        "HRV": 0.30, "Resting HR": 0.15, "Sleep": 0.25, "Training load": 0.15, "Soreness": 0.075, "Energy": 0.075,
    ]

    static func clamp(_ v: Double) -> Int { Int(max(0, min(100, v)).rounded()) }

    /// Score from inputs, or nil when there's nothing about your body today (training load alone isn't readiness).
    static func score(_ i: Inputs) -> Result? {
        var f: [Factor] = []
        func add(_ name: String, _ score: Int, _ reason: String, _ tag: String) {
            f.append(Factor(name: name, score: score, weight: weights[name] ?? 0, reason: reason, tag: tag))
        }

        if let t = i.hrvToday, let b = i.hrvBaseline, b > 0 {
            let pct = (t / b - 1) * 100
            let p = Int(abs(pct).rounded())
            let reason = p < 3 ? "HRV right at your normal" : "HRV \(p)% \(pct < 0 ? "below" : "above") your normal"
            add("HRV", clamp(70 + pct * 2), reason, pct <= -3 ? "HRV low" : pct >= 3 ? "HRV high" : "HRV normal")
        }
        if let t = i.restingHrToday, let b = i.restingHrBaseline, b > 0 {
            let pct = (t / b - 1) * 100
            let p = Int(abs(pct).rounded())
            let reason = p < 3 ? "Resting heart rate at your normal" : "Resting heart rate \(p)% \(pct > 0 ? "above" : "below") normal"
            add("Resting HR", clamp(70 - pct * 4), reason, pct >= 3 ? "resting HR high" : pct <= -3 ? "resting HR low" : "resting HR normal")
        }
        if let h = i.sleepHours {
            let short = i.sleepNeed - h
            let reason = short <= 0 ? String(format: "Slept %.1f h, enough", h) : String(format: "Slept %.1f h of the %.1f h you need", h, i.sleepNeed)
            add("Sleep", short <= 0 ? 100 : clamp(100 - short * 25), reason, short >= 0.5 ? "sleep short" : "slept well")
        }
        let hasBody = !f.isEmpty
        if let sets = i.setsLast48h {
            let fromSets = 100 - Double(max(0, sets - 10)) * 2
            let fromStreak = 100 - Double(max(0, i.consecutiveTrainingDays - 2)) * 20
            let s = clamp(min(fromSets, fromStreak))
            let reason: String
            if fromStreak < fromSets {
                reason = "\(i.consecutiveTrainingDays) training days in a row"
            } else if sets > 0 {
                let muscles = i.musclesLast48h.prefix(3).map { $0.lowercased() }.joined(separator: ", ")
                reason = "\(sets) sets in the last 48 h" + (muscles.isEmpty ? "" : " (\(muscles))")
            } else {
                reason = "No lifting in the last 48 h"
            }
            add("Training load", s, reason, s < 60 ? "high training load" : "fresh legs")
        }
        if let s = i.soreness, (1...5).contains(s) {
            add("Soreness", clamp(Double(5 - s) / 4 * 100), "You rated soreness \(s) of 5", s >= 4 ? "sore" : "not sore")
        }
        if let e = i.energy, (1...5).contains(e) {
            add("Energy", clamp(Double(e - 1) / 4 * 100), "You rated energy \(e) of 5", e <= 2 ? "low energy" : "good energy")
        }
        let hasCheckIn = i.soreness != nil || i.energy != nil
        guard hasBody || hasCheckIn else { return nil }
        let total = f.reduce(0.0) { $0 + $1.weight }
        guard total > 0 else { return nil }
        let raw = f.reduce(0.0) { $0 + Double($1.score) * $1.weight } / total
        let score = Int(raw.rounded())
        return Result(score: score, verdict: .from(score: score), factors: f, missing: i.missing)
    }

    // MARK: Building inputs from Apple Health + Hevy

    /// Today's value and a baseline (mean of the other readings in the last 30 days) for one signal,
    /// only when the latest reading is from the last 2 days. Adds a plain note to `missing` otherwise.
    static func signal(_ series: [DailyMetric], name: String, now: Date, calendar: Calendar, missing: inout [String]) -> (Double, Double)? {
        guard let latest = series.max(by: { $0.date < $1.date }) else {
            missing.append("\(name): no readings from Apple Health")
            return nil
        }
        guard ReadinessGate.isFresh(latest.date, now: now, calendar: calendar) else {
            missing.append("\(name): last reading \(latest.date.formatted(.dateTime.month(.abbreviated).day()))")
            return nil
        }
        let cutoff = calendar.date(byAdding: .day, value: -baselineDays, to: calendar.startOfDay(for: now)) ?? now
        let others = series.filter { $0.date >= cutoff && $0.date != latest.date }.map(\.value)
        guard others.count >= minBaselineDays else {
            missing.append("\(name): \(others.count) of \(minBaselineDays) days needed for your normal")
            return nil
        }
        return (latest.value, others.reduce(0, +) / Double(others.count))
    }

    /// Last night's sleep: a reading dated today or yesterday.
    static func lastNight(_ sleep: [DailyMetric], now: Date, calendar: Calendar, missing: inout [String]) -> Double? {
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
              let night = sleep.filter({ $0.date >= yesterday }).max(by: { $0.date < $1.date }) else {
            missing.append("Sleep: nothing for last night")
            return nil
        }
        return night.value
    }

    /// Distinct calendar days with a workout, counted back from today (or from yesterday if today has none).
    static func consecutiveDays(_ days: [Date], now: Date, calendar: Calendar) -> Int {
        let set = Set(days.map { calendar.startOfDay(for: $0) })
        var day = calendar.startOfDay(for: now)
        if !set.contains(day) { day = calendar.date(byAdding: .day, value: -1, to: day) ?? day }
        var n = 0
        while set.contains(day) {
            n += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return n
    }

    /// Working sets in the last 48 h and the muscles they hit (most sets first).
    static func load(_ workouts: [HevyWorkout], primary: (HevyExercise) -> MuscleGroup, now: Date) -> (sets: Int, muscles: [String]) {
        let since = now.addingTimeInterval(-48 * 3600)
        var sets = 0
        var byMuscle: [String: Int] = [:]
        for w in workouts where w.startTime >= since && w.startTime <= now {
            for e in w.exercises {
                let n = e.workingSets.count
                sets += n
                let g = primary(e)
                if g != .other && g != .cardio { byMuscle[g.display, default: 0] += n }
            }
        }
        return (sets, byMuscle.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key))
    }

    static func inputs(health: HealthData, workouts: [HevyWorkout], primary: (HevyExercise) -> MuscleGroup, checkIn: CheckIn?,
                       sleepNeed: Double = defaultSleepNeed, now: Date = Date(), calendar: Calendar = .current) -> Inputs {
        var i = Inputs()
        var missing: [String] = []
        if let s = signal(health.hrv, name: "HRV", now: now, calendar: calendar, missing: &missing) { i.hrvToday = s.0; i.hrvBaseline = s.1 }
        if let s = signal(health.restingHr, name: "Resting HR", now: now, calendar: calendar, missing: &missing) { i.restingHrToday = s.0; i.restingHrBaseline = s.1 }
        i.sleepHours = lastNight(health.sleepHours, now: now, calendar: calendar, missing: &missing)
        i.sleepNeed = sleepNeed
        if workouts.isEmpty {
            missing.append("Training load: no Hevy workouts synced")
        } else {
            let l = load(workouts, primary: primary, now: now)
            i.setsLast48h = l.sets
            i.musclesLast48h = l.muscles
            i.consecutiveTrainingDays = consecutiveDays(workouts.map(\.startTime), now: now, calendar: calendar)
        }
        i.soreness = checkIn?.soreness
        i.energy = checkIn?.energy
        i.missing = missing
        return i
    }

    // MARK: Daily check-in (on this device only)

    struct CheckIn: Codable, Equatable {
        var soreness: Int?
        var energy: Int?
    }

    private static func key(_ day: Date, calendar: Calendar) -> String { "wellness.checkin." + LifeCoding.dayString(day, calendar: calendar) }

    static func loadCheckIn(on day: Date = Date(), calendar: Calendar = .current, defaults: UserDefaults = .standard) -> CheckIn? {
        guard let data = defaults.data(forKey: key(day, calendar: calendar)) else { return nil }
        return try? JSONDecoder().decode(CheckIn.self, from: data)
    }

    static func saveCheckIn(_ c: CheckIn?, on day: Date = Date(), calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        let k = key(day, calendar: calendar)
        if let c, c.soreness != nil || c.energy != nil, let data = try? JSONEncoder().encode(c) {
            defaults.set(data, forKey: k)
        } else {
            defaults.removeObject(forKey: k)
        }
    }
}

extension AppModel {
    /// Today's rest-day readiness inputs from Apple Health, Hevy and today's check-in.
    var restDayInputs: RestDayReadiness.Inputs {
        let r = resolver
        return RestDayReadiness.inputs(health: health, workouts: workouts, primary: { r.primary($0) },
                                       checkIn: RestDayReadiness.loadCheckIn())
    }

    /// nil in demo mode (demo data isn't you) and when there's nothing about your body today.
    var restDayReadiness: RestDayReadiness.Result? {
        demoMode ? nil : RestDayReadiness.score(restDayInputs)
    }
}
