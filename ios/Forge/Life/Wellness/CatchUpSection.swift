import SwiftUI

/// "Catch up" on the People screen: friends you're seeing less than usual. Tap a row to text them
/// (opens Messages with a draft; you press send), swipe or long-press to log a hangout or snooze 7 days.
struct CatchUpSection: View {
    @Environment(AdminStore.self) private var admin
    @Environment(CloudSync.self) private var cloud
    @Environment(\.openURL) private var openURL
    private var nudges: SocialNudgeStore { SocialNudgeStore.shared }
    @State private var logging: LogTarget?

    var body: some View {
        Group {
            if !nudges.nudges.isEmpty {
                Section {
                    ForEach(nudges.nudges.prefix(5)) { n in
                        Button { text(n) } label: {
                            HStack(spacing: DS.Space.sm) {
                                DSIconBadge(symbol: "person.2", color: DS.Palette.area(.people))
                                ListRow(title: n.name, subtitle: n.line) {
                                    Image(systemName: "message").foregroundStyle(DS.Palette.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens Messages with a draft. Nothing is sent until you press send.")
                        .swipeActions(edge: .leading) {
                            Button("Log hangout", systemImage: "plus.bubble") { log(n) }.tint(DS.Palette.area(.people))
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Snooze 7 days", systemImage: "moon.zzz") { nudges.snooze(n) }
                        }
                        .contextMenu {
                            Button("Text \(n.name)", systemImage: "message") { text(n) }
                            Button("Log hangout", systemImage: "plus.bubble") { log(n) }
                            Button("Snooze 7 days", systemImage: "moon.zzz") { nudges.snooze(n) }
                        }
                    }
                } header: { SectionHeader(title: "Catch up") } footer: {
                    Text("Based on how often you usually hang out. Swipe to log or snooze.")
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .sheet(item: $logging) { target in
            QuickLogSheet(target: target) {
                Task { await admin.reload(); await nudges.reload(client: cloud.supabase, people: admin.people) }
            }
        }
    }

    private func text(_ n: SocialNudges.Nudge) {
        if let url = SocialNudges.messagesURL(phone: n.phone, body: n.draft) { openURL(url) }
    }

    private func log(_ n: SocialNudges.Nudge) {
        logging = LogTarget(person: n.personId.uuidString.lowercased(), title: n.name)
    }
}
