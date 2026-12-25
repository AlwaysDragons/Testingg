import Foundation

/// Reminder actions. Every change marks the row `pending_push` with a fresh `source_modified_at`,
/// so the on-device sync writes it to Apple Reminders and "most recent edit wins" holds.
extension LifeStore {
    @discardableResult
    func createReminder(title: String, at: Date, notifyMode: String? = nil, area: Area? = nil, repeatRule: String? = nil, notes: String? = nil, item: Item? = nil) async -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return true }
        let mode = notifyMode ?? settings?.defaultNotifyMode ?? "app"
        let ok = await perform { repo in
            let _: Reminder = try await repo.insert("reminders", [
                "title": .string(t), "remind_at": .of(at), "notify_mode": .string(mode), "area_id": .of(area?.id ?? item?.areaId), "item_id": .of(item?.id),
                "repeat_rule": .of(repeatRule), "notes": .of(notes), "sync_status": .string("pending_push"), "source_modified_at": .of(Date()),
            ])
        }
        await reload(["reminders"])
        return ok
    }

    func updateReminder(_ r: Reminder, _ fields: Row) async {
        var f = fields
        f["sync_status"] = .string("pending_push")
        f["source_modified_at"] = .of(Date())
        await perform { try await $0.patch("reminders", id: r.id, f) }
        await reload(["reminders"])
    }

    /// A repeating reminder moves to its next occurrence (like Apple Reminders); others are marked done.
    func completeReminder(_ r: Reminder) async {
        if let rule = SimpleRRule(r.repeatRule), let at = r.remindAt {
            // After a snooze, back to the series slot (Mon 7 AM), not the snoozed time of day.
            await updateReminder(r, ["remind_at": .of(ReminderRepeat.nextAfterDone(r, rule: rule, at: at)), "completed_at": .null])
            ReminderRepeat.didComplete(r)
        } else {
            await updateReminder(r, ["completed_at": .of(Date())])
        }
    }

    func reopenReminder(_ r: Reminder) async {
        await updateReminder(r, ["completed_at": .null])
    }

    /// Snoozing a repeating reminder moves only this occurrence: its series slot is remembered (see `ReminderRepeat`).
    func snooze(_ r: Reminder, until date: Date) async {
        ReminderRepeat.rememberBeforeSnooze(r)
        await updateReminder(r, ["remind_at": .of(date), "completed_at": .null])
    }

    /// In Apple Reminders → mark pending_delete (the sync removes both); otherwise delete now.
    func deleteReminder(_ r: Reminder) async {
        if r.appleReminderId != nil {
            await perform { try await $0.patch("reminders", id: r.id, ["sync_status": .string("pending_delete"), "source_modified_at": .of(Date())]) }
        } else {
            await perform { try await $0.delete("reminders", id: r.id) }
        }
        await reload(["reminders"])
    }

    /// Puts reminders in an area after you confirm (e.g. every "Bros:" reminder → Lawn Bros).
    /// Only area_id changes: it isn't an Apple Reminders field, so nothing is pushed to Apple.
    @discardableResult
    func assignArea(_ rs: [Reminder], to area: Area) async -> Bool {
        let ids = rs.map(\.id)
        let ok = await perform { repo in
            for id in ids { try await repo.patch("reminders", id: id, ["area_id": .of(area.id)]) }
        }
        await reload(["reminders"])
        return ok
    }

    /// Reminders grouped for the Reminders view and Today. `overdue` uses the shared date-only rule
    /// (a reminder with no time isn't late until its day ends); `today` is the rest due before tomorrow.
    func reminderGroups(now: Date = Date(), calendar: Calendar = .current) -> (overdue: [Reminder], today: [Reminder], upcoming: [Reminder], done: [Reminder]) {
        let visible = reminders.filter { $0.syncStatus != "pending_delete" }
        let endOfToday = ReminderDates.endOfDay(now, calendar: calendar)
        let open = visible.filter { !$0.isDone }
        let key: (Reminder) -> Date = { ReminderDates.sortKey($0, calendar: calendar) }
        let overdue = ReminderDates.overdue(open, now: now, calendar: calendar)
        let today = open.filter { ReminderDates.isDueLaterToday($0, now: now, calendar: calendar) }.sorted { key($0) < key($1) }
        let upcoming = open.filter { ($0.remindAt ?? .distantFuture) >= endOfToday }.sorted { key($0) < key($1) }
        let done = visible.filter(\.isDone).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        return (overdue, today, upcoming, done)
    }
}

/// Default time for a quick-added reminder: the next full hour, at least 30 minutes away.
enum ReminderDefaults {
    static func nextSlot(after now: Date = Date(), calendar: Calendar = .current) -> Date {
        let base = now.addingTimeInterval(30 * 60)
        let comps = calendar.dateComponents([.year, .month, .day, .hour], from: base)
        let hour = calendar.date(from: comps) ?? base
        return hour < base ? hour.addingTimeInterval(3600) : hour
    }
}

/// A short line for the assistant: overdue and today's open reminders (includes ones synced from Apple Reminders).
enum ReminderContext {
    /// The same open reminders Home and Today show (the dashboard, synced with Apple Reminders),
    /// with exact counts so the assistant lists them all or says "N of M".
    static func line(_ reminders: [Reminder], now: Date = Date(), calendar: Calendar = .current) -> String? {
        let open = reminders.filter { !$0.isDone && $0.syncStatus != "pending_delete" }
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        // Shared date-only rule: a reminder with no time is due all day, not overdue until the day ends.
        let overdue = ReminderDates.overdue(open, now: now, calendar: calendar)
        let today = open.filter { guard let at = $0.remindAt else { return false }; return !ReminderDates.isOverdue(at, now: now, calendar: calendar) && at < endOfToday }
            .sorted { ReminderDates.sortKey($0, calendar: calendar) < ReminderDates.sortKey($1, calendar: calendar) }
        guard !overdue.isEmpty || !today.isEmpty else { return "Dashboard reminders: none overdue or due today" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "h:mm a"
        let limit = 15
        func list(_ rs: [Reminder], time: Bool) -> String {
            let shown = rs.prefix(limit).map { r in time && !ReminderDates.isDateOnly(r, calendar: calendar) ? "\(f.string(from: r.remindAt ?? now)) \(r.title)" : r.title }.joined(separator: "; ")
            return rs.count > limit ? shown + " (showing \(limit) of \(rs.count))" : shown
        }
        var parts: [String] = []
        if !overdue.isEmpty { parts.append("\(overdue.count) overdue: " + list(overdue, time: false)) }
        if !today.isEmpty { parts.append("\(today.count) due later today: " + list(today, time: true)) }
        return "Dashboard reminders (the same list Home shows, synced with Apple Reminders; give these exact counts): " + parts.joined(separator: ". ")
    }
}
