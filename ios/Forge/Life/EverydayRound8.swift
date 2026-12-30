import Foundation

// Round 8 everyday: Today's progress header, the "Heads up" strip (birthdays, documents, shows), streaks for
// check-ins and the journal, friendlier journal dates and an inbox "File all". Pure (EverydayRound8Tests).

/// Days in a row ending today. A day that isn't done yet doesn't break the streak until it's over, so a
/// streak through yesterday still counts this morning.
enum DayStreak {
    static func count<S: Sequence>(_ days: S, now: Date = Date(), calendar: Calendar = .current) -> Int where S.Element == String {
        let set = Set(days.map { String($0.prefix(10)) })
        guard !set.isEmpty else { return 0 }
        var day = calendar.startOfDay(for: now)
        if !set.contains(LifeCoding.dayString(day, calendar: calendar)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var n = 0
        while n < 3_660, set.contains(LifeCoding.dayString(day, calendar: calendar)) {
            n += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return n
    }

    /// "5 days in a row" (nil under 2: one day isn't a streak yet).
    static func label(_ n: Int) -> String? { n >= 2 ? "\(n) days in a row" : nil }
}

/// The card at the top of Today: a greeting, the date, and how much of today is done.
struct TodayProgress: Equatable, Sendable {
    var done: Int
    var open: Int
    var total: Int { done + open }
    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }

    /// Today's to-dos and reminders: open ones due today or earlier, plus the ones finished today.
    /// Habits are left out (they have their own streaks).
    static func compute(items: [Item], reminders: [Reminder], now: Date = Date(), calendar: Calendar = .current) -> TodayProgress {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now.addingTimeInterval(86_400)
        func today(_ d: Date?) -> Bool { d.map { $0 >= start && $0 < end } ?? false }
        var done = 0, open = 0
        for i in items where !i.isHabit {
            if i.isDone { if today(i.completedAt) { done += 1 } }
            else if let due = i.dueDate, due < end { open += 1 }
        }
        for r in reminders {
            if r.isDone { if today(r.completedAt) { done += 1 } }
            else if let at = r.remindAt, at < end { open += 1 }
        }
        return TodayProgress(done: done, open: open)
    }

    static func greeting(now: Date = Date(), calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: now) {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        case 17..<22: return "Good evening"
        default: return "Up late"
        }
    }

    /// "Wednesday, Dec 30".
    static func dateLine(now: Date = Date(), calendar: Calendar = .current) -> String {
        FormatterCache.posix("EEEE, MMM d", calendar: calendar).string(from: now)
    }

    /// "3 left · 4 done", "All done for today", "Nothing due today".
    var line: String {
        if total == 0 { return "Nothing due today" }
        if open == 0 { return done == 1 ? "All done for today · 1 finished" : "All done for today · \(done) finished" }
        return done == 0 ? "\(open) to do today" : "\(open) left · \(done) done"
    }

    var accessibility: String {
        if total == 0 { return "Nothing due today" }
        return "\(done) of \(total) done today" + (open == 0 ? ", all done" : ", \(open) left")
    }
}

/// Things worth knowing about soon, shown under Today's header: birthdays in the next 2 days, documents
/// expiring within 2 weeks (or in the last month), and shows you said Yes to in the next 3 days.
struct HeadsUp: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable { case birthday(UUID), document(UUID), concert(UUID) }
    var kind: Kind
    var title: String
    var detail: String
    var symbol: String
    /// Days from today (negative: already past, e.g. an expired document).
    var days: Int
    /// Today or past: show it in the accent color.
    var urgent: Bool { days <= 0 }

    var id: String {
        switch kind {
        case .birthday(let id): return "b-\(id)"
        case .document(let id): return "d-\(id)"
        case .concert(let id): return "c-\(id)"
        }
    }

    static let birthdayDays = 2
    static let documentDays = 14
    static let expiredWithinDays = 30
    static let concertDays = 3
    static let maxRows = 5

    static func build(birthdays: [Birthday], documents: [LifeDocument], concerts: [Concert],
                      now: Date = Date(), calendar: Calendar = .current) -> [HeadsUp] {
        var out: [HeadsUp] = []
        var seenPeople = Set<UUID>()
        for b in birthdays where seenPeople.insert(b.id).inserted {
            guard let d = BirthdayLabels.daysUntil(b.next, now: now, calendar: calendar), (0...birthdayDays).contains(d) else { continue }
            out.append(HeadsUp(kind: .birthday(b.id), title: "\(b.name)'s birthday",
                               detail: BirthdayLabels.subtitle(next: b.next, turns: b.turns, now: now, calendar: calendar),
                               symbol: "gift", days: d))
        }
        for doc in documents {
            let status = DocumentExpiry.status(doc.expiresAt, now: now, calendar: calendar)
            let days: Int
            switch status {
            case .expired(let ago) where ago <= expiredWithinDays: days = -ago
            case .today: days = 0
            case .soon(let d, _) where d <= documentDays: days = d
            default: continue
            }
            guard let line = status.line(calendar: calendar) else { continue }
            out.append(HeadsUp(kind: .document(doc.id), title: doc.title, detail: line, symbol: "doc.badge.clock", days: days))
        }
        for c in concerts where c.decision == .yes {
            guard let d = BirthdayLabels.daysUntil(c.showDate, now: now, calendar: calendar), (0...concertDays).contains(d) else { continue }
            let when: String
            switch d {
            case 0: when = "Tonight"
            case 1: when = "Tomorrow"
            default: when = ConcertFormat.day(c.showDate, calendar: calendar)
            }
            let detail = [when, ConcertFormat.time(c.showTime), c.venue.isEmpty ? nil : c.venue].compactMap { $0 }.joined(separator: " · ")
            out.append(HeadsUp(kind: .concert(c.id), title: c.artist, detail: detail, symbol: "music.mic", days: d))
        }
        // Soonest first; on the same day birthdays, then shows, then documents.
        func order(_ k: Kind) -> Int { switch k { case .birthday: return 0; case .concert: return 1; case .document: return 2 } }
        return Array(out.sorted { ($0.days, order($0.kind), $0.title) < ($1.days, order($1.kind), $1.title) }.prefix(maxRows))
    }
}

/// Journal row dates: "Yesterday", "Monday" (this past week), "Mon, Dec 21", "Dec 21, 2025" (another year).
enum JournalDates {
    static func label(_ day: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date = ConcertFormat.date(day, calendar: calendar) else { return day }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case 0: return "Today"
        case 1: return "Yesterday"
        case 2...6: return FormatterCache.posix("EEEE", calendar: calendar).string(from: date)
        default:
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            return FormatterCache.posix(sameYear ? "EEE, MMM d" : "MMM d, yyyy", calendar: calendar).string(from: date)
        }
    }

    /// Words in an entry ("124 words"); nil when empty.
    static func wordCount(_ text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.filter { $0.contains { $0.isLetter || $0.isNumber } }.count
    }

    static func wordLabel(_ text: String) -> String? {
        let n = wordCount(text)
        return n == 0 ? nil : (n == 1 ? "1 word" : "\(n) words")
    }
}

/// Inbox "File all": the captures that have an on-device suggestion, in inbox order.
enum InboxBulk {
    static func plan<ID: Hashable>(_ ids: [ID], suggestion: (ID) -> String?) -> [(id: ID, area: String)] {
        ids.compactMap { id in suggestion(id).map { (id, $0) } }
    }

    /// "File 3 with suggestions".
    static func title(_ n: Int) -> String { n == 1 ? "File 1 with its suggestion" : "File \(n) with suggestions" }
}

/// Reminders' Upcoming list split by day: "Tomorrow", then each day this week by name ("Friday · Jan 1"),
/// then "Later" and "No date". Keeps the list's order inside each group.
enum UpcomingGroups {
    struct Group: Identifiable, Equatable {
        var title: String
        var reminders: [Reminder]
        var id: String { title }
    }

    static func group(_ reminders: [Reminder], now: Date = Date(), calendar: Calendar = .current) -> [Group] {
        let today = calendar.startOfDay(for: now)
        var order: [String] = []
        var byTitle: [String: [Reminder]] = [:]
        for r in reminders {
            let title: String
            if let at = r.remindAt {
                let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: at)).day ?? 0
                switch days {
                case ...1: title = "Tomorrow"     // today/overdue never reach Upcoming; anything earlier joins Tomorrow
                case 2...6: title = FormatterCache.posix("EEEE · MMM d", calendar: calendar).string(from: at)
                default: title = "Later"
                }
            } else {
                title = "No date"
            }
            if byTitle[title] == nil { order.append(title) }
            byTitle[title, default: []].append(r)
        }
        // Later and No date always come last, in that order.
        let tail = ["Later", "No date"]
        let head = order.filter { !tail.contains($0) }
        return (head + tail.filter { byTitle[$0] != nil }).map { Group(title: $0, reminders: byTitle[$0] ?? []) }
    }
}

/// The check-in sheet's "Last time" line: the latest earlier check-in of the same type.
/// "Last morning · Yesterday · Mood good · energy low". Days are "yyyy-MM-dd" strings, so they compare as text.
enum CheckinLastTime {
    static func line(type: String, checkins: [(type: String, date: String, mood: Int?, energy: Int?)], before day: String,
                     now: Date = Date(), calendar: Calendar = .current) -> String? {
        let earlier = checkins.filter { $0.type == type && $0.date < day && (($0.mood ?? 0) > 0 || ($0.energy ?? 0) > 0) }
        guard let last = earlier.max(by: { $0.date < $1.date }),
              let summary = CheckinWords.summary(mood: last.mood, energy: last.energy) else { return nil }
        return ["Last \(type)", JournalDates.label(last.date, now: now, calendar: calendar), summary].joined(separator: " · ")
    }
}
