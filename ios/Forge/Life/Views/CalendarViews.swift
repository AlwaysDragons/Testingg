import EventKit
import SwiftUI

/// One row of the unified timeline: time on the left, an area badge, the title and one detail line
/// (both wrap to two lines so shift details and addresses aren't cut off), and a "Now" chip while it runs.
struct TimelineRow: View {
    @Environment(LifeStore.self) private var store
    let entry: TimelineEntry
    /// Time column grows with Dynamic Type so "12:30 PM" isn't truncated.
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 64

    var body: some View {
        HStack(alignment: .top, spacing: DS.Space.sm) {
            Text(entry.time.map { ReminderDates.clock($0) } ?? "All day")
                .font(DS.Typo.caption).monospacedDigit()
                .foregroundStyle(DS.Palette.secondary)
                .frame(width: timeWidth, alignment: .leading)
                .padding(.top, DS.Space.xs)
            switch entry.kind {
            case .event(let e):
                let isJob = LawnBrosLogic.jobId(fromEventId: e.id) != nil
                content(symbol: isJob ? DSArea.lawnBros.symbol : DSArea.calendar.symbol,
                        color: DS.Palette.area(isJob ? .lawnBros : .calendar),
                        title: e.title, detail: duration(e) ?? e.calendarTitle, isNow: isNow(e))
            case .item(let i):
                let area = store.area(i.areaId)
                content(symbol: area?.symbol ?? "circle", color: DS.Palette.area(for: area), title: i.title, detail: area?.name, isNow: false)
            case .reminder(let r):
                let area = store.area(r.areaId)
                content(symbol: "bell", color: area.map { DS.Palette.area(for: $0) } ?? DS.Palette.area(.tasks),
                        title: AreaPrefix.displayTitle(r.title, area: area), detail: area?.name, isNow: false)
            }
        }
        .padding(.vertical, DS.Space.xs)
        .accessibilityElement(children: .combine)   // time + content read as one row
    }

    private func content(symbol: String, color: Color, title: String, detail: String?, isNow: Bool) -> some View {
        HStack(alignment: .top, spacing: DS.Space.sm) {
            DSIconBadge(symbol: symbol, color: color, size: .small)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(title).font(DS.Typo.body).dsLineLimit(2)
                if let detail { Text(detail).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2) }
            }
            Spacer(minLength: DS.Space.s)
            if isNow { DSChip("Now", color: color) }
        }
    }

    private func isNow(_ e: CalEvent) -> Bool {
        !e.isAllDay && (e.start...max(e.start, e.end)).contains(Date())
    }

    private func duration(_ e: CalEvent) -> String? {
        guard !e.isAllDay else { return nil }
        let m = Int(e.end.timeIntervalSince(e.start) / 60)
        return m >= 60 ? "\(m / 60) h\(m % 60 == 0 ? "" : " \(m % 60) min") · \(e.calendarTitle)" : "\(m) min · \(e.calendarTitle)"
    }
}

/// "Plan my day": the AI drafts time blocks in your free slots; nothing is written until you approve.
struct PlanDaySheet: View {
    @Environment(CalendarService.self) private var calendar
    @Environment(CloudSync.self) private var cloud
    @Environment(\.dismiss) private var dismiss
    @State private var plan: TimeBlockPlan?
    @State private var selected: Set<TimeBlockPlan.Block> = []
    @State private var loading = false
    @State private var error: String?
    @State private var addError: String?
    @State private var editing: TimeBlockPlan.Block?
    /// Set once Add is tapped, so a quick second tap can't write the blocks twice.
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    // Skeleton blocks while the assistant drafts, instead of a spinner on a blank sheet.
                    Section {
                        ForEach(0..<3, id: \.self) { _ in DSSkeleton(lines: 1).padding(.vertical, DS.Space.xs) }
                    } footer: { Text("Drafting your day around your calendar.") }
                    .listRowBackground(DS.Palette.surface)
                } else if let plan {
                    if let note = plan.note { Section { Text(note).font(DS.Typo.body) }.listRowBackground(DS.Palette.surface) }
                    if plan.blocks.isEmpty {
                        Section {
                            DSEmptyState(symbol: "calendar", title: "Nothing to plan", message: "No free slots or open tasks to block out today.",
                                         color: DS.Palette.area(.calendar), actionTitle: "Done") { dismiss() }
                        }
                        .listRowBackground(DS.Palette.surface)
                    } else {
                        Section {
                            ForEach(plan.blocks, id: \.self) { b in
                                Button {
                                    if selected.contains(b) { selected.remove(b) } else { selected.insert(b) }
                                } label: {
                                    ListRow(title: b.title, subtitle: range(b), symbol: selected.contains(b) ? "checkmark.circle.fill" : "circle",
                                            accent: selected.contains(b) ? DS.Palette.area(.calendar) : DS.Palette.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected.contains(b) ? .isSelected : [])
                                .accessibilityHint(selected.contains(b) ? "Leaves it off your calendar" : "Adds it to your calendar")
                                .swipeActions { Button("Edit", systemImage: "pencil") { editing = b }.tint(DS.Palette.accent) }
                                .contextMenu { Button("Edit", systemImage: "pencil") { editing = b } }
                            }
                        } footer: { Text("Choose the blocks to add to your calendar. Swipe or long-press to change one.") }
                        .listRowBackground(DS.Palette.surface)
                    }
                    if let addError {
                        Section { Text(addError).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical) }.listRowBackground(DS.Palette.surface)
                    }
                } else if let error {
                    Section {
                        DSErrorState(title: "Couldn't draft your day", message: error) { self.error = nil; await draft() }
                    }
                    .listRowBackground(DS.Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Plan my day")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editing) { b in
                BlockEditor(block: b) { updated in
                    guard var p = plan, let i = p.blocks.firstIndex(of: b) else { return }
                    p.blocks[i] = updated
                    plan = p
                    if selected.remove(b) != nil { selected.insert(updated) }
                }
            }
            // Solid bottom dock: the list never shows through behind the button.
            .dsBottomDock(isPresented: !(plan?.blocks.isEmpty ?? true)) {
                if let plan, !plan.blocks.isEmpty {
                    Button("Add \(selected.count) to calendar") {
                        guard !adding else { return }
                        adding = true
                        // Stay open with a reason when nothing was written (no access, read-only calendar).
                        guard calendar.add(blocks: plan.blocks.filter(selected.contains)) > 0 else {
                            addError = calendar.lastError ?? "Couldn't add to your calendar. Check Calendar access in Settings."
                            adding = false
                            DS.Haptics.warning()
                            return
                        }
                        DS.Haptics.success()
                        dismiss()
                    }
                    .buttonStyle(.dsPrimary(DS.Palette.area(.calendar)))
                    .disabled(selected.isEmpty || adding)
                    .padding(.horizontal, DS.Space.m)
                    .padding(.bottom, DS.Space.s)
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { await draft() }
        }
    }

    private func draft() async {
        guard let client = cloud.supabase else { error = "Sign in first."; return }
        loading = true
        defer { loading = false }
        do {
            let r = try await AgentClient(supabase: client)
                .task("plan_day", params: ["device_context": .string(Timeline.context(events: calendar.today + LawnBrosToday.events(areas: [])))], as: TimeBlockPlan.self)   // plans around Lawn Bros jobs too
            plan = r.result
            selected = Set(r.result.blocks)
        } catch {
            self.error = ChatStore.friendly(error)
        }
    }

    private func range(_ b: TimeBlockPlan.Block) -> String {
        guard let s = LifeCoding.parse(b.start), let e = LifeCoding.parse(b.end) else { return "" }
        return "\(ReminderDates.clock(s)) – \(ReminderDates.clock(e))"
    }
}

/// Settings → Calendar: access, which calendars show on Today, where planned blocks go.
struct CalendarSettingsView: View {
    @Environment(CalendarService.self) private var calendar

    var body: some View {
        Form {
            if !calendar.authorized {
                Section {
                    // Once access was turned off, iOS won't ask again: the button opens Settings instead.
                    let denied = SystemAccess.isDenied(.event)
                    DSEmptyState(symbol: "calendar", title: denied ? "Calendar access is off" : "Calendar isn't connected",
                                 message: denied ? "Turn on Full Access for Forge in Settings → Privacy → Calendars." : nil,
                                 color: DS.Palette.area(.calendar),
                                 actionTitle: denied ? "Open Settings" : "Connect Calendar") {
                        if denied { SystemAccess.openSettings() } else { Task { await calendar.requestAccess() } }
                    }
                } footer: { Text("Events stay on this device; only a short summary of today is sent to the assistant when you ask it to plan.") }
                .listRowBackground(DS.Palette.surface)
            } else {
                Section("Show on Today") {
                    ForEach(calendar.calendars, id: \.calendarIdentifier) { c in
                        Toggle(c.title, isOn: Binding(get: { calendar.isShown(c) }, set: { calendar.setShown(c, $0) }))
                    }
                }
                .listRowBackground(DS.Palette.surface)
                Section {
                    Picker("Planned blocks go to", selection: Binding(get: { calendar.blockCalendarId ?? "" }, set: { calendar.blockCalendarId = $0.isEmpty ? nil : $0 })) {
                        Text("Default calendar").tag("")
                        ForEach(calendar.writableCalendars, id: \.calendarIdentifier) { Text($0.title).tag($0.calendarIdentifier) }
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Calendar")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension TimeBlockPlan.Block: Identifiable {
    var id: String { "\(start)|\(end)|\(title)" }
}

/// Change a proposed block before it goes on the calendar: title, start and end.
struct BlockEditor: View {
    @Environment(\.dismiss) private var dismiss
    let block: TimeBlockPlan.Block
    var save: (TimeBlockPlan.Block) -> Void
    @State private var title = ""
    @State private var start = Date()
    @State private var end = Date()

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title, prompt: Text.dsPrompt("Title"))
                DatePicker("Starts", selection: $start, displayedComponents: .hourAndMinute)
                DatePicker("Ends", selection: $end, in: start..., displayedComponents: .hourAndMinute)
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Edit block")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var b = block
                        b.title = title.trimmingCharacters(in: .whitespaces)
                        b.start = LifeCoding.string(start)
                        b.end = LifeCoding.string(end)
                        save(b)
                        DS.Haptics.success()
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || end <= start)
                }
            }
            .onAppear {
                title = block.title
                start = LifeCoding.parse(block.start) ?? Date()
                end = LifeCoding.parse(block.end) ?? start.addingTimeInterval(1800)
            }
        }
        .presentationDetents([.medium])
    }
}
