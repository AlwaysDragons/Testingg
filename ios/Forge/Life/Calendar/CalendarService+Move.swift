import EventKit
import Foundation

/// One-tap moves of a calendar event from Today's long-press menu ("15 min later", "Tomorrow, same time").
/// Only this occurrence moves (`.thisEvent`); the event keeps its length. You tapped it, so nothing else asks.
extension CalendarService {
    /// The moves the Today menu can offer for a row (none for read-only calendars, all-day or missing events).
    func shifts(for calEventId: String, now: Date = Date()) -> [EventShift] {
        guard let e = ekEvent(for: calEventId) else { return [] }
        return EventShift.available(isAllDay: e.isAllDay, writable: e.calendar?.allowsContentModifications ?? false,
                                    start: e.startDate, now: now)
    }

    /// Moves one occurrence. Returns false (with `lastError`) when the event is gone or the save fails.
    @discardableResult
    func move(_ calEventId: String, _ shift: EventShift) -> Bool {
        guard let e = ekEvent(for: calEventId), let start = e.startDate, let end = e.endDate else {
            lastError = "That event isn't in Calendar anymore."
            return false
        }
        guard e.calendar?.allowsContentModifications == true, !e.isAllDay else {
            lastError = "This calendar can't be changed from Forge."
            return false
        }
        let moved = EventShift.shifted(start: start, end: end, shift)
        e.startDate = moved.start
        e.endDate = moved.end
        do {
            try eventStore.save(e, span: .thisEvent, commit: true)
            lastError = nil
            reload()
            return true
        } catch {
            eventStore.reset()
            lastError = error.localizedDescription
            reload()
            return false
        }
    }

    /// Whether the system edit screen can change this event (a calendar that allows edits).
    func canEdit(_ calEventId: String) -> Bool {
        ekEvent(for: calEventId)?.calendar?.allowsContentModifications ?? false
    }
}
