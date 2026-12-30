import Foundation

// YMCA paycheck estimator: pure logic, no EventKit or UI, so it's unit-testable.
// Pay schedule (from the user): paydays are the 15th and the last day of each month, about two weeks
// behind. Hours worked the 1st–15th are paid on the last day of that month; hours worked the
// 16th–end of month are paid on the 15th of the next month. Gross pay only: no taxes are guessed.

/// One job with its hourly rate and the calendar-title keywords that mark its shifts.
struct PayJob: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    /// Dollars per hour.
    var rate: Double
    /// Lowercased substrings matched against the event title (case- and accent-insensitive).
    var keywords: [String]

    static let lifeguard = PayJob(id: "lifeguard", name: "Lifeguard", rate: 14.85, keywords: ["lifeguard", "guard", "pool"])
    static let learnPlay = PayJob(id: "learnplay", name: "Learn & Play / Child Watch", rate: 11.85,
                                  keywords: ["learn", "play", "child watch", "childwatch", "kids"])
}

/// Everything the estimator can be told. Stored as JSON under `storageKey` (`@AppStorage`-compatible).
struct PaySettings: Codable, Equatable, Sendable {
    static let storageKey = "paycheck.settings"

    var jobs: [PayJob] = [.lifeguard, .learnPlay]
    /// Only read this calendar (e.g. "YMCA" or "Work"); nil = every calendar.
    var calendarId: String? = nil
    /// With a calendar chosen: events in it that match no keyword count as this job (nil = ignore them).
    var fallbackJobId: String? = nil
    /// Unpaid break taken out of every shift, in minutes.
    var breakMinutes: Int = 0
    /// Optional user-entered take-home share (e.g. 85 for 85%). Empty by default: never guessed.
    var takeHomePercent: Double? = nil
    /// Note that a weekend payday may arrive the Friday before.
    var weekendEarly: Bool = false

    init() {}

    // Tolerant decoding so settings saved by an older build (fewer keys) still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PaySettings()
        jobs = (try? c.decodeIfPresent([PayJob].self, forKey: .jobs)) ?? d.jobs
        calendarId = try? c.decodeIfPresent(String.self, forKey: .calendarId)
        fallbackJobId = try? c.decodeIfPresent(String.self, forKey: .fallbackJobId)
        breakMinutes = (try? c.decodeIfPresent(Int.self, forKey: .breakMinutes)) ?? 0
        takeHomePercent = try? c.decodeIfPresent(Double.self, forKey: .takeHomePercent)
        weekendEarly = (try? c.decodeIfPresent(Bool.self, forKey: .weekendEarly)) ?? false
    }

    static func decode(_ raw: String) -> PaySettings {
        guard let data = raw.data(using: .utf8), !data.isEmpty,
              let s = try? JSONDecoder().decode(PaySettings.self, from: data) else { return PaySettings() }
        return s
    }

    var encoded: String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    func job(id: String?) -> PayJob? { id.flatMap { id in jobs.first { $0.id == id } } }
}

/// A calendar event as plain values (what the store reads from EventKit).
struct PayEvent: Equatable, Sendable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var calendarId: String
    var calendarTitle: String = ""
    /// Shown as "free" (doesn't block time on the calendar).
    var isFree: Bool = false
    /// Cancelled in Calendar: never paid, never a conflict.
    var isCancelled: Bool = false
}

/// A matched, paid shift.
struct PayShift: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var jobId: String
    var hours: Double
    var pay: Double
}

/// A half-month pay period: the 1st–15th or the 16th–end of a month.
struct PayPeriod: Hashable, Comparable, Sendable, Identifiable {
    let year: Int
    let month: Int
    let firstHalf: Bool

    var id: String { "\(year)-\(month)-\(firstHalf ? 1 : 2)" }

    /// The period a moment falls in (by its calendar day).
    init(containing date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        year = c.year ?? 2000
        month = c.month ?? 1
        firstHalf = (c.day ?? 1) <= 15
    }

    init(year: Int, month: Int, firstHalf: Bool) {
        self.year = year; self.month = month; self.firstHalf = firstHalf
    }

    static func < (a: PayPeriod, b: PayPeriod) -> Bool {
        (a.year, a.month, a.firstHalf ? 0 : 1) < (b.year, b.month, b.firstHalf ? 0 : 1)
    }

    var next: PayPeriod {
        if firstHalf { return PayPeriod(year: year, month: month, firstHalf: false) }
        return month == 12 ? PayPeriod(year: year + 1, month: 1, firstHalf: true) : PayPeriod(year: year, month: month + 1, firstHalf: true)
    }

    var previous: PayPeriod {
        if !firstHalf { return PayPeriod(year: year, month: month, firstHalf: true) }
        return month == 1 ? PayPeriod(year: year - 1, month: 12, firstHalf: false) : PayPeriod(year: year, month: month - 1, firstHalf: false)
    }

    private func day(_ d: Int, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: d)) ?? Date(timeIntervalSince1970: 0)
    }

    /// Start of the period's first day.
    func start(calendar: Calendar = .current) -> Date { day(firstHalf ? 1 : 16, calendar: calendar) }

    /// Start of the day after the period's last day (exclusive end).
    func end(calendar: Calendar = .current) -> Date { next.start(calendar: calendar) }

    /// The period's last calendar day (15th, or the month's last day).
    func lastDay(calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -1, to: end(calendar: calendar)) ?? end(calendar: calendar)
    }

    /// When this period's work is paid: 1st–15th → last day of the month; 16th–end → the 15th of next month.
    func payday(calendar: Calendar = .current) -> Date {
        // The next period always ends on the payday: 1st–15th's next period ends on the month's last day,
        // 16th–end's next period ends on the 15th of the next month.
        next.lastDay(calendar: calendar)
    }

    /// "Dec 1–15" / "Dec 16–31".
    func label(calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("MMM")
        let last = calendar.component(.day, from: lastDay(calendar: calendar))
        return "\(f.string(from: start(calendar: calendar))) \(firstHalf ? 1 : 16)–\(last)"
    }
}

/// One paycheck: a pay period's shifts and what they add up to.
struct PaycheckEstimate: Identifiable, Equatable, Sendable {
    var period: PayPeriod
    var payday: Date
    var shifts: [PayShift]
    /// Gross pay (rate × hours). Never includes guessed taxes.
    var gross: Double
    var hours: Double
    /// Hours per job id.
    var hoursByJob: [String: Double]
    /// gross × the user's take-home %, only when they entered one.
    var takeHome: Double?

    var id: PayPeriod { period }
}

enum PaycheckLogic {
    // MARK: Matching

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// The job an event title belongs to: the job with the longest matching keyword (ties go to the
    /// first job listed). Nil when no keyword matches.
    static func job(forTitle title: String, jobs: [PayJob]) -> PayJob? {
        let t = fold(title)
        var best: (job: PayJob, length: Int)?
        for job in jobs {
            for k in job.keywords {
                let key = fold(k.trimmingCharacters(in: .whitespacesAndNewlines))
                guard !key.isEmpty, t.contains(key) else { continue }
                if key.count > (best?.length ?? 0) { best = (job, key.count) }
            }
        }
        return best?.job
    }

    /// The job an event counts as, applying the calendar limit and the fallback job. All-day events never count.
    static func job(for event: PayEvent, settings: PaySettings) -> PayJob? {
        guard !event.isAllDay, !event.isCancelled, event.end > event.start else { return nil }
        if let cal = settings.calendarId, event.calendarId != cal { return nil }
        if let j = job(forTitle: event.title, jobs: settings.jobs) { return j }
        return settings.calendarId != nil ? settings.job(id: settings.fallbackJobId) : nil
    }

    /// Paid hours of one shift: its length minus the unpaid break, never below zero.
    static func hours(start: Date, end: Date, breakMinutes: Int) -> Double {
        max(0, end.timeIntervalSince(start) / 3600 - Double(max(0, breakMinutes)) / 60)
    }

    /// Events turned into paid shifts, soonest first. The same hours are never paid twice: a shift that is
    /// copied into two calendars (or overlaps another shift) only counts the time not already covered.
    static func shifts(_ events: [PayEvent], settings: PaySettings) -> [PayShift] {
        let matched: [(PayEvent, PayJob)] = events.compactMap { e in job(for: e, settings: settings).map { (e, $0) } }
            .sorted { a, b in
                if a.0.start != b.0.start { return a.0.start < b.0.start }
                if a.0.end != b.0.end { return a.0.end > b.0.end }   // the longer copy wins a tie
                return a.0.id < b.0.id
            }
        var out: [PayShift] = []
        var coveredUntil: Date?
        for (e, j) in matched {
            let start = max(e.start, coveredUntil ?? e.start)
            guard e.end > start else { continue }   // fully inside a shift already counted
            let trimmed = start > e.start
            // A trimmed shift continues one already counted: its break was taken out there.
            let h = hours(start: start, end: e.end, breakMinutes: trimmed ? 0 : settings.breakMinutes)
            out.append(PayShift(id: e.id, title: e.title, start: e.start, end: e.end, jobId: j.id, hours: h, pay: h * j.rate))
            coveredUntil = max(coveredUntil ?? e.end, e.end)
        }
        return out
    }

    /// Unmatched timed events in the read range (for the "check your keywords" hint). Pure.
    static func unmatched(_ events: [PayEvent], settings: PaySettings) -> [PayEvent] {
        events.filter { !$0.isAllDay && !$0.isCancelled && job(for: $0, settings: settings) == nil
            && (settings.calendarId == nil || $0.calendarId == settings.calendarId) }
    }

    // MARK: Periods and paychecks

    /// The period whose paycheck comes next (payday today or later).
    static func nextPaidPeriod(now: Date, calendar: Calendar = .current) -> PayPeriod {
        let today = calendar.startOfDay(for: now)
        var p = PayPeriod(containing: now, calendar: calendar).previous.previous
        while p.payday(calendar: calendar) < today { p = p.next }
        return p
    }

    /// A period's paycheck from shifts (each shift counts in the period of the day it starts, so an
    /// overnight shift stays whole in the period it began).
    static func estimate(_ period: PayPeriod, shifts: [PayShift], settings: PaySettings, calendar: Calendar = .current) -> PaycheckEstimate {
        let mine = shifts.filter { PayPeriod(containing: $0.start, calendar: calendar) == period }
        var byJob: [String: Double] = [:]
        for s in mine { byJob[s.jobId, default: 0] += s.hours }
        let gross = mine.reduce(0) { $0 + $1.pay }
        let takeHome = settings.takeHomePercent.flatMap { $0 > 0 && $0 <= 100 ? gross * $0 / 100 : nil }
        return PaycheckEstimate(period: period, payday: period.payday(calendar: calendar), shifts: mine, gross: gross,
                                hours: mine.reduce(0) { $0 + $1.hours }, hoursByJob: byJob, takeHome: takeHome)
    }

    /// For a weekend payday: the Friday before (when the deposit may land early). Nil on weekdays.
    static func earlyFriday(for payday: Date, calendar: Calendar = .current) -> Date? {
        let wd = calendar.component(.weekday, from: payday)   // 1 = Sunday, 7 = Saturday
        switch wd {
        case 7: return calendar.date(byAdding: .day, value: -1, to: payday)
        case 1: return calendar.date(byAdding: .day, value: -2, to: payday)
        default: return nil
        }
    }

    // MARK: Earned vs scheduled

    /// Where a shift stands at a moment. Only a shift that has ended counts as worked.
    enum ShiftState: String, Equatable, Sendable {
        /// Ended: counts toward earned pay.
        case earned
        /// Started but not over yet: shown as "in progress", not as worked.
        case inProgress
        /// Hasn't started.
        case scheduled
    }

    static func state(of shift: PayShift, at now: Date) -> ShiftState {
        if shift.end <= now { return .earned }
        if shift.start <= now { return .inProgress }
        return .scheduled
    }

    /// A paycheck split by what's already earned and what's still ahead. `projected` is the whole
    /// period if every remaining shift is worked as scheduled (the estimate's gross).
    struct PaySplit: Equatable, Sendable {
        var earned: Double = 0
        var earnedHours: Double = 0
        var earnedShifts = 0
        var inProgress: Double = 0
        var inProgressShifts = 0
        var scheduled: Double = 0
        var scheduledShifts = 0
        var projected: Double = 0

        /// Every shift has ended: the total is earned, not a projection.
        var isFinal: Bool { inProgressShifts == 0 && scheduledShifts == 0 }
        /// Shifts still to finish (in progress + scheduled).
        var remainingShifts: Int { inProgressShifts + scheduledShifts }
    }

    static func split(_ shifts: [PayShift], at now: Date) -> PaySplit {
        var s = PaySplit()
        for shift in shifts {
            s.projected += shift.pay
            switch state(of: shift, at: now) {
            case .earned:
                s.earned += shift.pay; s.earnedHours += shift.hours; s.earnedShifts += 1
            case .inProgress:
                s.inProgress += shift.pay; s.inProgressShifts += 1
            case .scheduled:
                s.scheduled += shift.pay; s.scheduledShifts += 1
            }
        }
        return s
    }

    static func split(_ e: PaycheckEstimate, at now: Date) -> PaySplit { split(e.shifts, at: now) }

    /// "2 worked · 1 in progress · 4 scheduled" (parts that are zero are left out; "No shifts" when empty).
    static func statusLine(_ s: PaySplit) -> String {
        var parts: [String] = []
        if s.earnedShifts > 0 { parts.append("\(s.earnedShifts) worked") }
        if s.inProgressShifts > 0 { parts.append("\(s.inProgressShifts) in progress") }
        if s.scheduledShifts > 0 { parts.append("\(s.scheduledShifts) scheduled") }
        return parts.isEmpty ? "No shifts" : parts.joined(separator: " · ")
    }

    /// The card line for a paycheck: "$120.00 earned · $336.04 projected" while shifts remain,
    /// else nil (the hero already is the earned total).
    static func earnedVsProjected(_ s: PaySplit) -> String? {
        guard !s.isFinal else { return nil }
        return "\(money(s.earned)) earned · \(money(s.projected)) projected"
    }

    // MARK: Text

    /// "4 hrs", "7.5 hrs", "1 hr".
    static func hoursText(_ h: Double) -> String {
        let rounded = (h * 100).rounded() / 100
        let n = rounded.formatted(.number.precision(.fractionLength(0...2)))
        return "\(n) \(rounded == 1 ? "hr" : "hrs")"
    }

    static func money(_ v: Double) -> String { v.formatted(.currency(code: "USD")) }

    /// "N shifts · H hrs".
    static func summary(shifts: Int, hours: Double) -> String {
        "\(shifts) \(shifts == 1 ? "shift" : "shifts") · \(hoursText(hours))"
    }
}

/// Pure: the "didn't match" hint on the YMCA pay screen.
enum PayHint {
    /// "2 events in your shifts calendar don't match a job". Only with a shifts calendar chosen and no
    /// "other events count as" job: across every calendar, most events aren't shifts at all.
    static func unmatched(_ count: Int, settings: PaySettings) -> String? {
        guard count > 0, settings.calendarId != nil, settings.fallbackJobId == nil else { return nil }
        return count == 1 ? "1 event in your shifts calendar doesn't match a job"
                          : "\(count) events in your shifts calendar don't match a job"
    }
}

/// Pure: the hourly-rate field's text.
enum PayRateText {
    /// "14.85", "12" (no currency sign: the field shows "$" beside it).
    static func field(_ rate: Double) -> String {
        rate.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }

    /// The typed rate ("14.85", "$15", "14,85"); the current rate when the field wasn't touched or
    /// can't be read. Never below zero.
    static func parse(_ text: String?, current: Double) -> Double {
        guard let text else { return max(0, current) }
        guard let v = AmountText.number(text) else { return max(0, current) }
        return max(0, v)
    }
}
