import Foundation

/// The parts of the nightly journal that talk to Supabase, EventKit and notifications.
/// Pure date math and text live in NightlyJournal.swift.
extension NightlyJournal {
    static func journalOn(_ settings: UserSettings?) -> Bool {
        settings?.features[Feature.journal.rawValue]?.bool ?? false
    }

    /// The day's entry from the server (nil = none yet). Throws when it couldn't be read (offline), so a
    /// failed read never looks like "missing".
    static func fetchEntry(_ client: SupabaseClient, day: Date) async throws -> JournalEntry? {
        let rows: [JournalEntry] = try await LifeRepository(client: client).get(
            "journal_entries", ["select": "id,date,content,source", "date": "eq.\(LifeCoding.dayString(day))", "limit": "1"])
        return rows.first
    }

    /// `fetchEntry` without throwing: `read` is false when the server couldn't be reached.
    static func lookUp(_ client: SupabaseClient, day: Date) async -> (read: Bool, entry: JournalEntry?) {
        do { return (true, try await fetchEntry(client, day: day)) } catch { return (false, nil) }
    }

    /// Writes the entry exactly like "Write today's entry": the agent's `journal` task, saved as source "ai"
    /// by `ai_save_journal`, which keeps a manual entry.
    static func write(_ client: SupabaseClient, day: Date) async -> Bool {
        struct R: Decodable { let content: String; let saved: Bool }
        do {
            _ = try await AgentClient(supabase: client).task("journal", params: ["date": .string(LifeCoding.dayString(day))], as: R.self)
            return true
        } catch {
            return false
        }
    }

    /// Shifts on `day` from the calendar (the paycheck's job keywords; empty without Calendar access or jobs).
    @MainActor
    static func shifts(on day: Date, calendar: Calendar = .current) -> [PayShift] {
        let settings = PaySettings.decode(UserDefaults.standard.string(forKey: PaySettings.storageKey) ?? "")
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let raw = PayCalendar.events(from: start, to: end, calendarId: settings.calendarId)
            .filter { calendar.isDate($0.start, inSameDayAs: day) }
        return PaycheckLogic.shifts(raw, settings: settings)
    }

    /// Tonight's notification text from the day's data. Nil when the digest couldn't be read (the generic line is used).
    @MainActor
    static func computeSummary(_ client: SupabaseClient, day: Date, now: Date = Date()) async -> String? {
        guard let digest: JSONValue = try? await LifeRepository(client: client).rpc("ai_day_digest", ["p_date": .string(LifeCoding.dayString(day))]) else { return nil }
        return summary(facts(digest: digest, shifts: shifts(on: day), now: now)) ?? writtenBody
    }

    /// When today's entry exists before the journal time: saves the summary tonight's notification shows.
    @MainActor
    static func refreshSummary(_ client: SupabaseClient, settings: UserSettings?, now: Date = Date()) async {
        let auto = NightlyJournalSettings(settings: settings)
        guard auto.notify, now < fireDate(on: now, minutes: auto.minutes) else { return }
        if let text = await computeSummary(client, day: now, now: now) { saveSummary(text, day: now) }
    }

    /// Replaces the pending journal notifications: the next three nights at the chosen time, each with a fixed
    /// per-day id. Tonight's carries the day's summary when the entry was written before the time.
    /// The time was picked by you, so quiet hours don't move it; the app's notification switch still applies.
    @MainActor
    static func scheduleNotifications(settings: UserSettings?, now: Date = Date()) async {
        let scheduler = NotificationScheduler.shared
        let auto = NightlyJournalSettings(settings: settings)
        scheduler.cancel(ids: staleIds(now: now))
        guard settings?.notificationsEnabled == true, journalOn(settings), auto.notify else { return }
        for p in plan(now: now, minutes: auto.minutes, summary: savedSummary()) {
            await scheduler.schedule(id: p.id, title: title, body: p.body, at: p.components, repeats: false)
        }
    }

    /// The background refresh's earliest start for the journal (nil when it's off). Combined with the briefing's.
    static func refreshBeginDate(settings: UserSettings?, now: Date = Date()) -> Date? {
        let auto = NightlyJournalSettings(settings: settings)
        guard journalOn(settings), auto.autoWrite else { return nil }
        return refreshBegin(now: now, minutes: auto.minutes, writtenToday: isWritten(now), calendar: .current)
    }

    /// True when a background wake now belongs to the journal (so it doesn't also fetch a briefing at night).
    static func backgroundWakeIsJournal(settings: UserSettings?, now: Date = Date()) -> Bool {
        let auto = NightlyJournalSettings(settings: settings)
        return journalOn(settings) && auto.autoWrite && inBackgroundWindow(now: now, minutes: auto.minutes)
    }

    /// Background refresh near the journal time: write today's entry if it's missing, then prepare the summary.
    @MainActor
    static func backgroundRun(_ client: SupabaseClient, settings: UserSettings?, now: Date = Date()) async {
        let found = await lookUp(client, day: now)
        guard found.read else { return }
        let existing = found.entry
        var written = existing != nil
        if shouldWrite(existing: existing) {
            noteTry(now, now: now)
            written = await write(client, day: now)
        }
        guard written else { return }
        markWritten(now)
        await refreshSummary(client, settings: settings, now: now)
    }

    /// On launch and every foreground: if the journal time has passed (tonight's, or last night's before it)
    /// and that day has no entry, write it now. Then refresh tonight's notification and the background request.
    @MainActor
    static func foregroundCheck(everyday: EverydayStore, settings: UserSettings?, now: Date = Date()) async {
        guard let client = everyday.client, journalOn(settings) else { return }
        let auto = NightlyJournalSettings(settings: settings)
        let cal = Calendar.current
        if auto.autoWrite {
            let day = catchUpDay(now: now, minutes: auto.minutes, calendar: cal)
            let found = await lookUp(client, day: day)
            if found.read {
                if shouldWrite(existing: found.entry) {
                    if mayTry(day, now: now) {
                        noteTry(day, now: now)
                        await everyday.generateJournal(for: day)
                    }
                } else if everyday.entry(for: day) == nil {
                    await everyday.reload()   // written in the background: show it
                }
            }
        }
        let today = await lookUp(client, day: now)
        if today.read, today.entry != nil {
            markWritten(now)
            await refreshSummary(client, settings: settings, now: now)
        }
        await BriefingService.schedule(settings: settings, now: now)   // also reschedules the journal notifications
    }
}

extension EverydayStore {
    /// A tap on the nightly notification: open the journal on any tab, writing that day's entry if it's missing.
    func openJournal(notificationId: String) {
        pendingJournalDay = NightlyJournal.day(fromNotificationId: notificationId) ?? Date()
        showJournal = true
    }

    /// Runs once the journal sheet is up and the account is connected.
    func handlePendingJournal() async {
        guard let day = pendingJournalDay, let client else { return }
        pendingJournalDay = nil
        do {
            if try await NightlyJournal.fetchEntry(client, day: day) == nil {
                await generateJournal(for: day)
            } else {
                await reload()
            }
        } catch {
            await reload()
        }
    }
}
