import SwiftUI

/// "Season plan vs Reminders": Lawn Bros season tasks that already have a reminder for the same work,
/// often on a different day. For each pair you pick which date to keep (season plan, reminder or your
/// own) before anything changes. Applying links them (one record: the task then shows the reminder's
/// date and done state) and moves the reminder if needed. Extra copies are only deleted when you
/// turn that on and confirm the list.
struct SeasonPlanReviewView: View {
    @Environment(LifeStore.self) private var store
    @State private var choices: [String: Choice] = [:]
    @State private var custom: [String: Date] = [:]
    @State private var deleteExtras: Set<String> = []
    @State private var confirming: SeasonPlanMatcher.Proposal?
    @State private var busy = false
    @State private var refresh = 0
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    enum Choice: String, CaseIterable, Identifiable {
        case season = "Season plan", reminder = "Reminder", custom = "Other"
        var id: String { rawValue }
    }

    @MainActor private var proposals: [SeasonPlanMatcher.Proposal] {
        _ = refresh
        return SeasonPlanMatcher.proposals(tasks: DuplicateActions.seasonTasks(lb), reminders: store.reminders, items: store.items,
                                           lawnBrosAreaId: store.areas.first(where: LawnBrosView.handles)?.id,
                                           linked: DuplicateLinks.seasonLinks())
    }

    var body: some View {
        let list = proposals
        List {
            if list.isEmpty {
                Section {
                    EmptyState(symbol: "checkmark.circle", title: "Nothing to match",
                               message: lb.isSignedIn ? "Season plan tasks with a matching reminder show up here." : "Sign in to Lawn Bros to compare the season plan.")
                }
                .listRowBackground(DS.Palette.surface)
            } else {
                ForEach(list) { p in section(p) }
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Season plan vs Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete these copies?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible, presenting: confirming) { p in
            let n = p.extraReminders.count + p.extraItems.count
            Button(n == 1 ? "Link and delete 1 copy" : "Link and delete \(n) copies", role: .destructive) {
                apply(p, deleting: true)
            }
            Button("Link only, keep them") { apply(p, deleting: false) }
            Button("Cancel", role: .cancel) { confirming = nil }
        } message: { p in
            Text(extrasText(p))
        }
    }

    @ViewBuilder private func section(_ p: SeasonPlanMatcher.Proposal) -> some View {
        let choice = Binding(get: { choices[p.taskKey] ?? .reminder }, set: { choices[p.taskKey] = $0 })
        Section {
            ListRow(title: "Season plan", subtitle: p.taskDate.map(dayText) ?? "No date", symbol: "leaf")
            ListRow(title: p.reminder.title, subtitle: p.reminder.remindAt.map { "Reminder · " + ReminderDates.label($0) } ?? "Reminder, no date", symbol: "bell")
            Picker("Keep date", selection: choice) {
                ForEach(Choice.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            if choice.wrappedValue == .custom {
                DatePicker("Date", selection: Binding(get: { custom[p.taskKey] ?? p.reminder.remindAt ?? p.taskDate ?? Date() },
                                                      set: { custom[p.taskKey] = $0 }))
            }
            let extras = p.extraReminders.count + p.extraItems.count
            if extras > 0 {
                Toggle(isOn: Binding(get: { deleteExtras.contains(p.taskKey) },
                                     set: { if $0 { deleteExtras.insert(p.taskKey) } else { deleteExtras.remove(p.taskKey) } })) {
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text(extras == 1 ? "Also delete 1 other copy" : "Also delete \(extras) other copies").font(DS.Typo.body)
                        Text(extrasText(p)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                }
            }
            Button(applyTitle(p)) {
                if deleteExtras.contains(p.taskKey) && extras > 0 { confirming = p } else { apply(p, deleting: false) }
            }
            .disabled(busy)
        } header: { SectionHeader(title: p.taskTitle) } footer: {
            Text(p.datesDiffer ? "Different days. Pick the one to keep; the season plan then follows the reminder." : "Same day. Linking makes them one task.")
        }
        .listRowBackground(DS.Palette.surface)
    }

    private func dateChoice(_ p: SeasonPlanMatcher.Proposal) -> SeasonPlanMatcher.DateChoice {
        switch choices[p.taskKey] ?? .reminder {
        case .season: return .season
        case .reminder: return .reminder
        case .custom: return .custom(custom[p.taskKey] ?? p.reminder.remindAt ?? p.taskDate ?? Date())
        }
    }

    private func applyTitle(_ p: SeasonPlanMatcher.Proposal) -> String {
        let plan = SeasonPlanMatcher.plan(p, choice: dateChoice(p), deleteExtras: false)
        return plan.newRemindAt.map { "Link, move reminder to " + ReminderDates.label($0) } ?? "Link them"
    }

    private func dayText(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }

    private func extrasText(_ p: SeasonPlanMatcher.Proposal) -> String {
        let rs = p.extraReminders.map { "Reminder: " + $0.title + ($0.remindAt.map { " (" + ReminderDates.label($0) + ")" } ?? "") }
        let items = p.extraItems.map { "To-do: " + $0.title + ($0.dueDate.map { " (" + dayText($0) + ")" } ?? "") }
        return (rs + items).joined(separator: "\n")
    }

    @MainActor
    private func apply(_ p: SeasonPlanMatcher.Proposal, deleting: Bool) {
        confirming = nil
        let plan = SeasonPlanMatcher.plan(p, choice: dateChoice(p), deleteExtras: deleting)
        busy = true
        Task {
            DuplicateLinks.linkSeason(plan.reminderId, to: plan.taskKey)
            if let at = plan.newRemindAt, let r = store.reminders.first(where: { $0.id == plan.reminderId }) {
                await store.updateReminder(r, ["remind_at": .of(at)])
            }
            for id in plan.deleteReminderIds {
                if let r = store.reminders.first(where: { $0.id == id }) { await store.deleteReminder(r) }
            }
            for id in plan.deleteItemIds {
                if let i = store.items.first(where: { $0.id == id }) { await store.delete(i) }
            }
            await DuplicateActions.syncSeasonLinks(store: store)
            DS.Haptics.success()
            busy = false
            refresh += 1
        }
    }
}
