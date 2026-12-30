import Foundation

// Words for the restyled Live Activities (glyph + big headline + secondary line + bottom strip).
// Pure and unit tested; the widget extension draws them (ForgeWidgets/LiveActivityStyle.swift) and the
// app uses the same text where it describes an activity. No ActivityKit here, so tests run anywhere.

extension LiveActivityText {
    /// A secondary line with one bold part: "Ends " + **"12:00 PM"** + " · 2h left".
    struct Line: Equatable, Sendable {
        var lead: String
        var bold: String
        var tail: String = ""

        /// The plain sentence (VoiceOver, tests).
        var plain: String { lead + bold + tail }
    }

    // MARK: YMCA shift

    /// "Starts in" (a timer follows), "Earning $15.46", "Earned $47.40".
    static func shiftHeadline(phase: ShiftPhase, earned: Double, pay: Double) -> String {
        switch phase {
        case .upcoming: return "Starts in"
        case .running: return "Earning " + cents(earned)
        case .over: return "Earned " + cents(pay)
        }
    }

    /// "10:00 AM–**12:00 PM**" before, "Ends **12:00 PM**" during, "Ended **12:00 PM**" after.
    static func shiftSecondary(phase: ShiftPhase, start: Date, end: Date, calendar: Calendar = .current) -> Line {
        switch phase {
        case .upcoming: return Line(lead: "", bold: timeRange(start, end, calendar: calendar))
        case .running: return Line(lead: "Ends ", bold: time(end, calendar: calendar))
        case .over: return Line(lead: "Ended ", bold: time(end, calendar: calendar))
        }
    }

    /// Bottom strip: "$15.46 of $47.40 · as of 9:18 AM" during the shift.
    static func shiftStrip(phase: ShiftPhase, earned: Double, pay: Double, asOf: Date, calendar: Calendar = .current) -> String {
        switch phase {
        case .upcoming: return cents(pay) + " est. for this shift"
        case .running: return shiftMoney(earned: earned, pay: pay) + " · as of " + time(asOf, calendar: calendar)
        case .over: return "Shift done · " + cents(pay) + " est."
        }
    }

    /// "$15.46" (always cents, never negative or NaN).
    static func cents(_ v: Double) -> String {
        String(format: "$%.2f", max(0, v.isFinite ? v : 0))
    }

    // MARK: Workout

    /// While resting: "Rest" (the countdown follows). Otherwise the next set as typed ("140 × 10"), its
    /// label ("Set 2 of 3"), or the set count ("3/12 sets").
    static func workoutHeadline(resting: Bool, setText: String?, setLabel: String?, setsDone: Int, totalSets: Int) -> String {
        if resting { return "Rest" }
        if let t = setText?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        if let l = setLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !l.isEmpty { return l }
        return LiveActivityFormat.setsLabel(done: setsDone, total: totalSets)
    }

    /// "Bench Press · **Set 2 of 3**"; the exercise alone when no set is open.
    static func workoutSecondary(exercise: String?, setLabel: String?, resting: Bool, setText: String?) -> Line {
        let name = LiveActivityFormat.exerciseLine(exercise)
        // While resting the headline is the timer, so the next set (as typed) moves here.
        let next = resting ? (setText?.nilIfBlankLA ?? setLabel?.nilIfBlankLA) : setLabel?.nilIfBlankLA
        guard let next else { return Line(lead: name, bold: "") }
        return Line(lead: name + (resting ? " · next " : " · "), bold: next)
    }

    /// Bottom strip: "3/12 sets · Push day".
    static func workoutStrip(setsDone: Int, totalSets: Int, title: String) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let sets = LiveActivityFormat.setsLabel(done: setsDone, total: totalSets)
        return t.isEmpty ? sets : sets + " · " + t
    }

    // MARK: Focus

    /// "Focus" while running (the countdown follows), "Paused", "Done".
    static func focusHeadline(paused: Bool, endsAt: Date, now: Date) -> String {
        if paused { return "Paused" }
        return now < endsAt ? "Focus" : "Done"
    }

    /// "Ends **10:25 AM** · 25 min" / "Done at **10:25 AM**".
    static func focusSecondary(endsAt: Date, minutes: Int, now: Date, calendar: Calendar = .current) -> Line {
        let m = max(1, minutes)
        if now < endsAt { return Line(lead: "Ends ", bold: time(endsAt, calendar: calendar), tail: " · \(m) min") }
        return Line(lead: "Done at ", bold: time(endsAt, calendar: calendar), tail: " · \(m) min")
    }

    /// Bottom strip: "Started 10:00 AM · logs to School".
    static func focusStrip(areaName: String, endsAt: Date, minutes: Int, calendar: Calendar = .current) -> String {
        let start = endsAt.addingTimeInterval(-Double(max(1, minutes)) * 60)
        let area = areaName.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Started " + time(start, calendar: calendar) + (area.isEmpty ? "" : " · logs to " + area)
    }

    // MARK: Lawn Bros job

    /// "Dave · Lawn Mowing" (first name only), "Lawn Bros job" when both are blank.
    static func lawnJobHeadline(customer: String, service: String) -> String {
        let parts = [customer, service].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? "Lawn Bros job" : parts.joined(separator: " · ")
    }

    /// "Started **9:05 AM** · $45".
    static func lawnJobSecondary(startedAt: Date, price: Double?, calendar: Calendar = .current) -> Line {
        let p = LiveActivityFormat.jobPrice(price).map { " · " + money($0) } ?? ""
        return Line(lead: "Started ", bold: time(startedAt, calendar: calendar), tail: p)
    }

    /// "Next: Sarah · 10:30 AM", "Next: Sarah", or "Last job today" when nothing else is open.
    static func lawnNextLine(name: String?, timeLabel: String?) -> String {
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !n.isEmpty else { return "Last job today" }
        let t = timeLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "Next: " + n + (t.isEmpty ? "" : " · " + t)
    }

    // MARK: Next up

    /// Whole minutes until `start`, rounded up (so it never says "in 0 min" before the start).
    static func minutesUntil(_ start: Date, now: Date) -> Int {
        let s = start.timeIntervalSince(now)
        guard s > 0 else { return 0 }
        return Int((s / 60).rounded(.up))
    }

    /// "in 18 min", "in 1 hr", "in 1 hr 5 min", "now".
    static func inMinutes(_ minutes: Int) -> String {
        guard minutes > 0 else { return "now" }
        if minutes < 60 { return "in \(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return "in \(h) hr" + (m > 0 ? " \(m) min" : "")
    }

    /// The time part: "2:30–3:15 PM" for an event, "2:30 PM" for a reminder (no end).
    static func nextUpTime(start: Date, end: Date?, calendar: Calendar = .current) -> String {
        guard let end, end > start else { return time(start, calendar: calendar) }
        return timeRange(start, end, calendar: calendar)
    }

    /// "Dentist in 18 min · 2:30–3:15 PM".
    static func nextUpSentence(title: String, start: Date, end: Date?, now: Date, calendar: Calendar = .current) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = t.isEmpty ? "Next up" : t
        return name + " " + inMinutes(minutesUntil(start, now: now)) + " · " + nextUpTime(start: start, end: end, calendar: calendar)
    }

    /// Bottom strip: "Room 204 · School", the calendar or area alone, or "Reminder" / "Event".
    static func nextUpStrip(location: String?, source: String, isReminder: Bool) -> String {
        let parts = [location, source].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if parts.isEmpty { return isReminder ? "Reminder" : "Event" }
        return parts.joined(separator: " · ")
    }
}

private extension String {
    var nilIfBlankLA: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
