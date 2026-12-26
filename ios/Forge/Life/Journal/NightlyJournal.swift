import Foundation

/// Settings → Journal: write today's entry automatically every night, and send a short notification about the day.
/// Saved in `user_settings.features.journal_auto` (`{"auto": true, "time": "22:30", "notify": true}`), so no schema
/// change and every device agrees. Missing → the defaults below (on, 10:30 PM, notification on).
struct NightlyJournalSettings: Equatable, Sendable {
    static let featureKey = "journal_auto"
    static let defaultMinutes = 22 * 60 + 30

    var autoWrite = true
    /// Minutes after midnight, wall-clock.
    var minutes = NightlyJournalSettings.defaultMinutes
    var notify = true

    init(autoWrite: Bool = true, minutes: Int = NightlyJournalSettings.defaultMinutes, notify: Bool = true) {
        self.autoWrite = autoWrite
        self.minutes = minutes
        self.notify = notify
    }

    init(_ value: JSONValue?) {
        guard let value else { return }
        autoWrite = value["auto"]?.bool ?? true
        minutes = QuietHours.minutes(value["time"]?.string) ?? Self.defaultMinutes
        notify = value["notify"]?.bool ?? true
    }

    init(settings: UserSettings?) { self.init(settings?.features[Self.featureKey]) }

    var json: JSONValue {
        .object(["auto": .bool(autoWrite), "time": .string(String(format: "%02d:%02d", minutes / 60, minutes % 60)), "notify": .bool(notify)])
    }
}

/// The nightly journal. iOS can't run an app's code at an exact time, so this is honest about it:
/// - The notification is a local notification at the chosen time (that part is exact).
/// - A background refresh is requested for ~10 minutes before (it shares `BriefingService.taskId` with the
///   briefing; `BriefingService.schedule` asks for whichever of the two comes first). iOS decides if and when
///   it actually runs, so the entry may be written later.
/// - Whenever the app comes to the foreground after the time and the entry is missing, it's written then.
/// The entry is made the same way "Write today's entry" makes it (the agent's `journal` task, saved by
/// `ai_save_journal` as source "ai"), and a manual entry is never replaced.
enum NightlyJournal {
    static let notificationPrefix = "journal.nightly."
    static let title = "Today's journal"
    static let genericBody = "Your journal for today is ready to write. Tap to see how today went."
    static let writtenBody = "Your journal for today is written. Tap to read it."
    /// How many nights ahead get a pending notification (each its own fixed id, so rescheduling never duplicates).
    static let nightsAhead = 3
    /// How long before the time the background refresh is requested.
    static let leadMinutes = 10

    private enum Keys {
        static let summary = "journal.nightly.summary"       // ["day": "yyyy-MM-dd", "text": String]
        static let written = "journal.nightly.written"       // "yyyy-MM-dd" of the last day known to have an entry
        static let tried = "journal.nightly.tried"           // ["day": String, "at": Double]
    }

    // MARK: Date math (pure, unit-tested)

    /// The journal time on `day`, wall-clock (a daylight-saving day doesn't move it by an hour).
    static func fireDate(on day: Date, minutes: Int, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
            ?? calendar.startOfDay(for: day).addingTimeInterval(Double(minutes) * 60)
    }

    /// The next journal time strictly after `now`.
    static func nextFire(after now: Date, minutes: Int, calendar: Calendar = .current) -> Date {
        let today = fireDate(on: now, minutes: minutes, calendar: calendar)
        if today > now { return today }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        return fireDate(on: tomorrow, minutes: minutes, calendar: calendar)
    }

    /// When to ask iOS for the background refresh: 10 minutes before tonight's time, or before tomorrow's when
    /// tonight's has passed or today's entry is already written. A date in the past means "as soon as you can".
    static func refreshBegin(now: Date, minutes: Int, writtenToday: Bool, calendar: Calendar = .current) -> Date {
        let tonight = fireDate(on: now, minutes: minutes, calendar: calendar)
        let lead = Double(leadMinutes) * 60
        if !writtenToday && now < tonight { return tonight.addingTimeInterval(-lead) }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        return fireDate(on: tomorrow, minutes: minutes, calendar: calendar).addingTimeInterval(-lead)
    }

    /// The day whose journal time most recently passed: today after the time, yesterday before it
    /// (so opening the app in the morning still writes last night's entry if the phone never ran it).
    static func catchUpDay(now: Date, minutes: Int, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        if now >= fireDate(on: now, minutes: minutes, calendar: calendar) { return today }
        return calendar.date(byAdding: .day, value: -1, to: today) ?? today.addingTimeInterval(-86_400)
    }

    /// True from 15 minutes before the time until 3 hours after it: a background wake then is the journal's.
    static func inBackgroundWindow(now: Date, minutes: Int, calendar: Calendar = .current) -> Bool {
        let tonight = fireDate(on: now, minutes: minutes, calendar: calendar)
        return now >= tonight.addingTimeInterval(-15 * 60) && now < tonight.addingTimeInterval(3 * 3600)
    }

    /// Write only when there's no entry yet. An AI entry is already written; a manual one is yours and is
    /// never replaced (the server's `ai_save_journal` also keeps manual entries).
    static func shouldWrite(existing: JournalEntry?) -> Bool { existing == nil }

    // MARK: Notifications (pure plan, unit-tested)

    struct PlannedNotification: Equatable {
        var id: String
        var day: String
        var components: DateComponents
        var body: String
    }

    static func notificationId(day: String) -> String { notificationPrefix + day }

    /// "journal.nightly.2026-12-26" → that day at noon (nil for anything else).
    static func day(fromNotificationId id: String) -> Date? {
        guard id.hasPrefix(notificationPrefix) else { return nil }
        return LifeCoding.parse(String(id.dropFirst(notificationPrefix.count)))
    }

    /// The next `nightsAhead` nights. The night with a summary gets it as the body; the rest get the generic line.
    static func plan(now: Date, minutes: Int, summary: (day: String, text: String)?, calendar: Calendar = .current) -> [PlannedNotification] {
        var fire = nextFire(after: now, minutes: minutes, calendar: calendar)
        var out: [PlannedNotification] = []
        for _ in 0..<nightsAhead {
            let day = LifeCoding.dayString(fire, calendar: calendar)
            let body = summary.flatMap { $0.day == day ? $0.text : nil } ?? genericBody
            out.append(PlannedNotification(id: notificationId(day: day), day: day,
                                           components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire), body: body))
            guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: fire)) else { break }
            fire = fireDate(on: next, minutes: minutes, calendar: calendar)
        }
        return out
    }

    /// Every id the plan could have used in the last week and the next ten days: cancelled before scheduling,
    /// so a changed time or a turned-off switch leaves nothing behind.
    static func staleIds(now: Date, calendar: Calendar = .current) -> [String] {
        let start = calendar.startOfDay(for: now)
        return (-7...10).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            .map { notificationId(day: LifeCoding.dayString($0, calendar: calendar)) }
    }

    // MARK: Summary text (pure, unit-tested)

    /// What the day held, only from what the app has. Nil fields are left out of the sentence; never a made-up number.
    struct DayFacts: Equatable {
        var workouts: Int = 0
        var tasksDone: Int = 0
        var shifts: Int = 0
        var shiftHours: Double? = nil
        var steps: Double? = nil
        var sleepHours: Double? = nil
        var spent: Double? = nil
        var currency: String = "USD"
        /// Expenses logged in more than one currency: counted instead of summed.
        var expenseCount: Int = 0
    }

    /// One or two sentences: "Today: 1 workout, 3 tasks done and 1 shift (6 hrs). 8,214 steps, 7.2 hours of sleep and $24.50 spent."
    /// Nil when nothing was logged.
    static func summary(_ f: DayFacts, locale: Locale = .current) -> String? {
        var doing: [String] = []
        if f.workouts > 0 { doing.append(SiriSpeech.count(f.workouts, "workout")) }
        if f.tasksDone > 0 { doing.append(SiriSpeech.count(f.tasksDone, "task") + " done") }
        if f.shifts > 0 {
            let hours = f.shiftHours.flatMap { $0 > 0 ? " (\(PaycheckLogic.hoursText($0)))" : nil } ?? ""
            doing.append(SiriSpeech.count(f.shifts, "shift") + hours)
        }
        var body: [String] = []
        if let s = f.steps, s >= 1 {
            let n = Int(s.rounded())
            body.append("\(grouped(n, locale: locale)) \(n == 1 ? "step" : "steps")")
        }
        if let h = f.sleepHours, h > 0 {
            let text = trimmedDecimal(h, locale: locale)
            body.append("\(text) \(text == "1" ? "hour" : "hours") of sleep")
        }
        if let spent = f.spent, spent > 0 {
            body.append("\(currency(spent, code: f.currency, locale: locale)) spent")
        } else if f.expenseCount > 0 {
            body.append(SiriSpeech.count(f.expenseCount, "expense") + " logged")
        }
        switch (doing.isEmpty, body.isEmpty) {
        case (true, true): return nil
        case (false, true): return "Today: \(SiriSpeech.list(doing))."
        case (true, false): return "Today: \(SiriSpeech.list(body))."
        case (false, false): return "Today: \(SiriSpeech.list(doing)). " + capitalizedFirst(SiriSpeech.list(body)) + "."
        }
    }

    /// The day's facts from `ai_day_digest` (completed items, workouts, Apple Health, expenses) plus today's
    /// calendar shifts that already ended. Delivered orders (the "Orders" area, `OrdersStore.areaName`) don't count as tasks.
    static func facts(digest: JSONValue, shifts: [PayShift] = [], now: Date = Date()) -> DayFacts {
        var f = DayFacts()
        f.workouts = digest["workouts"]?.array.count ?? 0
        f.tasksDone = digest["completed"]?.array.filter { $0["area"]?.string != "Orders" }.count ?? 0
        let health = digest["health"]
        f.steps = health?["steps"]?.double
        f.sleepHours = health?["sleep_hours"]?.double
        let expenses = (digest["metrics"]?.array ?? []).filter { $0["name"]?.string == "expense" }
        let values = expenses.compactMap { $0["value"]?.double }
        let units = Set(expenses.map { ($0["unit"]?.string ?? "USD").uppercased() })
        if !values.isEmpty {
            if units.count == 1 {
                f.spent = values.reduce(0, +)
                f.currency = units.first ?? "USD"
            } else {
                f.expenseCount = expenses.count
            }
        }
        let worked = shifts.filter { $0.end <= now }
        f.shifts = worked.count
        f.shiftHours = worked.isEmpty ? nil : worked.reduce(0) { $0 + $1.hours }
        return f
    }

    private static func grouped(_ n: Int, locale: Locale) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }

    private static func trimmedDecimal(_ v: Double, locale: Locale) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 1
        return f.string(from: NSNumber(value: (v * 10).rounded() / 10)) ?? String(format: "%.1f", v)
    }

    private static func currency(_ v: Double, code: String, locale: Locale) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .currency
        f.currencyCode = code
        return f.string(from: NSNumber(value: v)) ?? String(format: "%.2f %@", v, code)
    }

    private static func capitalizedFirst(_ s: String) -> String {
        guard let first = s.first else { return s }
        return first.uppercased() + s.dropFirst()
    }

    // MARK: Local state (this phone)

    static func markWritten(_ day: Date, defaults: UserDefaults = .standard) {
        defaults.set(LifeCoding.dayString(day), forKey: Keys.written)
    }

    static func isWritten(_ day: Date, defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: Keys.written) == LifeCoding.dayString(day)
    }

    static func savedSummary(defaults: UserDefaults = .standard) -> (day: String, text: String)? {
        guard let d = defaults.dictionary(forKey: Keys.summary), let day = d["day"] as? String, let text = d["text"] as? String else { return nil }
        return (day, text)
    }

    static func saveSummary(_ text: String, day: Date, defaults: UserDefaults = .standard) {
        defaults.set(["day": LifeCoding.dayString(day), "text": text], forKey: Keys.summary)
    }

    /// One automatic try per day every 30 minutes at most (an offline phone or a failing agent isn't retried on every open).
    static func mayTry(_ day: Date, now: Date = Date(), defaults: UserDefaults = .standard) -> Bool {
        guard let d = defaults.dictionary(forKey: Keys.tried), d["day"] as? String == LifeCoding.dayString(day),
              let at = d["at"] as? Double else { return true }
        return now.timeIntervalSince1970 - at > 30 * 60
    }

    static func noteTry(_ day: Date, now: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(["day": LifeCoding.dayString(day), "at": now.timeIntervalSince1970] as [String: Any], forKey: Keys.tried)
    }
}
