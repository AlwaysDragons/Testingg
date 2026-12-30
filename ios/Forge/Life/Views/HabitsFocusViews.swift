import SwiftUI

/// Habits in an area: one tap to check off, streak on the right.
struct HabitsSection: View {
    @Environment(LifeStore.self) private var store
    @Environment(HabitsStore.self) private var habits
    let area: Area
    /// Habits logged this session, so a quick double tap can't log twice before the store catches up.
    @State private var logging: Set<UUID> = []

    var body: some View {
        let list = store.items(in: area).filter { $0.isHabit && !$0.isDone }
        if !list.isEmpty {
            Section {
                ForEach(list) { item in
                    let done = (habits.streaks[item.id]?.doneToday ?? Summaries.isLoggedToday(item, store.logs, now: Date(), calendar: .current))
                        || logging.contains(item.id)
                    Button {
                        guard !done else { return }
                        DS.Haptics.success()
                        logging.insert(item.id)
                        Task { await habits.log(item, store: store); logging.remove(item.id) }
                    } label: {
                        ListRow(title: item.title, symbol: done ? "checkmark.circle.fill" : "circle",
                                accent: done ? DS.Palette.area(for: area) : DS.Palette.secondary) {
                            VStack(alignment: .trailing, spacing: DS.Space.xs) {
                                // One chip: the streak, in the area color (a streak is good news, never red).
                                if let s = habits.streaks[item.id], s.current > 0 {
                                    DSChip("\(s.current) \(s.unit ?? "day")\(s.current == 1 ? "" : "s")", symbol: DSArea.habits.symbol,
                                           color: DS.Palette.area(for: area))
                                }
                                // The last 7 days at a glance (daily habits only).
                                if HabitWeek.isDaily(recurrence: item.recurrence) {
                                    HabitWeekDots(days: HabitWeek.days(itemId: item.id, logs: store.logs, doneToday: done),
                                                  color: DS.Palette.area(for: area))
                                }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(done ? "Done today" : "Not done")
                    .accessibilityHint(done ? "" : "Mark done today")
                }
            } header: {
                let doneCount = list.filter { item in
                    (habits.streaks[item.id]?.doneToday ?? Summaries.isLoggedToday(item, store.logs, now: Date(), calendar: .current)) || logging.contains(item.id)
                }.count
                HStack(alignment: .firstTextBaseline) {
                    SectionHeader(title: "Habits today")
                    if let line = HabitDayProgress.line(done: doneCount, total: list.count) {
                        Text(line).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

/// Seven small dots, oldest to today: filled on days the habit was logged.
struct HabitWeekDots: View {
    let days: [HabitWeek.Day]
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                Circle()
                    .fill(d.done ? color : DS.Palette.secondary.opacity(0.25))
                    .frame(width: i == days.count - 1 ? 7 : 6, height: i == days.count - 1 ? 7 : 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Done " + HabitWeek.spoken(days))
    }
}

/// Focus timer: pick an area and a length, then a calm countdown. Logs minutes to the area.
struct FocusSheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(FocusStore.self) private var focus
    @Environment(\.dismiss) private var dismiss
    @State private var areaId: UUID?
    @State private var minutes = 25
    @State private var starting = false
    @State private var startFailed = false
    @State private var ending = false
    private let lengths = [15, 25, 45, 60]

    var body: some View {
        NavigationStack {
            VStack(spacing: DS.Space.l) {
                if let s = focus.active {
                    Spacer()
                    let area = store.area(named: s.areaName)
                    VStack(spacing: DS.Space.sm) {
                        DSIconBadge(symbol: area?.symbol ?? "timer", color: DS.Palette.area(for: area), size: .large)
                        Text(s.areaName).font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
                        Text(timerInterval: Date()...max(Date(), s.endsAt), countsDown: true)
                            .font(DS.Typo.hero)
                            .multilineTextAlignment(.center)
                            .accessibilityLabel("Time left")
                    }
                    Spacer()
                    Button("End session") {
                        guard !ending else { return }   // one tap, one end
                        ending = true
                        Task { await focus.end(store: store); DS.Haptics.success(); ending = false }
                    }
                    .buttonStyle(.dsPrimary)
                    .dsLoading(ending)
                    .disabled(ending)
                } else {
                    Picker("Area", selection: $areaId) {
                        ForEach(store.visibleAreas) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    .pickerStyle(.menu)
                    Picker("Length", selection: $minutes) {
                        ForEach(lengths, id: \.self) { Text("\($0) min").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if !focus.totals.isEmpty {
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            Text("Last 7 days").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            ForEach(focus.totals, id: \.self) { t in
                                let area = store.area(named: t.area)
                                HStack(spacing: DS.Space.sm) {
                                    DSIconBadge(symbol: area?.symbol ?? "timer", color: DS.Palette.area(for: area), size: .small)
                                    Text(t.area).dsLineLimit(2)
                                    Spacer(minLength: DS.Space.s)
                                    Text(hours(t.minutes)).foregroundStyle(DS.Palette.secondary).monospacedDigit()
                                }
                                .font(DS.Typo.body)
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .dsCard()
                    }
                    Spacer()
                    if startFailed, let e = store.lastError {
                        DSErrorState(title: "Couldn't start", message: e, compact: true)
                    }
                    Button("Start") {
                        guard let area = store.area(areaId) else { return }
                        starting = true   // one tap, one session
                        Task {
                            await focus.start(area: area, minutes: minutes, store: store)
                            startFailed = focus.active == nil
                            starting = false
                        }
                    }
                    .buttonStyle(.dsPrimary(DS.Palette.area(for: store.area(areaId))))
                    .dsLoading(starting)
                    .disabled(store.area(areaId) == nil || starting)
                }
            }
            .padding(DS.Space.m)
            .dsScreen()
            .navigationTitle("Focus")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { if areaId == nil { areaId = store.homeAreas.first?.id ?? store.visibleAreas.first?.id } }
        }
        .presentationDetents([.medium, .large])
    }

    private func hours(_ m: Int) -> String { m >= 60 ? (m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min") : "\(m) min" }
}

/// One next action plus two alternates, from your calendar gaps, energy and what's due.
struct NextActionSheet: View {
    @Environment(LifeStore.self) private var store
    @Environment(FocusStore.self) private var focus
    @Environment(CalendarService.self) private var calendar
    @Environment(CloudSync.self) private var cloud
    @Environment(\.dismiss) private var dismiss
    @State private var result: NextAction?
    @State private var error: String?
    @State private var acting = false

    var body: some View {
        NavigationStack {
            List {
                if let r = result {
                    Section {
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            if let area = r.action.area.flatMap(store.area(named:)) {
                                HStack(spacing: DS.Space.s) {
                                    DSIconBadge(symbol: area.symbol, color: DS.Palette.area(for: area), size: .small)
                                    Text(area.name).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                                }
                            }
                            Text(r.action.title).font(DS.Typo.title)
                            Text(r.why).font(DS.Typo.body).foregroundStyle(DS.Palette.secondary)
                        }
                        .padding(.vertical, DS.Space.s)
                        .accessibilityElement(children: .combine)
                        actions(for: r.action)
                    }
                    .listRowBackground(DS.Palette.surface)
                    if !r.alternates.isEmpty {
                        Section {
                            ForEach(r.alternates, id: \.self) { o in
                                let area = o.area.flatMap(store.area(named:))
                                HStack(spacing: DS.Space.sm) {
                                    DSIconBadge(symbol: area?.symbol ?? "arrow.right", color: DS.Palette.area(for: area))
                                    ListRow(title: o.title, subtitle: o.area) {
                                        if let m = o.minutes { DSChip("\(m) min") }
                                    }
                                }
                            }
                        } header: { SectionHeader(title: "Or") }
                        .listRowBackground(DS.Palette.surface)
                    }
                } else if let error {
                    Section {
                        DSErrorState(title: "Couldn't suggest a next step", message: error) { self.error = nil; await load() }
                    }
                    .listRowBackground(DS.Palette.surface)
                } else {
                    Section { DSSkeleton(lines: 3, showsHero: true).padding(.vertical, DS.Space.s) }.listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("What now?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await load() }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func actions(for o: NextAction.Option) -> some View {
        // No second timer while one runs (the running one would be left open on the server).
        if focus.active == nil, let minutes = o.minutes, let area = o.area.flatMap(store.area(named:)) ?? o.itemId.flatMap({ id in store.items.first { $0.id == id } }).flatMap({ store.area($0.areaId) }) {
            Button("Start \(minutes) min focus", systemImage: "timer") {
                guard !acting else { return }
                acting = true
                Task { await focus.start(area: area, minutes: minutes, store: store); dismiss() }
            }
            .buttonStyle(.dsPrimary(DS.Palette.area(for: area)))
            .disabled(acting)
        }
        if let id = o.itemId, let item = store.items.first(where: { $0.id == id }) {
            Button("Mark done", systemImage: "checkmark") {
                guard !acting else { return }
                acting = true
                Task { await store.setDone(item, true); DS.Haptics.success(); dismiss() }
            }
            .buttonStyle(.dsSecondary(DS.Palette.positive))
            .disabled(acting)
        }
    }

    private func load() async {
        guard let client = cloud.supabase else { error = "Sign in first."; return }
        var params: [String: JSONValue] = [:]
        if store.isEnabled(.calendar), calendar.authorized { params["device_context"] = .string(Timeline.context(events: calendar.today)) }
        do {
            result = try await AgentClient(supabase: client).task("next_action", params: params, as: NextAction.self).result
        } catch {
            self.error = ChatStore.friendly(error)
        }
    }
}
