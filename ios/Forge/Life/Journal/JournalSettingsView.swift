import SwiftUI

/// Settings → Journal: write the entry automatically every night, the time, and the summary notification.
/// Saved to your account (`user_settings.features.journal_auto`), then the notifications and the background
/// request are rescheduled (LifeRootView does that whenever user_settings changes).
struct JournalSettingsView: View {
    @Environment(LifeStore.self) private var store

    private var auto: NightlyJournalSettings { NightlyJournalSettings(settings: store.settings) }

    var body: some View {
        Form {
            SignInNotice()
            Section {
                Toggle("Write automatically every night", isOn: Binding(
                    get: { store.isEnabled(.journal) && auto.autoWrite },
                    set: { on in save { $0.autoWrite = on } }))
                DatePicker("Time", selection: Binding(
                    get: { TimeOfDay.date(from: String(format: "%02d:%02d", auto.minutes / 60, auto.minutes % 60)) },
                    set: { d in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                        save { $0.minutes = (c.hour ?? 22) * 60 + (c.minute ?? 30) }
                    }), displayedComponents: .hourAndMinute)
                Toggle("Send a summary notification", isOn: Binding(
                    get: { store.isEnabled(.journal) && auto.notify },
                    set: { on in
                        Task { if on { await NotificationScheduler.shared.requestPermission() } }
                        save { $0.notify = on }
                    }))
            } footer: {
                Text("The notification arrives at this time. iOS decides when Forge can run in the background, so the entry is written close to this time when your phone allows it, otherwise the next time you open Forge. Your own edits are never replaced.")
            }
            .listRowBackground(DS.Palette.surface)
            .disabled(store.settings == nil)

            if store.settings != nil && store.settings?.notificationsEnabled != true && auto.notify {
                Section {
                    Text("Notifications are off. Turn them on in Settings → Reminders and notifications.")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Journal")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Changes one field and saves it. Turning something on also switches the Daily journal feature on,
    /// since the nightly entry lives there.
    private func save(_ change: (inout NightlyJournalSettings) -> Void) {
        guard let s = store.settings else { return }
        var next = auto
        change(&next)
        var features = s.features.setting(NightlyJournalSettings.featureKey, next.json)
        if next.autoWrite || next.notify { features = features.setting(Feature.journal.rawValue, .bool(true)) }
        Task {
            await store.updateSettings(["features": features])
            await BriefingService.schedule(settings: store.settings)   // new time / switches take effect now
        }
    }

    /// "Every night at 10:30 PM" / "Off" for the Settings row.
    static func detail(_ settings: UserSettings?) -> String {
        let a = NightlyJournalSettings(settings: settings)
        guard NightlyJournal.journalOn(settings), a.autoWrite else { return "Off" }
        let d = TimeOfDay.date(from: String(format: "%02d:%02d", a.minutes / 60, a.minutes % 60))
        return "Every night at " + d.formatted(date: .omitted, time: .shortened)
    }
}
