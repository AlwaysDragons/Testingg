import SwiftUI

/// Today, in order: Now / Next, Overdue (with one bulk-move menu), the rest of today (with free gaps), all-day events in one
/// small strip, then tomorrow. Check-ins and the weekly review open on top of Today and return here.
struct TodayView: View {
    @Environment(LifeStore.self) private var store
    @State private var editingReminder: Reminder?
    @Environment(EverydayStore.self) private var everyday
    @Environment(CalendarService.self) private var calendar
    @State private var showPlan = false
    @Environment(FocusStore.self) private var focus
    @Environment(AreaLock.self) private var areaLock
    @State private var undo = ReminderUndo()
    @State private var reviewQueue: OverdueQueue?
    /// Check-in opened from Today: presented by Today itself, so closing it comes back here.
    @State private var checkinType: CheckinChoice?
    @State private var showAllDay = false
    /// A Lawn Bros job tapped in the timeline.
    @State private var lawnBrosJob: LBIdBox?
    /// A bulk move of overdue to-dos is running.
    @State private var bulkBusy = false
    /// A one-tap calendar move that failed (read-only calendar, event gone).
    @State private var moveError: String?
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 64
    /// Re-tapping Today in the tab bar closes pages opened from Today (`TabReselects`).
    @Environment(\.tabReselects) private var reselects
    @State private var atRoot = true
    @State private var stackId = 0

    /// Items outside Face ID-locked areas (unless unlocked this session).
    private var lockedAreaIds: Set<UUID> { Set(store.areas.filter { !areaLock.isOpen($0) }.map(\.id)) }
    private var visibleItems: [Item] {
        let hidden = lockedAreaIds
        return hidden.isEmpty ? store.items : store.items.filter { !hidden.contains($0.areaId) }
    }
    private var visibleReminders: [Reminder] {
        let hidden = lockedAreaIds
        let pendingDelete = undo.hiddenIds
        return store.reminders.filter { r in !pendingDelete.contains(r.id) && (r.areaId.map { !hidden.contains($0) } ?? true) }
    }

    /// With Calendar on, today is one timeline of events, timed items and reminders.
    private var useTimeline: Bool { store.isEnabled(.calendar) && calendar.authorized }

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
                content(now: context.date)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Today")
            .refreshable { await store.reloadAll() }
            .environment(undo)
            .duplicateLinkSync()   // linked season-plan tasks and reminders finish together
            .dsBottomDock(isPresented: undo.pending != nil) { UndoBar(undo: undo) }
            .sheet(item: $editingReminder) { ReminderEditor(reminder: $0) }
            .sheet(isPresented: $showPlan) { PlanDaySheet() }
            .sheet(item: $reviewQueue) { OverdueReviewSheet(ids: $0.ids) }
            .sheet(item: $checkinType) { CheckinSheet(type: $0.type).environment(everyday) }
            .sheet(item: $lawnBrosJob) { b in LBJobSheet(jobId: b.id, accent: LawnBrosToday.accent(store.areas)).tint(LawnBrosToday.accent(store.areas)) }
            .alert("Couldn't move it", isPresented: Binding(get: { moveError != nil }, set: { if !$0 { moveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(moveError ?? "") }
            .toolbar {
                if useTimeline {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Plan my day") { showPlan = true }
                    }
                }
                if store.isEnabled(.focus) || store.isEnabled(.nextAction) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if store.isEnabled(.nextAction) { Button("What should I do now?", systemImage: "sparkle") { focus.showNextAction = true } }
                            if store.isEnabled(.focus) {
                                Button(focus.active == nil ? "Focus" : "Focus (running)", systemImage: "timer") { focus.showSheet = true }
                            }
                        } label: { Image(systemName: "ellipsis").fontWeight(DS.symbolWeight) }
                        .accessibilityLabel("More")
                    }
                }
            }
            .onAppear {
                atRoot = true
                undo.store = store
                if useTimeline { calendar.reload() }
            }
            .onDisappear {
                atRoot = false
                Task { await undo.commit() }
            }
            .onChange(of: reselects.count(.today)) { _, _ in
                // Rebuilding the stack is the only way back past plain links; never while an Undo is showing.
                if TabReselectAction.decide(atRoot: atRoot, pushed: false, busy: undo.pending != nil) == .popToRoot { stackId += 1 }
            }
        }
        .id(stackId)
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let reminders = visibleReminders
        let overdueReminders = ReminderDates.overdue(reminders, now: now)
        let openItems = visibleItems.filter { !$0.isDone && !$0.isHabit && $0.dueDate != nil }
        let itemGroups = Summaries.group(openItems, now: now)
        let overdueItems = itemGroups.first { $0.0 == .overdue }?.1 ?? []
        // Built once per minute tick and shared by Now/Next and Later (it reads every event, to-do and reminder).
        let day = useTimeline ? timelineDay(now: now, reminders: reminders) : TodayLayout.Day()
        List {
            SignInNotice(title: "Sign in to see your day", message: "Tasks, reminders and habits come from your account. Set up Cloud sync first.")
            // Greeting, date and "3 left · 4 done" with a ring: the 3-second answer to "how's today going?".
            if store.hasLoaded {
                Section {
                    TodayHeaderCard(progress: TodayProgress.compute(items: visibleItems, reminders: reminders, now: now), now: now,
                                    streak: checkinStreak(now: now))
                }
                .listRowBackground(DS.Palette.surface)
            }
            checkinPrompt(now: now)
            if store.isEnabled(.insights) { InsightsSection() }

            ConflictBannerSection(reminders: reminders)   // reminders during a shift / class / event (ConflictViews)
            // 1. Now / Next comes first (timeline on), then a compact Overdue section.
            if useTimeline { nowNextSection(now: now, day: day) }

            // 2. Overdue
            if !overdueReminders.isEmpty || !overdueItems.isEmpty {
                Section {
                    ForEach(overdueReminders.prefix(5)) { r in ReminderRow(reminder: r) { editingReminder = r } }
                    if overdueReminders.count > 5 {
                        NavigationLink { RemindersView() } label: {
                            Text("\(overdueReminders.count - 5) more overdue").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary)
                        }
                    }
                    ForEach(overdueItems) { item in itemRow(item, now: now) }
                    if overdueItems.count > 1 { bulkMenu(overdueItems, now: now) }
                } header: {
                    if overdueReminders.isEmpty {
                        SectionHeader(title: "Overdue")
                    } else {
                        SectionHeader(title: "Overdue", actionTitle: "Review \(overdueReminders.count)") {
                            reviewQueue = OverdueQueue(ids: overdueReminders.map(\.id))
                        }
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }

            // Birthdays, expiring documents and shows you said Yes to, in the next few days.
            TodayHeadsUpSection(now: now)

            // The same work entered as a reminder and a to-do / season task: review, never auto-deleted.
            let duplicates = DuplicateActions.pairs(store: store).count
            if duplicates > 0 {
                Section {
                    NavigationLink { DuplicateReviewView() } label: {
                        ListRow(title: duplicates == 1 ? "1 possible duplicate" : "\(duplicates) possible duplicates",
                                subtitle: "Link or merge them so they finish together", symbol: "square.on.square")
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }

            if useTimeline {
                timelineSections(now: now, day: day)
            } else {
                plainToday(now: now, reminders: reminders, groups: itemGroups)
            }
            LawnBrosTodaySection(timedJobsInTimeline: useTimeline)   // Lawn Bros untimed jobs + due season tasks (timed jobs are in the timeline)

            // Tomorrow's to-dos (reminders for tomorrow live in the Reminders list).
            if let tomorrow = itemGroups.first(where: { $0.0 == .tomorrow })?.1, !tomorrow.isEmpty {
                Section {
                    ForEach(tomorrow) { item in itemRow(item, now: now) }
                } header: { SectionHeader(title: "Tomorrow") }
                .listRowBackground(DS.Palette.surface)
            }

            Section {
                NavigationLink { RemindersView() } label: {
                    Text("All reminders").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary)
                }
            }
            .listRowBackground(DS.Palette.surface)

            everydaySection(now: now)
        }
    }

    // MARK: Timeline

    /// Today's timeline split into Now/Next, Later, Anytime and All day.
    private func timelineDay(now: Date, reminders: [Reminder]) -> TodayLayout.Day {
        let lawnBros = LawnBrosToday.events(areas: store.areas, hidden: lockedAreaIds, now: now)   // timed Lawn Bros jobs, marked "Lawn Bros"
        let entries = Timeline.build(events: calendar.today + lawnBros, items: visibleItems, reminders: reminders, day: now)
        return TodayLayout.split(entries, now: now)
    }

    /// Now / Next, under a "now" line: the first section on Today.
    @ViewBuilder
    private func nowNextSection(now: Date, day: TodayLayout.Day) -> some View {
        Section {
            nowLine(now)
            if day.nowNext.isEmpty && day.later.isEmpty && day.anytime.isEmpty {
                Text("Nothing else scheduled today").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary)
            }
            ForEach(day.nowNext) { entry in entryRow(entry, now: now) }
        } header: { SectionHeader(title: day.nowNext.contains(where: { ($0.time ?? .distantFuture) <= now }) ? "Now" : "Next", prominent: true) }
        footer: {
            // One calm line: what's left today, so the glance answers "how much more?".
            if let summary = DaySummary.text(day) { Text(summary).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
        }
        .listRowBackground(DS.Palette.surface)
    }

    /// One menu for every overdue to-do: move them all to today or tomorrow, or drop their dates.
    private func bulkMenu(_ items: [Item], now: Date) -> some View {
        Menu {
            Button("Do all today", systemImage: "sun.max") { bulkMove(items, .today) }
            Button("Move all to tomorrow", systemImage: "sunrise") { bulkMove(items, .tomorrow) }
            Button("Drop their due dates", systemImage: "calendar.badge.minus") { bulkMove(items, .clearDate) }
        } label: {
            Label(bulkBusy ? "Moving…" : "Move all \(items.count) overdue to-dos", systemImage: "arrow.forward.circle")
                .font(DS.Typo.body)
                .foregroundStyle(DS.Palette.accent)
                .frame(maxWidth: .infinity, minHeight: DS.Layout.minTouch, alignment: .leading)
                .contentShape(Rectangle())
        }
        .disabled(bulkBusy)
    }

    /// Runs one bulk move once (a second tap while it runs is ignored), then reloads items.
    private func bulkMove(_ items: [Item], _ move: TodayLayout.BulkMove) {
        guard !bulkBusy else { return }
        let changes = TodayLayout.bulkDue(items, move)
        guard !changes.isEmpty else { return }
        bulkBusy = true
        Task {
            let ok = await store.perform { repo in
                for c in changes { try await repo.updateItem(c.id, ["due_date": .of(c.due)]) }
            }
            await store.reload(["items"])   // shows what moved, even if a later one failed
            bulkBusy = false
            if ok { DS.Haptics.success() } else { DS.Haptics.warning() }
        }
    }

    @ViewBuilder
    private func timelineSections(now: Date, day: TodayLayout.Day) -> some View {
        // 3. The rest of today, with free gaps between.
        if !day.later.isEmpty || !day.anytime.isEmpty {
            Section {
                ForEach(day.later) { row in
                    switch row {
                    case .entry(let e): entryRow(e, now: now)
                    case .free(let start, let end): freeRow(start: start, end: end)
                    }
                }
                ForEach(day.anytime) { entry in entryRow(entry, now: now) }
            } header: { SectionHeader(title: "Later today") }
            .listRowBackground(DS.Palette.surface)
        }

        // 4. All-day events: one small strip, tap to see them.
        if !day.allDay.isEmpty {
            Section {
                Button { withAnimation(DS.Motion.spring) { showAllDay.toggle() } } label: {
                    HStack(spacing: DS.Space.m) {
                        Text("All day").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            .frame(width: timeWidth, alignment: .leading)
                        Text(TodayLayout.allDayLabel(day.allDay)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                        Spacer(minLength: DS.Space.s)
                        Image(systemName: showAllDay ? "chevron.up" : "chevron.down").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("All-day events: " + day.allDay.map(\.title).joined(separator: ", "))
                .accessibilityHint(showAllDay ? "Collapse" : "Expand")
                if showAllDay {
                    ForEach(day.allDay) { e in
                        ListRow(title: e.title, subtitle: e.calendarTitle.nilIfEmpty, symbol: "calendar", accent: eventColor(e))
                    }
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    private func nowLine(_ now: Date) -> some View {
        HStack(spacing: DS.Space.m) {
            Text(ReminderDates.clock(now)).font(DS.Typo.caption).monospacedDigit().foregroundStyle(DS.Palette.accent)
                .frame(width: timeWidth, alignment: .leading)
            Rectangle().fill(DS.Palette.accent).frame(height: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now, \(ReminderDates.clock(now))")
    }

    private func freeRow(start: Date, end: Date) -> some View {
        HStack(spacing: DS.Space.m) {
            Text(ReminderDates.clock(start)).font(DS.Typo.caption).monospacedDigit().foregroundStyle(DS.Palette.secondary)
                .frame(width: timeWidth, alignment: .leading)
            Text(TodayLayout.freeLabel(start: start, end: end)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func entryRow(_ entry: TimelineEntry, now: Date) -> some View {
        let time = entry.time.map { ReminderDates.clock($0) } ?? "Any time"
        switch entry.kind {
        case .reminder(let r):
            ReminderRow(reminder: r, timeColumn: time) { editingReminder = r }
        case .item(let item):
            NavigationLink { ItemDetailView(item: item) } label: {
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
                    timeText(time)
                    let area = store.area(item.areaId)
                    ListRow(title: item.title, subtitle: area?.name, symbol: area?.symbol ?? "circle",
                            accent: DS.Palette.area(for: area))
                }
                .accessibilityElement(children: .combine)
            }
            .swipeActions(edge: .leading) {
                Button("Done", systemImage: "checkmark") { DS.Haptics.success(); Task { await store.setDone(item, true) } }
                    .tint(DS.Palette.positive)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Tomorrow", systemImage: "sunrise") { bulkMove([item], .tomorrow) }.tint(DS.Palette.accent)
            }
            .contextMenu { itemMenu(item) }
        case .event(let e):
            if let jobId = LawnBrosLogic.jobId(fromEventId: e.id) {
                Button { lawnBrosJob = LBIdBox(id: jobId) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
                        timeText(time)
                        ListRow(title: e.title, subtitle: eventSubtitle(e, now: now), symbol: "leaf", accent: eventColor(e))
                    }
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
            } else {
                // Tap for the event (and Edit); long-press for one-tap moves.
                NavigationLink { EventDetailHost(eventId: e.id) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
                        timeText(time)
                        ListRow(title: e.title, subtitle: eventSubtitle(e, now: now), symbol: "calendar", accent: eventColor(e))
                    }
                    .accessibilityElement(children: .combine)
                }
                .contextMenu {
                    ForEach(EventShift.available(isAllDay: e.isAllDay, writable: true, start: e.start, now: now)) { shift in
                        Button(shift.title, systemImage: shift.symbol) { moveEvent(e, shift) }
                    }
                }
            }
        }
    }

    /// One-tap move of a calendar event; read-only calendars and missing events say why.
    private func moveEvent(_ e: CalEvent, _ shift: EventShift) {
        if calendar.move(e.id, shift) { DS.Haptics.success() } else { DS.Haptics.warning(); moveError = calendar.lastError ?? "Try again in Calendar." }
    }

    /// Long-press on a to-do: finish it, or push it without opening it.
    @ViewBuilder
    private func itemMenu(_ item: Item) -> some View {
        Button("Done", systemImage: "checkmark") { DS.Haptics.success(); Task { await store.setDone(item, true) } }
        if item.dueDate != nil {
            Button("Today", systemImage: "sun.max") { bulkMove([item], .today) }
            Button("Tomorrow", systemImage: "sunrise") { bulkMove([item], .tomorrow) }
            Button("Remove due date", systemImage: "calendar.badge.minus") { bulkMove([item], .clearDate) }
        }
    }

    private func timeText(_ text: String) -> some View {
        Text(text).font(DS.Typo.caption).monospacedDigit().foregroundStyle(DS.Palette.secondary)
            .frame(width: timeWidth, alignment: .leading)
    }

    /// The calendar's own color when known, else neutral.
    private func eventColor(_ e: CalEvent) -> Color {
        e.colorHex.map { DS.Palette.area(hex: $0) } ?? DS.Palette.secondary
    }

    /// "Until 3 PM · 25 min left" while it runs; "In 20 min · 1 h · Work" when it's close; else length · calendar.
    private func eventSubtitle(_ e: CalEvent, now: Date) -> String? {
        if e.start <= now && e.end > now {
            return ["Until \(ReminderDates.clock(e.end))", TimelineStatus.label(start: e.start, end: e.end, now: now)].compactMap { $0 }.joined(separator: " · ")
        }
        let m = Int(e.end.timeIntervalSince(e.start) / 60)
        let length = m >= 60 ? "\(m / 60) h" + (m % 60 == 0 ? "" : " \(m % 60) min") : "\(m) min"
        let soon = TimelineStatus.label(start: e.start, end: e.end, now: now, horizonMinutes: 60)
        return [soon, length, e.calendarTitle.nilIfEmpty].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Without Calendar

    @ViewBuilder
    private func plainToday(now: Date, reminders: [Reminder], groups: [(Summaries.DueGroup, [Item])]) -> some View {
        let dueToday = reminders.filter { ReminderDates.isDueLaterToday($0, now: now) }
            .sorted { ReminderDates.sortKey($0) < ReminderDates.sortKey($1) }
        let todayItems = groups.first { $0.0 == .today }?.1 ?? []
        if dueToday.isEmpty && todayItems.isEmpty {
            Section {
                EmptyState(symbol: "sun.max", title: "Nothing due today", message: "Reminders and items with a due date show up here.")
            }
            .listRowBackground(DS.Palette.surface)
        } else {
            Section {
                ForEach(dueToday) { r in ReminderRow(reminder: r) { editingReminder = r } }
                ForEach(todayItems) { item in itemRow(item, now: now) }
            } header: { SectionHeader(title: "Today") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    private func itemRow(_ item: Item, now: Date) -> some View {
        NavigationLink { ItemDetailView(item: item) } label: {
            let area = store.area(item.areaId)
            ListRow(title: item.title, subtitle: area?.name, symbol: area?.symbol,
                    accent: DS.Palette.area(for: area)) {
                if let due = item.dueDate {
                    let late = Summaries.isOverdue(item, now: now, calendar: .current)
                    RowValue(text: Self.itemDueLabel(due, now: now), color: late ? DS.Palette.critical : DS.Palette.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .listRowBackground(DS.Palette.surface)
        .swipeActions(edge: .leading) {
            Button("Done", systemImage: "checkmark") {
                DS.Haptics.success()
                Task { await store.setDone(item, true) }
            }
            .tint(DS.Palette.positive)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if item.dueDate != nil {
                Button("Tomorrow", systemImage: "sunrise") { bulkMove([item], .tomorrow) }.tint(DS.Palette.accent)
            }
        }
        .contextMenu { itemMenu(item) }
    }

    /// Items with a midnight due date are date-only too ("Today", "3 days late").
    static func itemDueLabel(_ due: Date, now: Date) -> String { ReminderDates.label(due, now: now) }

    // MARK: Check-ins, review, journal

    /// The check-in that fits the time of day, at the top while it's still to do.
    @ViewBuilder
    private func checkinPrompt(now: Date) -> some View {
        if store.isEnabled(.checkins), let type = TodayLayout.checkinType(now: now), everyday.checkin(type: type, on: now) == nil {
            Section {
                Button { checkinType = CheckinChoice(type: type) } label: {
                    ListRow(title: type == "morning" ? "Morning check-in" : "Evening check-in",
                            subtitle: type == "morning" ? "Mood, energy and today's top priority" : "Mood, energy and today's wins",
                            symbol: type == "morning" ? "sun.horizon" : "moon")
                }
                .buttonStyle(.plain)
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    /// Saved check-ins (tap to edit), the other check-in, weekly review and journal: each only when switched on.
    @ViewBuilder
    private func everydaySection(now: Date) -> some View {
        let checkinsOn = store.isEnabled(.checkins)
        let morning = everyday.checkin(type: "morning", on: now)
        let evening = everyday.checkin(type: "evening", on: now)
        let prompt = TodayLayout.checkinType(now: now)
        if checkinsOn || store.isEnabled(.weeklyReview) || store.isEnabled(.journal) {
            Section {
                if checkinsOn {
                    checkinRow("morning", saved: morning, prompted: prompt == "morning")
                    checkinRow("evening", saved: evening, prompted: prompt == "evening")
                }
                if store.isEnabled(.weeklyReview) {
                    NavigationLink { WeeklyReviewView() } label: { ListRow(title: "Weekly review", symbol: "calendar") }
                }
                if store.isEnabled(.journal) {
                    NavigationLink { JournalView() } label: { ListRow(title: "Journal", symbol: "book") }
                }
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    /// A saved check-in shows as done; an unsaved one that isn't prompted at the top stays available here.
    @ViewBuilder
    private func checkinRow(_ type: String, saved: Checkin?, prompted: Bool) -> some View {
        let title = type == "morning" ? "Morning check-in" : "Evening check-in"
        if let saved {
            Button { checkinType = CheckinChoice(type: type) } label: {
                ListRow(title: title, subtitle: Self.checkinSummary(saved), symbol: "checkmark.circle.fill", accent: DS.Palette.positive)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit")
        } else if !prompted {
            Button { checkinType = CheckinChoice(type: type) } label: {
                ListRow(title: title, symbol: type == "morning" ? "sun.horizon" : "moon")
            }
            .buttonStyle(.plain)
        }
    }

    /// "5 days in a row" of check-ins (any type), when check-ins are on.
    private func checkinStreak(now: Date) -> String? {
        guard store.isEnabled(.checkins) else { return nil }
        return DayStreak.label(DayStreak.count(everyday.checkins.map(\.date), now: now)).map { "Check-ins · " + $0 }
    }

    /// "Done · Mood good · energy steady" (the same words as the check-in scales).
    static func checkinSummary(_ c: Checkin) -> String {
        CheckinWords.summary(mood: c.mood, energy: c.energy).map { "Done · " + $0 } ?? "Done"
    }
}

/// Which check-in Today opened (morning or evening).
struct CheckinChoice: Identifiable {
    let type: String
    var id: String { type }
}
