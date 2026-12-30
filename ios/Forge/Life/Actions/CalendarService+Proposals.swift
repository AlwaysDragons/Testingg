import EventKit
import Foundation

/// Calendar writes for confirmed chat proposals (on-device only, like time blocking). Uses the same event store and
/// permission flow as the Today timeline.
extension CalendarService {
    enum ProposalError: LocalizedError {
        case noAccess
        case eventNotFound
        case calendarNotFound(String)
        case readOnly
        case badTimes
        /// A readable message from another proposal runner (Lawn Bros), so the chat card shows it as written.
        case other(String)

        var errorDescription: String? {
            switch self {
            case .noAccess: return "Forge needs Calendar access. Turn it on in Settings → Calendars."
            case .eventNotFound: return "Couldn't find that event. It may have been moved or deleted."
            case .calendarNotFound(let name): return "There's no calendar named \"\(name)\" you can add to."
            case .readOnly: return "That calendar can't be changed from Forge."
            case .badTimes: return "That event needs a start time before its end."
            case .other(let message): return message
            }
        }
    }

    /// Asks for full access the first time (same prompt as Settings → Calendars).
    func ensureAccess() async throws {
        if authorized { return }
        guard await requestAccess() else { throw ProposalError.noAccess }
    }

    /// The event behind an "ev-…" id from the assistant's context: searched from a week ago to two months ahead.
    func ekEvent(shortId: String, now: Date = Date()) -> EKEvent? {
        guard authorized else { return nil }
        let start = Calendar.current.date(byAdding: .day, value: -7, to: Calendar.current.startOfDay(for: now)) ?? now
        let end = Calendar.current.date(byAdding: .day, value: 62, to: start) ?? now
        return eventStore.events(matching: eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)).first {
            guard let id = $0.eventIdentifier, let s = $0.startDate else { return false }
            return CalendarShortId.make(identifier: id, start: s) == shortId
        }
    }

    /// Creates or changes an event. Returns what happened and how to undo it.
    func apply(upsert p: ProposedAction) async throws -> (message: String, undo: UndoToken?) {
        try await ensureAccess()
        if let shortId = p.string("event_id") {
            guard let e = ekEvent(shortId: shortId) else { throw ProposalError.eventNotFound }
            guard e.calendar?.allowsContentModifications ?? false else { throw ProposalError.readOnly }
            let before = Self.snapshot(e)
            try set(e, from: p, isNew: false)
            try eventStore.save(e, span: .thisEvent, commit: true)
            reload()
            let moved = p.has("start") || p.has("end")
            // A repeating event's occurrences share one identifier, so Undo couldn't find the right one again.
            return (moved ? "Moved in your calendar" : "Updated in your calendar", e.hasRecurrenceRules ? nil : .restoreEvent(before))
        }
        let e = EKEvent(eventStore: eventStore)
        try set(e, from: p, isNew: true)
        try eventStore.save(e, span: .thisEvent, commit: true)
        reload()
        return ("Added to your calendar", e.eventIdentifier.map { .deleteEvent(identifier: $0) })
    }

    func apply(delete p: ProposedAction) async throws -> (message: String, undo: UndoToken?) {
        try await ensureAccess()
        guard let shortId = p.string("event_id"), let e = ekEvent(shortId: shortId) else { throw ProposalError.eventNotFound }
        guard e.calendar?.allowsContentModifications ?? false else { throw ProposalError.readOnly }
        let before = Self.snapshot(e)
        // Only this occurrence of a repeating event. Bringing one back would make a separate event, so no Undo then.
        let repeating = e.hasRecurrenceRules
        try eventStore.remove(e, span: .thisEvent, commit: true)
        reload()
        return ("Deleted from your calendar", repeating ? nil : .restoreEvent(EventSnapshot(
            identifier: nil, title: before.title, start: before.start, end: before.end, isAllDay: before.isAllDay,
            location: before.location, notes: before.notes, calendarId: before.calendarId)))
    }

    func undo(_ token: UndoToken) async throws {
        try await ensureAccess()
        switch token {
        case .deleteEvent(let identifier):
            guard let e = eventStore.event(withIdentifier: identifier) else { throw ProposalError.eventNotFound }
            try eventStore.remove(e, span: .thisEvent, commit: true)
        case .restoreEvent(let s):
            // The changed event (never a repeating one), or a new one for a deleted event.
            let e = s.identifier.flatMap { eventStore.event(withIdentifier: $0) } ?? EKEvent(eventStore: eventStore)
            e.title = s.title
            e.isAllDay = s.isAllDay
            e.startDate = s.start
            e.endDate = s.end
            e.location = s.location
            e.notes = s.notes
            if e.calendar == nil {
                e.calendar = s.calendarId.flatMap { eventStore.calendar(withIdentifier: $0) } ?? eventStore.defaultCalendarForNewEvents
            }
            try eventStore.save(e, span: .thisEvent, commit: true)
        case .renameWorkout, .renameRoutine, .restoreWorkout, .restoreRoutine, .lawnBros, .gmailDraft, .app:
            return
        }
        reload()
    }

    static func snapshot(_ e: EKEvent) -> EventSnapshot {
        EventSnapshot(identifier: e.eventIdentifier, title: e.title ?? "Event", start: e.startDate, end: e.endDate, isAllDay: e.isAllDay,
                      location: e.location, notes: e.notes, calendarId: e.calendar?.calendarIdentifier)
    }

    /// Copies the proposal's fields onto the event. Fields not sent stay as they are; null clears location and notes.
    private func set(_ e: EKEvent, from p: ProposedAction, isNew: Bool) throws {
        if let title = p.string("title") { e.title = title }
        if let allDay = p.bool("all_day") { e.isAllDay = allDay }
        let oldStart = e.startDate
        let oldEnd = e.endDate
        // All-day events take the day as written; a UTC midnight would otherwise land on the day before here.
        let newStart = e.isAllDay ? p.allDay("start") : p.date("start")
        let newEnd = e.isAllDay ? p.allDay("end", after: newStart ?? e.startDate) : p.date("end")
        if let start = newStart { e.startDate = start }
        if let end = newEnd {
            e.endDate = end
        } else if let start = newStart {
            if let oldStart, let oldEnd, !isNew {
                e.endDate = start.addingTimeInterval(oldEnd.timeIntervalSince(oldStart))   // moving keeps the length
            } else {
                e.endDate = e.isAllDay ? start : start.addingTimeInterval(3600)
            }
        }
        if p.has("location") { e.location = p.string("location") }
        if p.has("notes") { e.notes = p.string("notes") }
        if let name = p.string("calendar") {
            guard let c = writableCalendars.first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) else {
                throw ProposalError.calendarNotFound(name)
            }
            e.calendar = c
        } else if isNew {
            e.calendar = blockCalendarId.flatMap { eventStore.calendar(withIdentifier: $0) } ?? eventStore.defaultCalendarForNewEvents
        }
        guard let s = e.startDate, let en = e.endDate, en >= s, !(en == s && !e.isAllDay) else { throw ProposalError.badTimes }
    }
}
