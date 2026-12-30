import Foundation

/// Check-in alerts as one-shot notifications for the next few days, so a check-in already done today
/// doesn't still buzz at its time (a daily repeating alert can't skip a day). Rescheduled on every launch,
/// on settings changes and after each check-in; ids keep the "checkin.morning" prefix the tap handler reads.
enum CheckinAlertPlan {
    /// Days ahead to schedule (today included). Kept small: check-ins share iOS's 64 pending slots with reminders.
    static let days = 4

    /// When to alert: the time on each of the next `days` days, skipping a time already past and today when done.
    static func fireDates(minutes: Int, doneToday: Bool, now: Date = Date(), days: Int = days, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return (0..<max(0, days)).compactMap { offset -> Date? in
            if offset == 0 && doneToday { return nil }
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let at = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day), at > now else { return nil }
            return at
        }
    }

    /// "checkin.morning.2026-12-30"
    static func id(type: String, at: Date, calendar: Calendar = .current) -> String {
        "checkin.\(type)." + LifeCoding.dayString(at, calendar: calendar)
    }

    /// The check-in type a notification id opens ("checkin.evening.2026-12-30" → "evening"); nil if it isn't one.
    static func type(fromNotificationId id: String) -> String? {
        let parts = id.split(separator: ".")
        guard parts.count >= 2, parts[0] == "checkin", ["morning", "evening"].contains(String(parts[1])) else { return nil }
        return String(parts[1])
    }
}

/// The yearly "Jake's birthday tomorrow" reminder the server makes for each person: which person it is,
/// so the reminder can offer "Text happy birthday" (a Messages draft you send yourself) and gift ideas.
enum BirthdayReminder {
    /// "Jake Miller's birthday tomorrow" → "Jake Miller" (straight or curly apostrophe; "birthday" alone too).
    static func personName(fromTitle title: String) -> String? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for marker in ["'s birthday", "’s birthday"] {
            guard let r = t.range(of: marker, options: [.caseInsensitive, .backwards]) else { continue }
            let rest = t[r.upperBound...].trimmingCharacters(in: .whitespaces).lowercased()
            guard rest.isEmpty || rest == "tomorrow" || rest == "today" else { continue }
            let name = t[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
        return nil
    }

    /// The person a birthday reminder is for, matched like quick-log (case, accents, spaces don't count).
    static func person(for title: String, in people: [Person]) -> Person? {
        guard let name = personName(fromTitle: title) else { return nil }
        let key = PeopleScreenDedupe.key(name)
        return people.first { PeopleScreenDedupe.key($0.name) == key }
    }
}

/// After a Yes on the Concerts page: offer "Add to Calendar" once, for an upcoming show that wasn't already a yes.
enum ConcertCalendarOffer {
    /// `c` is the show as it was before the tap; `today` is "yyyy-MM-dd".
    static func shouldOffer(_ c: Concert, today: String) -> Bool {
        c.decision != .yes && c.showDate.count == 10 && c.showDate >= today
    }
}

/// Weekly review suggestions: one already added (this session or before, as an open item with the same
/// title in that area) reads "Added", so reopening the review and tapping again doesn't make a duplicate.
enum WeeklyPlan {
    static func alreadyAdded(title: String, areaId: UUID?, items: [Item]) -> Bool {
        let key = PeopleScreenDedupe.key(title)
        guard !key.isEmpty else { return false }
        return items.contains { !$0.isDone && (areaId == nil || $0.areaId == areaId) && PeopleScreenDedupe.key($0.title) == key }
    }
}
