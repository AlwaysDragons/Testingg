import Foundation

/// Pure helpers behind the chat screen: timestamp headers, when the suggestion chips show, the
/// starter prompts of an empty chat, and the quick progressive reveal of a new reply.
/// No UI and no store, so it's unit tested (ChatTimelineTests).
enum ChatTimeline {
    // MARK: Timestamp headers

    /// A small centered label above a message: the day (with the time) where a new day starts,
    /// or just the time after a pause of more than `gap`.
    enum Marker: Hashable, Sendable {
        case day(String)
        case time(String)

        var text: String {
            switch self { case .day(let s), .time(let s): return s }
        }
    }

    /// Default pause before a time label is shown again (15 minutes).
    static let gap: TimeInterval = 15 * 60

    /// Markers keyed by message id, for messages given oldest first. The first message always gets
    /// a day marker; later ones get one when their day differs from the previous message's, or a
    /// time marker when more than `gap` has passed since it.
    static func markers(_ items: [(id: UUID, date: Date)], now: Date = Date(), calendar: Calendar = .current,
                        gap: TimeInterval = gap) -> [UUID: Marker] {
        var out: [UUID: Marker] = [:]
        var previous: Date?
        for item in items {
            if let p = previous, calendar.isDate(p, inSameDayAs: item.date) {
                if item.date.timeIntervalSince(p) > gap {
                    out[item.id] = .time(ReminderDates.clock(item.date, calendar: calendar))
                }
            } else {
                out[item.id] = .day(dayLabel(item.date, now: now, calendar: calendar) + " " + ReminderDates.clock(item.date, calendar: calendar))
            }
            previous = item.date
        }
        return out
    }

    /// "Today", "Yesterday", a weekday within the last week ("Monday"), "Dec 3", or "Dec 3, 2025"
    /// in another year. Always English month names, like the rest of the app's 12-hour labels.
    static func dayLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) { return "Yesterday" }
        let startNow = calendar.startOfDay(for: now)
        let startDate = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: startDate, to: startNow).day ?? 0
        let format: String
        if days > 1 && days < 7 {
            format = "EEEE"
        } else if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            format = "MMM d"
        } else {
            format = "MMM d, yyyy"
        }
        return FormatterCache.posix(format, calendar: calendar).string(from: date)
    }

    // MARK: Suggestion chips

    /// The chips above the field show after a finished reply, never while you type, dictate or wait,
    /// never under an error, and not while a proposal is waiting for Confirm (that card is the next step).
    /// An empty chat shows its own starter prompts instead.
    static func showsSuggestions(hasMessages: Bool, lastIsReply: Bool, lastIsError: Bool, hasPendingProposal: Bool,
                                 isSending: Bool, draftIsEmpty: Bool, isRecording: Bool) -> Bool {
        hasMessages && lastIsReply && !lastIsError && !hasPendingProposal && !isSending && draftIsEmpty && !isRecording
    }

    /// Chips after a reply: "More" first when the reply offers more detail, then the usual starters
    /// (without repeating what you just asked). At most four.
    static func followUps(base: [String], replyHasMore: Bool, lastAsked: String?) -> [String] {
        let asked = lastAsked?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out: [String] = replyHasMore ? ["More"] : []
        for s in base where s.lowercased() != asked && !out.contains(s) { out.append(s) }
        return Array(out.prefix(4))
    }

    // MARK: Empty chat starters

    /// Three or four starter prompts for an empty chat, from the areas you actually have. Questions
    /// only: nothing here states a number.
    static func starterPrompts(hasGym: Bool, hasLawnBros: Bool, hasPay: Bool, overdue: Int, hour: Int) -> [String] {
        var out: [String] = []
        out.append(hour >= 18 ? "How did today go?" : (hour < 12 ? "Plan my day" : "Plan the rest of my day"))
        if overdue > 0 { out.append("Clear my overdue") } else { out.append("What reminders are due today?") }
        if hasGym { out.append("How was my week at the gym?") }
        if hasLawnBros { out.append("What's on for Lawn Bros this week?") }
        if hasPay { out.append("When is my next YMCA paycheck?") }
        if out.count < 3 { out.append("Remind me to call mom tomorrow at 6") }
        return Array(out.prefix(4))
    }

    /// What's happening today, for starter chips that fit right now (packages out, a workout due, a shift).
    struct StarterSignals: Equatable, Sendable {
        var packagesToday = false
        /// The split due today ("Legs"), nil when nothing is due or you already trained.
        var workoutDue: String?
        var shiftToday = false
    }

    /// The starters with today's timely questions right after the first one ("Plan my day"), at most four.
    /// Questions only: the assistant answers with the real data.
    static func timelyStarters(base: [String], signals: StarterSignals) -> [String] {
        var timely: [String] = []
        if signals.packagesToday { timely.append("When do my packages arrive?") }
        if let split = signals.workoutDue?.trimmingCharacters(in: .whitespaces), !split.isEmpty {
            timely.append("What's my \(split.lowercased()) workout today?")
        }
        if signals.shiftToday { timely.append("When is my shift today?") }
        guard !timely.isEmpty else { return base }
        var out = Array(base.prefix(1))
        for s in timely + base.dropFirst() where !out.contains(s) { out.append(s) }
        return Array(out.prefix(4))
    }

    /// "Good morning" before noon, "Good afternoon" until 6 PM, then "Good evening".
    static func greeting(hour: Int) -> String {
        hour < 12 ? "Good morning" : (hour < 18 ? "Good afternoon" : "Good evening")
    }

    // MARK: Progressive reveal

    /// The first `fraction` (0...1) of a reply, cut at the end of a word so a half word never shows.
    /// 1 or more returns the whole text.
    static func revealPrefix(_ text: String, fraction: Double) -> String {
        guard fraction < 1 else { return text }
        guard fraction > 0, !text.isEmpty else { return "" }
        let target = Int((Double(text.count) * fraction).rounded(.down))
        guard target > 0 else { return "" }
        var end = text.index(text.startIndex, offsetBy: min(target, text.count))
        // Walk forward to the end of the current word.
        while end < text.endIndex, !text[end].isWhitespace { end = text.index(after: end) }
        return String(text[..<end])
    }

    /// Opacity of typing dot `index` (0...2) at `time` seconds: a slow fade between 0.3 and 0.9, each dot
    /// a little behind the one before. Opacity only, no movement.
    static func typingDotOpacity(time: Double, index: Int, period: Double = 1.4) -> Double {
        let wave = 0.5 + 0.5 * sin(time * 2 * .pi / period - Double(index) * 0.7)
        return 0.3 + 0.6 * wave
    }

    /// How long the reveal takes: quick for short replies, never more than 0.7 s. Zero for one-liners.
    static func revealDuration(for text: String) -> Double {
        guard text.count > 80 else { return 0 }
        return min(0.7, 0.25 + Double(text.count) / 2000)
    }
}
