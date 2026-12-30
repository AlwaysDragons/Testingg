import Foundation

/// What Home's "+" will create from one line of plain language.
enum QuickAddKind: String, CaseIterable, Identifiable, Sendable {
    case reminder, task, note, expense, measurement, workout, assistant

    var id: String { rawValue }

    var title: String {
        switch self {
        case .reminder: return "Reminder"
        case .task: return "Task"
        case .note: return "Note"
        case .expense: return "Expense"
        case .measurement: return "Measurement"
        case .workout: return "Workout set"
        case .assistant: return "Let the assistant sort it"
        }
    }

    var symbol: String {
        switch self {
        case .reminder: return "bell"
        case .task: return "checkmark.circle"
        case .note: return "text.alignleft"
        case .expense: return "creditcard"
        case .measurement: return "ruler"
        case .workout: return "dumbbell"
        case .assistant: return "sparkle"
        }
    }

    /// Kinds saved into an area the user picks (expenses go to Money, measurements to Health).
    var needsArea: Bool { self == .task || self == .note || self == .workout }
    var allowsArea: Bool { needsArea || self == .reminder }
    var usesDate: Bool { self == .reminder || self == .task }
}

/// The preview of a quick add. Every number comes from the typed text; unknowns stay nil.
struct QuickAddDraft: Equatable, Sendable {
    var kind: QuickAddKind
    var title: String
    var date: Date? = nil
    /// A day with no time (stored as local midnight, see `ReminderDates.dateOnly`).
    var dateOnly: Bool = false
    var amount: Double? = nil
    var unit: String? = nil
    var category: String? = nil
    var measurementType: String? = nil
    var reps: Int? = nil
    var sets: Int? = nil
    /// "every Monday", "daily": an RRULE ("FREQ=WEEKLY;BYDAY=MO") for reminders and tasks.
    var repeatRule: String? = nil
    /// 0 none … 3 high, from "!", "!!", "!!!", "urgent", "asap", "p1"…"p3", "high/low priority".
    var priority: Int = 0
    /// False when the parser is guessing; the sheet then defaults to the assistant.
    var sure: Bool = true
    var raw: String = ""
}

/// On-device parser for the common quick adds: "text Sam Friday 5pm", "spent 12 on lunch",
/// "bench 185x5", "waist 32 in". Pure (injectable now and calendar) so it is unit tested.
/// Anything it can't place confidently becomes `.assistant` (the existing capture flow).
enum QuickAddParser {
    static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current, useSystemDetector: Bool = true) -> QuickAddDraft? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if var d = expense(raw) { d.raw = raw; return d }
        if var d = measurement(raw) { d.raw = raw; return d }
        if var d = workout(raw) { d.raw = raw; return d }

        if let rest = stripPrefix(raw, ["note:", "note", "journal:"]) {
            return QuickAddDraft(kind: .note, title: capitalized(rest), raw: raw)
        }
        // Priority and repeat words come off first ("urgent", "!!", "every Monday", "daily");
        // the rest is read as before. A text that is only those words keeps itself as the title.
        let (unprioritized, priority) = extractPriority(raw)
        let (afterRepeat, rule, repeatIsName) = extractRepeat(unprioritized)
        let stripped = afterRepeat.isEmpty ? raw : afterRepeat
        func apply(_ d: inout QuickAddDraft) {
            d.priority = priority
            d.repeatRule = rule?.string
            if let rule, let at = d.date { d.date = align(at, dateOnly: d.dateOnly, to: rule, now: now, calendar: calendar) }
        }

        // "todo call Sam friday": a task, due that day.
        if let rest = stripPrefix(stripped, ["todo:", "todo", "to do:", "to do", "task:", "task"]) {
            var d = QuickAddDraft(kind: .task, title: capitalized(rest), raw: raw)
            if let found = findDate(in: rest, now: now, calendar: calendar, useSystemDetector: useSystemDetector) {
                let title = cleanTitle(removing: found.ranges, from: rest)
                if !title.isEmpty { d.title = title }
                d.date = found.date
                d.dateOnly = found.dateOnly
            } else if let rule, let day = firstListedDay(rule, now: now, calendar: calendar) {
                d.date = day
                d.dateOnly = true
            }
            apply(&d)
            return d
        }

        let (body, explicitReminder) = stripReminderPrefix(stripped)
        if let found = findDate(in: body, now: now, calendar: calendar, useSystemDetector: useSystemDetector) {
            let title = cleanTitle(removing: found.ranges, from: body)
            var d = QuickAddDraft(kind: .reminder, title: title.isEmpty ? capitalized(body) : title,
                                  date: found.date, dateOnly: found.dateOnly, raw: raw)
            apply(&d)
            return d
        }
        // "daily standup" with no day or time stays a guess (it may just be a name).
        if explicitReminder || (rule != nil && !repeatIsName) {
            // "Remind me to …" with no time: ask for one in the preview instead of guessing.
            // "Gym every Monday" starts on the next Monday (no time: the preview offers one).
            var d = QuickAddDraft(kind: .reminder, title: cleanTitle(removing: [], from: body), raw: raw)
            if let rule, let day = firstListedDay(rule, now: now, calendar: calendar) {
                d.date = day
                d.dateOnly = true
            }
            apply(&d)
            return d
        }
        if priority > 0 {
            // "urgent fix the sink": clearly a to-do, just no day.
            var d = QuickAddDraft(kind: .task, title: cleanTitle(removing: [], from: stripped), raw: raw)
            apply(&d)
            return d
        }
        return QuickAddDraft(kind: .assistant, title: capitalized(raw), sure: false, raw: raw)
    }

    /// The Reminders screen's quick add: always a reminder. Reads a day/time and repeat from the text
    /// ("call Sam friday 5pm", "trash out every tuesday"); `date` stays nil when none was typed.
    static func reminderDraft(_ text: String, now: Date = Date(), calendar: Calendar = .current, useSystemDetector: Bool = true) -> QuickAddDraft? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let (afterRepeat, rule, repeatIsName) = extractRepeat(raw)
        let (body, _) = stripReminderPrefix(afterRepeat.isEmpty ? raw : afterRepeat)
        var d = QuickAddDraft(kind: .reminder, title: capitalized(body), raw: raw)
        if let found = findDate(in: body, now: now, calendar: calendar, useSystemDetector: useSystemDetector) {
            let title = cleanTitle(removing: found.ranges, from: body)
            if !title.isEmpty { d.title = title }
            d.date = found.date
            d.dateOnly = found.dateOnly
        } else if let rule, !repeatIsName, let day = firstListedDay(rule, now: now, calendar: calendar) {
            d.date = day
            d.dateOnly = true
        }
        if let rule, !repeatIsName || d.date != nil {
            d.repeatRule = rule.string
            if let at = d.date { d.date = align(at, dateOnly: d.dateOnly, to: rule, now: now, calendar: calendar) }
        }
        return d
    }

    // MARK: Priority and repeat

    /// Removes priority words and returns the level: "!!!", "urgent", "asap", "p1", "high priority" → 3;
    /// "!!", "p2", "medium priority" → 2; "!", "p3", "low priority" → 1. Only standalone words count
    /// ("Call mom!" keeps its "!" and has no priority).
    static func extractPriority(_ s: String) -> (String, Int) {
        let patterns: [(String, Int)] = [
            (#"(?:^|\s)!!!(?=\s|$)"#, 3), (#"(?:^|\s)!!(?=\s|$)"#, 2), (#"(?:^|\s)!(?=\s|$)"#, 1),
            (#"\b(?:high|top)\s+priority\b|\b(?:urgent|urgently|asap)\b|\(?\bp1\b\)?"#, 3),
            (#"\b(?:medium|normal)\s+priority\b|\(?\bp2\b\)?"#, 2),
            (#"\blow\s+priority\b|\(?\bp3\b\)?"#, 1),
        ]
        for (pattern, level) in patterns {
            if case let (_, r)? = matchWithRange(pattern, s) {
                return (cleanTitle(removing: [r], from: s, capitalize: false), level)
            }
        }
        return (s, 0)
    }

    private static let dayNames = #"(?:mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)(?:day|nesday|sday|rsday|urday|day)?s?"#

    /// Removes a repeat phrase and returns its rule: "every day", "daily", "every weekday", "every other week",
    /// "every 3 days", "every Monday and Thursday", "on Mondays", "monthly", "every year". "daily standup"
    /// keeps "daily" in the title (it's part of the name); "pay rent monthly" drops it.
    /// The Bool is true when the word was kept as part of the name.
    static func extractRepeat(_ s: String) -> (String, SimpleRRule?, Bool) {
        // "every Mon, Wed and Fri", "each tuesday", "on Mondays", "Tuesdays and Thursdays"
        let list = dayNames + #"(?:\s*(?:,|and|&|\+|/)\s*(?:and\s+)?"# + dayNames + ")*"
        if case let (m, r)? = matchWithRange(#"\b(?:every|each)\s+("# + list + #")\b"#, s) ?? matchWithRange(#"\b(?:on\s+)?((?:mon|tues|wednes|thurs|fri|satur|sun)days"# + #"(?:\s*(?:,|and|&|\+|/)\s*(?:and\s+)?"# + dayNames + ")*)" + #"\b"#, s),
           let days = m[1].map(weekdayNumbers), !days.isEmpty {
            return (cleanTitle(removing: [r], from: s, capitalize: false), SimpleRRule(freq: .weekly, byDay: days), false)
        }
        // "every morning" / "every night": daily at that part of the day (9 AM, 3 PM, 6 PM, 8 PM).
        if case let (m, r)? = matchWithRange(#"\b(?:every|each)\s+(morning|afternoon|evening|night)\b"#, s), let part = m[1]?.lowercased() {
            var t = s
            t.replaceSubrange(r, with: ["morning": "at 9am", "afternoon": "at 3pm", "evening": "at 6pm"][part] ?? "at 8pm")
            return (t, SimpleRRule(freq: .daily), false)
        }
        if case let (m, r)? = matchWithRange(#"\b(?:every|each)\s+(other\s+|\d{1,2}\s+)?(day|weekday|weekend|week|fortnight|month|year)s?\b"#, s),
           let unit = m[2]?.lowercased() {
            let n = m[1].map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.flatMap { $0 == "other" ? 2 : Int($0) } ?? 1
            let rule: SimpleRRule?
            switch unit {
            case "day": rule = SimpleRRule(freq: .daily, interval: max(1, n))
            case "weekday": rule = SimpleRRule(freq: .weekly, byDay: [2, 3, 4, 5, 6])
            case "weekend": rule = SimpleRRule(freq: .weekly, byDay: [1, 7])
            case "week": rule = SimpleRRule(freq: .weekly, interval: max(1, n))
            case "fortnight": rule = SimpleRRule(freq: .weekly, interval: 2)
            case "month": rule = SimpleRRule(freq: .monthly, interval: max(1, n))
            case "year": rule = SimpleRRule(freq: .yearly, interval: max(1, n))
            default: rule = nil
            }
            if let rule { return (cleanTitle(removing: [r], from: s, capitalize: false), rule, false) }
        }
        if case let (m, r)? = matchWithRange(#"\b(daily|nightly|weekdays|weekly|biweekly|fortnightly|monthly|yearly|annually)\b"#, s),
           let w = m[1]?.lowercased() {
            let rule: SimpleRRule
            switch w {
            case "daily", "nightly": rule = SimpleRRule(freq: .daily)
            case "weekdays": rule = SimpleRRule(freq: .weekly, byDay: [2, 3, 4, 5, 6])
            case "weekly": rule = SimpleRRule(freq: .weekly)
            case "biweekly", "fortnightly": rule = SimpleRRule(freq: .weekly, interval: 2)
            case "monthly": rule = SimpleRRule(freq: .monthly)
            default: rule = SimpleRRule(freq: .yearly)
            }
            // Followed by a word ("daily standup", "weekly review"): it's part of the name, keep it.
            let after = s[r.upperBound...].trimmingCharacters(in: .whitespaces)
            let keep = after.first.map { $0.isLetter } ?? false
            return (keep ? s : cleanTitle(removing: [r], from: s, capitalize: false), rule, keep)
        }
        return (s, nil, false)
    }

    /// "mon, wed and fridays" → [2, 4, 6].
    static func weekdayNumbers(_ text: String) -> [Int] {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        var out = Set<Int>()
        for w in words where w != "and" {
            let base = w.hasSuffix("s") && w.count > 3 ? String(w.dropLast()) : w
            if let n = weekdays[base] ?? weekdays[String(base.prefix(3))] { out.insert(n) }
        }
        return out.sorted()
    }

    /// The first day on or after today that a weekly-by-day rule lists (date-only), else nil.
    static func firstListedDay(_ rule: SimpleRRule, now: Date, calendar: Calendar) -> Date? {
        guard rule.freq == .weekly, !rule.byDay.isEmpty else { return nil }
        let today = calendar.startOfDay(for: now)
        for offset in 0..<7 {
            guard let d = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            if rule.byDay.contains(calendar.component(.weekday, from: d)) { return ReminderDates.dateOnly(d, calendar: calendar) }
        }
        return nil
    }

    /// Moves a first occurrence onto a day the rule lists ("every Monday at 7" typed on a Wednesday → next Monday 7 AM).
    static func align(_ date: Date, dateOnly: Bool, to rule: SimpleRRule, now: Date, calendar: Calendar) -> Date {
        guard rule.freq == .weekly, !rule.byDay.isEmpty else { return date }
        let today = calendar.startOfDay(for: now)
        var d = date
        for _ in 0..<15 {
            let ahead = dateOnly ? calendar.startOfDay(for: d) >= today : d > now
            if ahead, rule.byDay.contains(calendar.component(.weekday, from: d)) {
                return dateOnly ? ReminderDates.dateOnly(d, calendar: calendar) : ReminderDates.keepTimed(d, calendar: calendar)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: d) else { break }
            d = next
        }
        return date
    }

    // MARK: Expense

    static let expenseCategories = ["food", "groceries", "transport", "fun", "home", "bills", "other"]

    private static func expense(_ s: String) -> QuickAddDraft? {
        let amount = #"\$?(\d+(?:[.,]\d{1,2})?)"#
        // "spent 12 on lunch", "paid $40 for gas", "spent 8"
        if let m = match(#"^(?:i\s+)?(?:spent|spend|paid|pay)\s+"# + amount + #"\s*(?:dollars|bucks|usd)?(?:\s+(?:on|for|at)\s+(.+))?$"#, s) {
            return makeExpense(m[1], m[2])
        }
        // "$12 lunch", "$12 on lunch"
        if let m = match(#"^\$(\d+(?:[.,]\d{1,2})?)\s+(?:on\s+|for\s+)?(.+)$"#, s) {
            return makeExpense(m[1], m[2])
        }
        // "lunch $12"
        if let m = match(#"^(.+?)\s+\$(\d+(?:[.,]\d{1,2})?)$"#, s) {
            return makeExpense(m[2], m[1])
        }
        return nil
    }

    private static func makeExpense(_ amountText: String?, _ what: String?) -> QuickAddDraft? {
        guard let v = amountText?.positiveNumber else { return nil }
        let note = what?.trimmingCharacters(in: .whitespaces).nilIfBlank
        return QuickAddDraft(kind: .expense, title: note.map(capitalized) ?? "Expense", amount: v,
                             category: category(for: note ?? ""))
    }

    static func category(for text: String) -> String {
        let words = Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        let map: [(String, [String])] = [
            ("groceries", ["groceries", "grocery", "supermarket"]),
            ("food", ["lunch", "dinner", "breakfast", "brunch", "coffee", "food", "snack", "snacks", "restaurant", "pizza", "burger", "takeout", "tacos", "sushi"]),
            ("transport", ["gas", "fuel", "uber", "lyft", "taxi", "parking", "bus", "train", "toll", "tolls"]),
            ("fun", ["movie", "movies", "game", "games", "concert", "bar", "drinks", "tickets"]),
            ("bills", ["bill", "bills", "phone", "internet", "electric", "electricity", "water", "utilities", "insurance"]),
            ("home", ["rent", "furniture", "cleaning", "repair", "hardware"]),
        ]
        return map.first { !words.isDisjoint(with: $0.1) }?.0 ?? "other"
    }

    // MARK: Measurement

    private static func measurement(_ s: String) -> QuickAddDraft? {
        let types = #"(waist|chest|arms?|thighs?|hips?|neck|body\s*fat|bf|weight|weighed|weigh|bodyweight|body\s+weight)"#
        let units = #"(in|inch|inches|"|cm|%|percent|lb|lbs|pounds?|kg|kgs|kilos?)"#
        guard let m = match(#"^(?:my\s+)?"# + types + #"\s*(?:is|was|at|:)?\s*(\d+(?:[.,]\d+)?)\s*"# + units + "?$", s),
              let type = m[1].map(measurementType), let v = m[2]?.positiveNumber else { return nil }
        var unit = m[3].map(measurementUnit)
        if unit == nil && type == "body_fat" { unit = "%" }
        return QuickAddDraft(kind: .measurement, title: label(forMeasurement: type), amount: v, unit: unit, measurementType: type)
    }

    static func measurementType(_ word: String) -> String {
        let w = word.lowercased().replacingOccurrences(of: " ", with: "")
        switch w {
        case "arm", "arms": return "arm"
        case "thigh", "thighs": return "thigh"
        case "hip", "hips": return "hips"
        case "bodyfat", "bf": return "body_fat"
        case "weight", "weighed", "weigh", "bodyweight": return "weight"
        default: return w
        }
    }

    static func measurementUnit(_ word: String) -> String {
        switch word.lowercased() {
        case "in", "inch", "inches", "\"": return "in"
        case "cm": return "cm"
        case "%", "percent": return "%"
        case "lb", "lbs", "pound", "pounds": return "lb"
        default: return "kg"   // kg, kgs, kilo, kilos
        }
    }

    static func label(forMeasurement type: String) -> String {
        type == "body_fat" ? "Body fat" : capitalized(type)
    }

    // MARK: Workout set

    private static func workout(_ s: String) -> QuickAddDraft? {
        guard let m = match(#"^([a-z][a-z' \-]*?)\s+(\d+(?:[.,]\d+)?)\s*(lb|lbs|kg)?\s*[x×*]\s*(\d{1,3})(?:\s*[x×*]\s*(\d{1,2}))?$"#, s),
              let name = m[1]?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
              let weight = m[2]?.positiveNumber, let reps = m[4].flatMap({ Int($0) }), reps > 0 else { return nil }
        let unit = m[3].map { $0.lowercased() == "kg" ? "kg" : "lb" }
        let sets = m[5].flatMap { Int($0) }
        var title = capitalized(name) + " " + number(weight) + (unit.map { " " + $0 } ?? "") + " × \(reps)"
        if let sets, sets > 0 { title += " × \(sets)" }
        return QuickAddDraft(kind: .workout, title: title, amount: weight, unit: unit, reps: reps, sets: sets.flatMap { $0 > 0 ? $0 : nil })
    }

    // MARK: Dates

    struct FoundDate: Equatable {
        var date: Date
        var dateOnly: Bool
        var ranges: [Range<String.Index>]
    }

    private static let weekdays: [String: Int] = [
        "sunday": 1, "sun": 1, "monday": 2, "mon": 2, "tuesday": 3, "tue": 3, "tues": 3, "wednesday": 4, "wed": 4,
        "thursday": 5, "thu": 5, "thur": 5, "thurs": 5, "friday": 6, "fri": 6, "saturday": 7, "sat": 7,
    ]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// Finds a day and/or time in the text. Day words: today, tonight, tomorrow, weekdays ("next fri"),
    /// "Dec 28", "12/28", "in 2 hours". Times: "5pm", "5:30 pm", "17:00", "at 5", "noon", "morning".
    static func findDate(in s: String, now: Date, calendar: Calendar, useSystemDetector: Bool = false) -> FoundDate? {
        var ranges: [Range<String.Index>] = []
        let today = calendar.startOfDay(for: now)

        // Relative: "in 20 minutes", "in 2 hours", "in 3 days", "in 2 weeks", "in 3 months", "in 30m", "in 2h".
        // "an hour" / "a week" count as 1; "in half an hour" is 30 minutes.
        if case let (_, r)? = matchWithRange(#"\bin\s+half\s+an?\s+hour\b"#, s) {
            return FoundDate(date: ReminderDates.keepTimed(now.addingTimeInterval(30 * 60), calendar: calendar), dateOnly: false, ranges: [r])
        }
        if case let (m, r)? = matchWithRange(#"\bin\s+(?:(\d{1,3})\s*|(an?)\s+)(minutes?|mins?|m|hours?|hrs?|hr|h|days?|weeks?|wks?|months?|mos?)\b"#, s),
           let n = m[1].flatMap({ Int($0) }) ?? (m[2] != nil ? 1 : nil), n > 0, let u = m[3]?.lowercased() {
            let minutes = u == "m" || u.hasPrefix("min")
            if minutes || u.hasPrefix("h") {
                let secs = Double(n) * (minutes ? 60 : 3600)
                return FoundDate(date: ReminderDates.keepTimed(now.addingTimeInterval(secs), calendar: calendar), dateOnly: false, ranges: [r])
            }
            let target: Date?
            if u.hasPrefix("mo") {
                target = calendar.date(byAdding: .month, value: n, to: today)
            } else {
                target = calendar.date(byAdding: .day, value: u.hasPrefix("w") ? n * 7 : n, to: today)
            }
            guard let d = target else { return nil }
            ranges.append(r)
            return finish(day: d, explicitDay: true, in: s, ranges: ranges, now: now, calendar: calendar)
        }

        var day: Date?
        var tonight = false
        if case let (_, r)? = matchWithRange(#"\b(?:the\s+)?day\s+after\s+(?:tomorrow|tmrw|tmr|tmw)\b"#, s) {
            day = calendar.date(byAdding: .day, value: 2, to: today)
            ranges.append(r)
        } else if case let (m, r)? = matchWithRange(#"\b(today|tonight|tomorrow|tmrw|tmr|tmw|tomorow|tommorow|tommorrow|2moro|2morrow)\b"#, s), let w = m[1]?.lowercased() {
            day = w == "today" || w == "tonight" ? today : calendar.date(byAdding: .day, value: 1, to: today)
            tonight = w == "tonight"
            ranges.append(r)
        } else if case let (m, r)? = weekdayMatch(in: s), let w = m[2]?.lowercased(), let target = weekdays[w] {
            let current = calendar.component(.weekday, from: today)
            var ahead = (target - current + 7) % 7
            if ahead == 0 { ahead = 7 }   // "Friday" said on a Friday means next week's (today is "today")
            day = calendar.date(byAdding: .day, value: ahead, to: today)
            ranges.append(r)
        } else if case let (m, r)? = matchWithRange(#"\b(?:(this|next)\s+)?(weekend|week)\b"#, s), let w = m[2]?.lowercased(),
                  w == "weekend" || m[1]?.lowercased() == "next" {
            // "this weekend" → the coming Saturday (today when it's already the weekend); "next week" → next Monday.
            let current = calendar.component(.weekday, from: today)
            let ahead: Int
            if w == "weekend" {
                ahead = current == 7 || current == 1 ? 0 : 7 - current
            } else {
                ahead = (2 - current + 7) % 7 == 0 ? 7 : (2 - current + 7) % 7
            }
            day = calendar.date(byAdding: .day, value: ahead, to: today)
            ranges.append(r)
        } else if case let (m, r)? = matchWithRange(#"\b(january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|nov|dec)\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b"#, s),
                  let mon = m[1].flatMap({ months.firstIndex(of: String($0.lowercased().prefix(3))) }), let dd = m[2].flatMap({ Int($0) }) {
            day = upcoming(month: mon + 1, day: dd, today: today, calendar: calendar)
            if day != nil { ranges.append(r) }
        } else if case let (m, r)? = matchWithRange(#"\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?(january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|nov|dec)\b\.?"#, s),
                  let dd = m[1].flatMap({ Int($0) }), let mon = m[2].flatMap({ months.firstIndex(of: String($0.lowercased().prefix(3))) }) {
            // "28 Dec", "3rd of March"
            day = upcoming(month: mon + 1, day: dd, today: today, calendar: calendar)
            if day != nil { ranges.append(r) }
        } else if case let (m, r)? = matchWithRange(#"\b(?:on\s+)?(\d{1,2})/(\d{1,2})\b"#, s),
                  let mm = m[1].flatMap({ Int($0) }), let dd = m[2].flatMap({ Int($0) }) {
            day = upcoming(month: mm, day: dd, today: today, calendar: calendar)
            if day != nil { ranges.append(r) }
        } else if case let (m, r)? = matchWithRange(#"\b(?:(next|this)\s+month|end\s+of\s+(?:the\s+)?month)\b"#, s) {
            // "next month" → same day next month; "end of the month" / "this month" → its last day.
            if m[1]?.lowercased() == "next" {
                day = calendar.date(byAdding: .month, value: 1, to: today)
            } else if let interval = calendar.dateInterval(of: .month, for: today) {
                day = calendar.date(byAdding: .day, value: -1, to: interval.end).map { calendar.startOfDay(for: $0) }
            }
            if day != nil { ranges.append(r) }
        } else if case let (m, r)? = matchWithRange(#"\b(?:on\s+)?the\s+(\d{1,2})(?:st|nd|rd|th)\b"#, s),
                  let dd = m[1].flatMap({ Int($0) }) {
            // "on the 15th": this month's if still ahead, else next month's.
            day = upcomingDayOfMonth(dd, today: today, calendar: calendar)
            if day != nil { ranges.append(r) }
        }

        if let found = finish(day: day ?? today, explicitDay: day != nil, in: s, ranges: ranges, now: now, calendar: calendar, defaultHour: tonight ? 20 : nil) {
            return found
        }
        guard useSystemDetector else { return nil }
        return detect(s, calendar: calendar)
    }

    /// A weekday word. "sun", "sat" and "wed" are also ordinary words ("sat down with Sam"), so alone
    /// they only count with "next/this/on" before them or a time somewhere in the text.
    private static func weekdayMatch(in s: String) -> ([String?], Range<String.Index>)? {
        guard case let (m, r)? = matchWithRange(#"\b(?:(next|this|on)\s+)?(monday|tuesday|wednesday|thursday|friday|saturday|sunday|mon|tues|tue|wed|thurs|thur|thu|fri|sat|sun)\b"#, s),
              let w = m[2]?.lowercased() else { return nil }
        if ["sun", "sat", "wed"].contains(w), m[1] == nil, time(in: s, explicitDay: true) == nil { return nil }
        return (m, r)
    }

    /// Adds the time (if any) to the day. Nil when the text had neither.
    private static func finish(day: Date, explicitDay: Bool, in s: String, ranges: [Range<String.Index>], now: Date, calendar: Calendar, defaultHour: Int? = nil) -> FoundDate? {
        var ranges = ranges
        var hm: (Int, Int)?
        var bareMorningHour = false   // "at 9" / "9:30" with no am/pm: could mean tonight
        if case let (t, r)? = time(in: s, explicitDay: explicitDay) {
            hm = t
            let typed = s[r].trimmingCharacters(in: .whitespaces)
            bareMorningHour = (8...11).contains(t.0) && !hasMeridiem(s, in: r)
                && typed.contains(where: \.isNumber) && typed.first(where: \.isNumber) != "0"
            // "tonight at 9" means 9 PM, not 9 AM.
            if defaultHour != nil, (1...11).contains(t.0), !hasMeridiem(s, in: r) { hm = (t.0 + 12, t.1) }
            ranges.append(r)
        }
        else if let h = defaultHour { hm = (h, 0) }
        guard case let (h, mi)? = hm else {
            guard explicitDay else { return nil }
            return FoundDate(date: ReminderDates.dateOnly(day, calendar: calendar), dateOnly: true, ranges: ranges)
        }
        guard var at = calendar.date(bySettingHour: h, minute: mi, second: 0, of: day) else { return nil }
        // "at 9" said in the afternoon means 9 PM tonight, not 9 AM tomorrow (only when that's still ahead;
        // in the morning a passed "at 9" still means tomorrow morning).
        if !explicitDay && at <= now && bareMorningHour && calendar.component(.hour, from: now) >= 12, let evening = calendar.date(bySettingHour: h + 12, minute: mi, second: 0, of: day), evening > now {
            at = evening
        }
        // A time with no day that has already passed today means tomorrow.
        if !explicitDay && at <= now, let next = calendar.date(byAdding: .day, value: 1, to: at) { at = next }
        return FoundDate(date: ReminderDates.keepTimed(at, calendar: calendar), dateOnly: false, ranges: ranges)
    }

    /// "5pm", "5:30 pm", "at 5", "17:00", "noon", "midnight", "morning". Bare "at 5" reads 1–7 as PM and 8–11 as AM.
    private static func time(in s: String, explicitDay: Bool) -> ((Int, Int), Range<String.Index>)? {
        if case let (m, r)? = matchWithRange(#"\b(?:at\s+|@\s*)?(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)(?![a-z])"#, s),
           let h = m[1].flatMap({ Int($0) }), (1...12).contains(h) {
            let mi = m[2].flatMap { Int($0) } ?? 0
            guard mi < 60 else { return nil }
            let pm = m[3]?.lowercased().hasPrefix("p") ?? false
            return (((h % 12) + (pm ? 12 : 0), mi), r)
        }
        if case let (m, r)? = matchWithRange(#"\b(?:at\s+|@\s*)?(\d{1,2}):(\d{2})\b"#, s),
           let h = m[1].flatMap({ Int($0) }), let mi = m[2].flatMap({ Int($0) }), h < 24, mi < 60 {
            return ((guessHour(h), mi), r)
        }
        if case let (m, r)? = matchWithRange(#"\b(?:at|@)\s*(\d{1,2})\b(?!\s*(?:/|%|lb|kg|cm))"#, s),
           let h = m[1].flatMap({ Int($0) }), h < 24 {
            return ((guessHour(h), 0), r)
        }
        if case let (_, r)? = matchWithRange(#"\b(?:by\s+)?(?:eod|end\s+of\s+(?:the\s+)?day)\b"#, s) {
            return ((17, 0), r)   // "by end of day": 5 PM
        }
        if case let (m, r)? = matchWithRange(#"\b(?:at\s+)?(noon|midday|midnight)\b"#, s) {
            return ((m[1]?.lowercased() == "midnight" ? 0 : 12, 0), r)
        }
        // Parts of the day only next to a day word ("tomorrow morning") or with "this"/"in the".
        let part = explicitDay ? #"\b(?:this\s+|in\s+the\s+)?(morning|afternoon|evening|night)\b"# : #"\b(?:this|in\s+the)\s+(morning|afternoon|evening)\b"#
        if case let (m, r)? = matchWithRange(part, s), let w = m[1]?.lowercased() {
            let h = ["morning": 9, "afternoon": 15, "evening": 18, "night": 20][w] ?? 9
            return ((h, 0), r)
        }
        return nil
    }

    /// True when the matched time spells out am/pm ("tonight 11am" stays as typed).
    private static func hasMeridiem(_ s: String, in r: Range<String.Index>) -> Bool {
        let t = s[r].lowercased()
        return t.contains("am") || t.contains("pm") || t.contains("a.m") || t.contains("p.m")
    }

    private static func guessHour(_ h: Int) -> Int {
        if h >= 13 || h == 0 { return h }
        if h == 12 { return 12 }
        return h <= 7 ? h + 12 : h
    }

    /// The next date (today included) whose day of the month is `day`, skipping months without it.
    private static func upcomingDayOfMonth(_ day: Int, today: Date, calendar: Calendar) -> Date? {
        guard (1...31).contains(day) else { return nil }
        var comps = calendar.dateComponents([.year, .month], from: today)
        for _ in 0..<13 {
            comps.day = day
            if let d = calendar.date(from: comps), calendar.component(.day, from: d) == day, d >= today { return d }
            comps.day = 1
            guard let first = calendar.date(from: comps), let next = calendar.date(byAdding: .month, value: 1, to: first) else { return nil }
            comps = calendar.dateComponents([.year, .month], from: next)
        }
        return nil
    }

    private static func upcoming(month: Int, day: Int, today: Date, calendar: Calendar) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        let year = calendar.component(.year, from: today)
        guard let d = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.component(.month, from: d) == month else { return nil }   // no "Feb 31" rolling into March
        if d >= today { return d }
        return calendar.date(from: DateComponents(year: year + 1, month: month, day: day))
    }

    /// Last resort for other phrasings ("Dec 28th, 2027 at 3"): Foundation's detector (device time zone).
    private static func detect(_ s: String, calendar: Calendar) -> FoundDate? {
        guard let detector = QuickAddRegexCache.shared.dateDetector else { return nil }
        let ns = s as NSString
        guard let result = detector.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)),
              let date = result.date, let r = Range(result.range, in: s) else { return nil }
        let phrase = String(s[r])
        let timed = time(in: phrase, explicitDay: true) != nil
        let at = timed ? ReminderDates.keepTimed(date, calendar: calendar) : ReminderDates.dateOnly(date, calendar: calendar)
        return FoundDate(date: at, dateOnly: !timed, ranges: [r])
    }

    // MARK: Labels

    /// "Friday, Dec 26 at 5 PM" or "Friday, Dec 26" (12-hour, whatever the region setting).
    static func whenLabel(_ date: Date, dateOnly: Bool, calendar: Calendar = .current) -> String {
        let day = FormatterCache.posix("EEEE, MMM d", calendar: calendar).string(from: date)
        return dateOnly ? day : day + " at " + ReminderDates.clock(date, calendar: calendar)
    }

    struct QuickTime: Equatable, Sendable {
        let label: String
        let date: Date
    }

    /// One-tap times for a reminder typed without one: in an hour, this evening / tonight (while still ahead),
    /// tomorrow morning and next Monday morning. Minutes rounded up to the next 5.
    static func quickTimes(now: Date = Date(), calendar: Calendar = .current) -> [QuickTime] {
        var out: [QuickTime] = []
        let hour = now.addingTimeInterval(3600)
        let minute = calendar.component(.minute, from: hour)
        let rounded = calendar.date(byAdding: .minute, value: (5 - minute % 5) % 5, to: hour) ?? hour
        let inAnHour = calendar.date(from: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: rounded)) ?? rounded
        out.append(QuickTime(label: "In 1 hour", date: ReminderDates.keepTimed(inAnHour, calendar: calendar)))
        let today = calendar.startOfDay(for: now)
        if let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: today), evening > inAnHour {
            out.append(QuickTime(label: "This evening", date: evening))
        } else if let night = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: today), night > inAnHour {
            out.append(QuickTime(label: "Tonight", date: night))
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
           let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            out.append(QuickTime(label: "Tomorrow 9 AM", date: morning))
        }
        let weekday = calendar.component(.weekday, from: today)
        let ahead = (2 - weekday + 7) % 7 == 0 ? 7 : (2 - weekday + 7) % 7
        if ahead > 1, let monday = calendar.date(byAdding: .day, value: ahead, to: today),
           let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: monday) {
            out.append(QuickTime(label: "Monday 9 AM", date: morning))
        }
        return out
    }

    /// "High priority" / "Medium priority" / "Low priority", nil for none.
    static func priorityLabel(_ p: Int) -> String? {
        switch p {
        case 3...: return "High priority"
        case 2: return "Medium priority"
        case 1: return "Low priority"
        default: return nil
        }
    }

    static func number(_ v: Double) -> String {
        v.rounded() == v && abs(v) < 1e12 ? String(Int(v)) : String(v)
    }

    // MARK: Areas

    struct AreaRef: Equatable, Sendable {
        let id: UUID
        let name: String
        let kind: String
    }

    /// An area named in the text ("school …", "Bros: …"), else the usual one for the kind.
    static func suggestedArea(for draft: QuickAddDraft, areas: [AreaRef]) -> UUID? {
        if let named = namedArea(in: draft.raw, areas: areas) { return named }
        switch draft.kind {
        case .workout: return areas.first { $0.kind == "gym" }?.id
        case .task, .note: return (areas.first { $0.kind == "tasks" } ?? areas.first)?.id
        default: return nil
        }
    }

    /// An area whose name appears in the text ("school …", "Bros: …" → Lawn Bros), else nil.
    static func namedArea(in raw: String, areas: [AreaRef]) -> UUID? {
        let text = raw.lowercased()
        let words = Set(text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        for a in areas {
            let name = a.name.lowercased()
            let parts = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            guard !parts.isEmpty else { continue }
            if parts.count == 1 ? words.contains(parts[0]) : text.contains(name) { return a.id }
            // "Bros: mow Smith yard" → Lawn Bros
            if let colon = text.firstIndex(of: ":") {
                let prefix = String(text[..<colon]).trimmingCharacters(in: .whitespaces)
                if prefix.count >= 3, parts.contains(prefix) { return a.id }
            }
        }
        return nil
    }

    /// The Inbox's on-device guess for a capture: an area named in the text, else an obvious kind
    /// ("bench 185x5" → the gym area, "spent 12 on lunch" → the finance area). Nil when unsure.
    static func captureArea(for raw: String, areas: [AreaRef]) -> UUID? {
        if let named = namedArea(in: raw, areas: areas) { return named }
        guard let draft = parse(raw, useSystemDetector: false), draft.sure else { return nil }
        switch draft.kind {
        case .workout: return areas.first { $0.kind == "gym" }?.id
        case .expense: return areas.first { $0.kind == "finance" }?.id
        default: return nil
        }
    }

    // MARK: Text helpers

    private static func stripReminderPrefix(_ s: String) -> (String, Bool) {
        if let rest = stripPrefix(s, ["remind me to", "remind me", "reminder to", "reminder:", "reminder"]) { return (rest, true) }
        return (s, false)
    }

    /// Text after the first matching prefix (whole words only), or nil.
    private static func stripPrefix(_ s: String, _ prefixes: [String]) -> String? {
        let lower = s.lowercased()
        for p in prefixes where lower.hasPrefix(p) {
            let rest = s.dropFirst(p.count)
            if !p.hasSuffix(":"), let c = rest.first, c.isLetter || c.isNumber { continue }
            let t = rest.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":-")))
            if !t.isEmpty { return t }
        }
        return nil
    }

    /// The text without the date words, connectors left dangling ("at", "on", "by") and extra spaces.
    static func cleanTitle(removing ranges: [Range<String.Index>], from s: String, capitalize: Bool = true) -> String {
        // Rebuilt character by character so overlapping ranges can't misplace indices.
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            if ranges.contains(where: { $0.contains(i) }) {
                if out.last != " " { out.append(" ") }
            } else {
                out.append(s[i])
            }
            i = s.index(after: i)
        }
        var words = out.split(separator: " ").map(String.init)
        let dangling: Set<String> = ["at", "on", "by", "to", "this", "next", "due", "for", "@", ",", "-"]
        while let w = words.last, dangling.contains(w.lowercased()) { words.removeLast() }
        while let w = words.first, dangling.contains(w.lowercased()) { words.removeFirst() }
        let joined = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.-"))
        return capitalize ? capitalized(joined) : joined
    }

    static func capitalized(_ s: String) -> String {
        guard let first = s.first else { return s }
        return first.uppercased() + s.dropFirst()
    }

    // MARK: Regex

    /// Case-insensitive whole-string or partial match; groups as optional strings (index 0 = whole match).
    private static func match(_ pattern: String, _ s: String) -> [String?]? {
        matchWithRange(pattern, s)?.0
    }

    private static func matchWithRange(_ pattern: String, _ s: String) -> ([String?], Range<String.Index>)? {
        guard let re = QuickAddRegexCache.shared.regex(pattern) else { return nil }
        let ns = NSRange(s.startIndex..., in: s)
        guard let m = re.firstMatch(in: s, options: [], range: ns), let whole = Range(m.range, in: s) else { return nil }
        let groups: [String?] = (0..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: s).map { String(s[$0]) }
        }
        return (groups, whole)
    }
}

/// Compiled patterns for the parser: the quick-add preview re-reads the text on every keystroke,
/// and compiling ~30 patterns each time made typing stutter on older phones.
final class QuickAddRegexCache: @unchecked Sendable {
    static let shared = QuickAddRegexCache()
    private let lock = NSLock()
    private var compiled: [String: NSRegularExpression] = [:]
    /// Foundation's date detector, made once (it is slow to create).
    let dateDetector: NSDataDetector? = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)

    func regex(_ pattern: String) -> NSRegularExpression? {
        lock.lock()
        defer { lock.unlock() }
        if let re = compiled[pattern] { return re }
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        compiled[pattern] = re
        return re
    }
}
