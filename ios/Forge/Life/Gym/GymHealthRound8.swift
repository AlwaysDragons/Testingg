import Foundation

// Round 8 (gym & health): small pure helpers behind visible touches. No numbers are made up:
// every line here is worked out from what was logged or what Apple Health sent.

/// Plates to load on each side of a barbell for the weight on screen. Standard gym plates;
/// what can't be made with them is said ("+ 1 lb short"), never rounded away.
enum PlateLoad {
    struct Plan: Equatable {
        let bar: Double
        /// Heaviest first, one entry per plate on one side.
        let perSide: [Double]
        /// Weight the plates couldn't make up (total, both sides), 0 when exact.
        let shortBy: Double
    }

    static func bar(lbs: Bool) -> Double { lbs ? 45 : 20 }
    static func plates(lbs: Bool) -> [Double] { lbs ? [45, 35, 25, 10, 5, 2.5] : [25, 20, 15, 10, 5, 2.5, 1.25] }

    /// Barbell lifts as Hevy names them ("Bench Press (Barbell)", "Squat (Barbell)").
    static func isBarbell(_ title: String) -> Bool { title.lowercased().contains("barbell") }

    /// nil when the weight is below the empty bar or isn't a real number.
    static func plan(total: Double, lbs: Bool) -> Plan? {
        let bar = bar(lbs: lbs)
        guard total.isFinite, total >= bar, total < 2_000 else { return nil }
        var side = (total - bar) / 2
        var out: [Double] = []
        for p in plates(lbs: lbs) {
            while side + 1e-6 >= p { out.append(p); side -= p }
        }
        let short = side * 2
        return Plan(bar: bar, perSide: out, shortBy: short < 0.01 ? 0 : short)
    }

    /// "Per side: 45 · 25 · 5" / "Just the bar (45 lb)", with "(1 lb short)" when the plates can't make it.
    static func line(total: Double, lbs: Bool) -> String? {
        guard let p = plan(total: total, lbs: lbs) else { return nil }
        let unit = lbs ? "lb" : "kg"
        var s = p.perSide.isEmpty
            ? "Just the bar (\(num(p.bar)) \(unit))"
            : "Per side: " + p.perSide.map(num).joined(separator: " · ")
        if p.shortBy > 0 { s += " (\(num(p.shortBy)) \(unit) short)" }
        return s
    }

    /// VoiceOver: "Load 45, 25 and 5 pounds on each side".
    static func spoken(total: Double, lbs: Bool) -> String? {
        guard let p = plan(total: total, lbs: lbs) else { return nil }
        let word = lbs ? "pounds" : "kilograms"
        guard !p.perSide.isEmpty else { return "Just the bar, \(num(p.bar)) \(word)" }
        let names = p.perSide.map(num)
        let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return "Load \(list) \(word) on each side" + (p.shortBy > 0 ? ", \(num(p.shortBy)) short" : "")
    }

    static func num(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: v * 10 == (v * 10).rounded() ? "%.1f" : "%.2f", v)
    }
}

/// The short line under each nutrition ring: what's left, or how far past the goal.
enum NutritionLeft {
    /// "62 g to go" · "Goal met" · "180 kcal over" (calories only; more protein or water is never "over").
    /// `format` turns an amount into text in the user's unit ("62 g", "24 fl oz").
    static func line(metric: String, today: Double, goal: Double, format: (Double) -> String) -> String? {
        let p = NutritionGoals.progress(today: today, goal: goal)
        guard let left = p.remaining else { return nil }
        if left > 0 { return "\(format(left)) to go" }
        if metric == "calories", p.today - p.goal >= 1 { return "\(format(p.today - p.goal)) over" }
        return "Goal met"
    }
}

/// Last 7 days of one daily habit, oldest first: a dot per day, filled when it was logged.
enum HabitWeek {
    struct Day: Equatable {
        let date: Date
        let done: Bool
    }

    /// Daily habits only: weekly / monthly ones count for the whole period, so a day row would mislead.
    static func isDaily(recurrence: String?) -> Bool {
        let r = recurrence?.uppercased() ?? ""
        return !r.contains("FREQ=WEEKLY") && !r.contains("FREQ=MONTHLY")
    }

    static func days(itemId: UUID, logs: [LogEntry], now: Date = Date(), calendar: Calendar = .current, doneToday: Bool? = nil) -> [Day] {
        let today = calendar.startOfDay(for: now)
        let mine = logs.filter { $0.itemId == itemId }
        return (0..<7).reversed().compactMap { back in
            guard let d = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            var done = mine.contains { calendar.isDate($0.loggedAt, inSameDayAs: d) }
            if back == 0, let doneToday { done = done || doneToday }
            return Day(date: d, done: done)
        }
    }

    /// "5 of the last 7 days".
    static func spoken(_ days: [Day]) -> String {
        "\(days.filter(\.done).count) of the last \(days.count) days"
    }
}

/// Measurement change over the whole series (first entry to latest), in the latest entry's unit.
enum MeasurementProgress {
    /// Series newest first, as MeasurementsView keeps it. "−2.5 in since you started (Oct 3)";
    /// nil with fewer than 3 entries (the "since last" line already says it) or units that don't convert.
    static func sinceFirst(_ series: [(value: Double, unit: String, date: Date)]) -> String? {
        guard series.count >= 3, let last = series.first, let first = series.last,
              let f = MeasurementUnits.convert(first.value, from: first.unit, to: last.unit) else { return nil }
        let d = last.value - f
        let amount = abs(d) < 0.05 ? "No change" : (d > 0 ? "+" : "−") + Summaries.number(abs(d)) + " " + last.unit
        return amount + " since you started (" + first.date.formatted(.dateTime.month(.abbreviated).day()) + ")"
    }
}

/// Sleep for the last 7 nights (oldest first), the same shape as steps: a night with no reading is nil.
enum SleepWeek {
    struct Night: Equatable {
        let date: Date
        let hours: Double?
    }

    static func nights(_ sleep: [DailyMetric], now: Date = Date(), calendar: Calendar = .current) -> [Night] {
        let today = calendar.startOfDay(for: now)
        return (0..<7).reversed().compactMap { back in
            guard let d = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let v = sleep.first { calendar.isDate($0.date, inSameDayAs: d) }?.value
            return Night(date: d, hours: v.flatMap { $0 > 0 && $0 < 24 ? $0 : nil })
        }
    }

    /// Average of nights with a reading; nil with fewer than 2 (one night isn't an average).
    static func average(_ nights: [Night]) -> Double? {
        let v = nights.compactMap(\.hours)
        return v.count < 2 ? nil : v.reduce(0, +) / Double(v.count)
    }

    /// Nights at or over the need.
    static func metNeed(_ nights: [Night], need: Double) -> Int { nights.filter { ($0.hours ?? 0) >= need - 0.05 }.count }

    /// "7h 20m".
    static func hm(_ hours: Double) -> String {
        let m = Int((hours * 60).rounded())
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }
}
