import Foundation

/// Labels for upcoming birthdays (People screen and a person's page): "Today", "Tomorrow", "In 5 days",
/// "Sat, Jan 9", with "turns 30" when the year is known, plus a prefilled Messages link you send yourself.
/// Pure (BirthdayLabelsTests).
enum BirthdayLabels {
    /// Whole days from today to `next` ("yyyy-MM-dd"), nil if it can't be read.
    static func daysUntil(_ next: String, now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard let day = ConcertFormat.date(next, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: day)).day
    }

    /// "Today", "Tomorrow", "In 5 days" (within a week), else "Sat, Jan 9".
    static func when(_ next: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let days = daysUntil(next, now: now, calendar: calendar) else { return next }
        switch days {
        case ..<0: return ConcertFormat.day(next, calendar: calendar)
        case 0: return "Today"
        case 1: return "Tomorrow"
        case 2...6: return "In \(days) days"
        default: return ConcertFormat.day(next, calendar: calendar)
        }
    }

    /// Row subtitle: "Tomorrow · turns 30", or just "In 5 days".
    static func subtitle(next: String, turns: Int?, now: Date = Date(), calendar: Calendar = .current) -> String {
        let w = when(next, now: now, calendar: calendar)
        guard let turns, turns > 0 else { return w }
        return "\(w) · turns \(turns)"
    }

    /// VoiceOver: "Jake's birthday is tomorrow, turning 30".
    static func accessibility(name: String, next: String, turns: Int?, now: Date = Date(), calendar: Calendar = .current) -> String {
        let w = when(next, now: now, calendar: calendar)
        let lead = (w == "Today" || w == "Tomorrow") ? w.lowercased() : (w.hasPrefix("In ") ? "in " + String(w.dropFirst(3)) : "on " + w)
        var s = "\(name)'s birthday is \(lead)"
        if let turns, turns > 0 { s += ", turning \(turns)" }
        return s
    }

    /// True on the day itself and the day before (when the "Text happy birthday" shortcut is worth showing first).
    static func isSoon(_ next: String, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let d = daysUntil(next, now: now, calendar: calendar) else { return false }
        return (0...1).contains(d)
    }

    /// Opens Messages with a short draft to the person's number; nothing is sent until you tap Send there.
    /// nil without a dialable number.
    static func messageURL(phone: String?, name: String) -> URL? {
        guard let phone else { return nil }
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        guard digits.filter(\.isNumber).count >= 3 else { return nil }
        let first = name.split(separator: " ").first.map(String.init) ?? name
        let body = "Happy birthday, \(first.trimmingCharacters(in: .whitespaces))."
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard let encoded = body.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "sms:\(digits)&body=\(encoded)")
    }

    /// The person's birthday for their page: "March 3" or "March 3, 1998" (nil if unreadable).
    static func birthdayText(_ birthday: String?, calendar: Calendar = .current) -> String? {
        guard let birthday, let d = ConcertFormat.date(birthday, calendar: calendar) else { return nil }
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        let year = g.component(.year, from: d)
        // Year 1900 or earlier is how "year unknown" is stored by some imports.
        return FormatterCache.posix(year > 1900 ? "MMMM d, yyyy" : "MMMM d", calendar: g).string(from: d)
    }
}

/// Words for the check-in scales, shared by the sheet and Today's saved check-in line. Pure.
enum CheckinWords {
    static let mood = ["Very low", "Low", "Okay", "Good", "Great"]
    static let energy = ["Drained", "Tired", "Steady", "Good", "Energized"]

    static func word(_ value: Int?, _ words: [String]) -> String? {
        guard let value, (1...words.count).contains(value) else { return nil }
        return words[value - 1]
    }

    /// "Mood good · energy steady" (nil when neither was picked).
    static func summary(mood: Int?, energy: Int?) -> String? {
        var parts: [String] = []
        if let m = word(mood, Self.mood) { parts.append("Mood " + m.lowercased()) }
        if let e = word(energy, Self.energy) { parts.append("energy " + e.lowercased()) }
        if parts.isEmpty { return nil }
        if parts.count == 1 { return parts[0].prefix(1).uppercased() + String(parts[0].dropFirst()) }
        return parts.joined(separator: " · ")
    }
}
