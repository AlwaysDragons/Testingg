import Foundation

// Schedule conflicts: reminders (a 15-minute block) and Lawn Bros jobs (their duration, at least an hour)
// that land during a work shift, a class or another calendar event. Pure and unit-tested; the views
// only ever suggest a move (nothing moves without your approval).

/// Something busy on the calendar: a work shift, a class or any other timed event.
struct ConflictBlock: Equatable, Sendable, Identifiable {
    enum Kind: String, Equatable, Sendable { case shift, classSession, event }
    var id: String
    var title: String
    var start: Date
    var end: Date
    var kind: Kind
}

/// A reminder or job that may collide with a block.
struct ConflictCandidate: Equatable, Sendable, Identifiable {
    enum Source: Hashable, Sendable { case reminder(UUID), job(String) }
    var source: Source
    var title: String
    var start: Date
    var end: Date
    var id: Source { source }
}

/// One block with everything that overlaps it.
struct ScheduleConflict: Equatable, Sendable, Identifiable {
    var block: ConflictBlock
    var items: [ConflictCandidate]
    var id: String { block.id }
    var reminderIds: [UUID] { items.compactMap { if case .reminder(let id) = $0.source { return id } else { return nil } } }
}

enum ConflictChecker {
    /// A reminder takes up this many minutes.
    static let reminderMinutes = 15
    /// A job takes at least this long.
    static let minimumJobMinutes = 60

    /// Half-open overlap: [a, aEnd) and [b, bEnd). Back-to-back (one ends as the other starts) is not a conflict.
    static func overlaps(_ aStart: Date, _ aEnd: Date, _ bStart: Date, _ bEnd: Date) -> Bool {
        aStart < bEnd && bStart < aEnd
    }

    // MARK: Inputs

    /// An open, timed reminder as a 15-minute block (done, deleted or undated: nil).
    static func candidate(reminder r: Reminder) -> ConflictCandidate? {
        guard !r.isDone, r.syncStatus != "pending_delete", let at = r.remindAt else { return nil }
        return ConflictCandidate(source: .reminder(r.id), title: r.title, start: at, end: at.addingTimeInterval(Double(reminderMinutes * 60)))
    }

    /// A Lawn Bros job with a start time and its length (at least an hour). Cancelled or completed: nil.
    static func candidate(jobId: String, title: String, start: Date?, minutes: Int) -> ConflictCandidate? {
        guard let start else { return nil }
        return ConflictCandidate(source: .job(jobId), title: title, start: start,
                                 end: start.addingTimeInterval(Double(max(minutes, minimumJobMinutes) * 60)))
    }

    /// Shift when it matches a pay job, class when the title reads like one, else a plain event.
    static func kind(title: String, isShift: Bool) -> ConflictBlock.Kind {
        if isShift { return .shift }
        let t = title.lowercased()
        let words = ["class", "lecture", "lab ", " lab", "exam", "quiz", "seminar", "recitation"]
        if words.contains(where: { t.contains($0) }) { return .classSession }
        // Course codes like "ENG 101" or "MTH-112".
        if title.range(of: "\\b[A-Z]{2,4}[ -]?\\d{3}\\b", options: .regularExpression) != nil { return .classSession }
        return .event
    }

    /// Timed events only (all-day events don't block a time).
    static func block(_ e: CalEvent, isShift: Bool) -> ConflictBlock? {
        guard !e.isAllDay, e.end > e.start else { return nil }
        return ConflictBlock(id: e.id, title: e.title, start: e.start, end: e.end, kind: kind(title: e.title, isShift: isShift))
    }

    // MARK: Conflicts

    /// Every block that something overlaps, in time order. Each item is counted once, under the
    /// first block it overlaps.
    static func conflicts(items: [ConflictCandidate], events: [ConflictBlock]) -> [ScheduleConflict] {
        let blocks = events.filter { $0.end > $0.start }.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
        var out: [String: [ConflictCandidate]] = [:]
        for item in items.sorted(by: { $0.start < $1.start }) {
            guard let b = blocks.first(where: { overlaps(item.start, item.end, $0.start, $0.end) && !isAbout(item, $0) }) else { continue }
            out[b.id, default: []].append(item)
        }
        return blocks.compactMap { b in out[b.id].map { ScheduleConflict(block: b, items: $0) } }
    }

    /// A reminder about the event itself ("Lifeguard" during "Lifeguard shift", "Leave for ENG 101" at class
    /// time) isn't a conflict: one title holds the other.
    static func isAbout(_ item: ConflictCandidate, _ block: ConflictBlock) -> Bool {
        func fold(_ s: String) -> String {
            let f = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            let kept = f.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
            return String(kept).split(separator: " ").joined(separator: " ")
        }
        let a = fold(item.title), b = fold(block.title)
        guard a.count >= 3, b.count >= 3 else { return false }
        return a.contains(b) || b.contains(a)
    }

    /// The blocks one item would overlap (for the job editor's warning).
    static func blocks(overlapping item: ConflictCandidate, in events: [ConflictBlock]) -> [ConflictBlock] {
        events.filter { $0.end > $0.start && overlaps(item.start, item.end, $0.start, $0.end) }.sorted { $0.start < $1.start }
    }

    /// The first time at or after `after` with `minutes` free of every block.
    static func firstFree(after: Date, blocks: [ConflictBlock], minutes: Int = reminderMinutes) -> Date {
        var t = after
        let length = Double(minutes * 60)
        var guardCount = 0
        while let hit = blocks.filter({ overlaps(t, t.addingTimeInterval(length), $0.start, $0.end) }).max(by: { $0.end < $1.end }),
              guardCount < 200 {
            t = hit.end
            guardCount += 1
        }
        return t
    }

    // MARK: Move plan

    struct Move: Equatable, Sendable, Identifiable {
        var reminderId: UUID
        var title: String
        var from: Date
        var to: Date
        var id: UUID { reminderId }
    }

    /// Every reminder in the conflict moved to the first free time after the block ends.
    static func movePlan(_ c: ScheduleConflict, blocks: [ConflictBlock]) -> [Move] {
        let to = firstFree(after: c.block.end, blocks: blocks)
        return c.items.compactMap { item in
            guard case .reminder(let id) = item.source else { return nil }
            return Move(reminderId: id, title: item.title, from: item.start, to: to)
        }
    }

    /// Puts every reminder back where it was.
    static func undoPlan(_ moves: [Move]) -> [Move] {
        moves.map { Move(reminderId: $0.reminderId, title: $0.title, from: $0.to, to: $0.from) }
    }

    // MARK: Text

    /// "YMCA shift", "ENG 101 class", "Dentist".
    static func blockLabel(_ b: ConflictBlock) -> String {
        let t = b.title.trimmingCharacters(in: .whitespaces)
        switch b.kind {
        case .shift: return t.lowercased().contains("shift") ? t : t + " shift"
        case .classSession: return t.lowercased().contains("class") || t.lowercased().contains("exam") ? t : t + " class"
        case .event: return t.isEmpty ? "an event" : t
        }
    }

    /// "Sat 8 AM–12 PM".
    static func rangeText(_ b: ConflictBlock, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "EEE"
        return f.string(from: b.start) + " " + clock(b.start, calendar: calendar) + "–" + clock(b.end, calendar: calendar)
    }

    /// "8 AM", "12:30 PM".
    static func clock(_ d: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = calendar.component(.minute, from: d) == 0 ? "h a" : "h:mm a"
        return f.string(from: d)
    }

    /// "Sat 12 PM" (or "12 PM" on the block's own day).
    static func whenText(_ d: Date, sameDayAs other: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(d, inSameDayAs: other) { return clock(d, calendar: calendar) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "EEE"
        return f.string(from: d) + " " + clock(d, calendar: calendar)
    }

    /// "4 reminders during YMCA shift (Sat 8 AM–12 PM)".
    static func summary(_ c: ScheduleConflict, calendar: Calendar = .current) -> String {
        let reminders = c.reminderIds.count
        let jobs = c.items.count - reminders
        var parts: [String] = []
        if reminders > 0 { parts.append(SiriSpeech.count(reminders, "reminder")) }
        if jobs > 0 { parts.append(SiriSpeech.count(jobs, "Lawn Bros job")) }
        return parts.joined(separator: " and ") + " during " + blockLabel(c.block) + " (" + rangeText(c.block, calendar: calendar) + ")"
    }
}
