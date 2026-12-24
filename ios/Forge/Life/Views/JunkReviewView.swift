import SwiftUI

/// Settings → Data → Review junk (also in Lawn Bros' ⋯ menu): likely junk to-dos ("g", "test",
/// "asdf") and test leads. Nothing is picked to start with, and nothing is deleted until you pick
/// it and confirm. Deletes go through the existing delete paths (LifeStore and LawnBrosStore).
@MainActor
struct JunkReviewView: View {
    @Environment(LifeStore.self) private var store
    @Environment(AreaLock.self) private var areaLock
    @State private var pickedItems: Set<UUID> = []
    @State private var pickedLeads: Set<String> = []
    @State private var confirm = false

    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }
    @MainActor private var flags: LBLocalLeads { LBLocalLeads.shared }

    /// Junk items outside Face ID-locked areas.
    private var items: [Item] {
        JunkDetector.items(store.items).filter { item in store.area(item.areaId).map { areaLock.isOpen($0) } ?? true }
    }

    /// Test leads (marked, or text saying "test"), only while Lawn Bros is signed in and open.
    private var quotes: [LBQuote] {
        guard showLeads else { return [] }
        return lb.quotes.filter { flags.isTest($0) || (LBLeadLogic.looksLikeTest($0) && !flags.notTestIds.contains(LBLeadLogic.id(quote: $0))) }
    }

    private var leads: [LBNextdoorLead] {
        guard showLeads else { return [] }
        return lb.leads.filter { flags.isTest($0) || (LBLeadLogic.looksLikeTest($0) && !flags.notTestIds.contains(LBLeadLogic.id(lead: $0))) }
    }

    private var showLeads: Bool {
        guard lb.isSignedIn else { return false }
        return store.areas.first(where: LawnBrosView.handles).map { areaLock.isOpen($0) } ?? true
    }

    private var pickedCount: Int { pickedItems.count + pickedLeads.count }

    var body: some View {
        let items = self.items
        let quotes = self.quotes
        let leads = self.leads
        List {
            Section {
                if items.isEmpty {
                    Text("No junk to-dos found.").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary)
                }
                ForEach(items) { item in
                    pickRow(title: item.title.isEmpty ? "(no title)" : "\"\(item.title)\"",
                            subtitle: [store.area(item.areaId)?.name, item.isDone ? "done" : nil,
                                       "added " + item.createdAt.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 }.joined(separator: " · "),
                            picked: pickedItems.contains(item.id)) { toggle(&pickedItems, item.id) }
                }
            } header: { SectionHeader(title: "To-dos") } footer: {
                Text("Titles of one or two characters, or words like test and asdf.")
            }
            .listRowBackground(DS.Palette.surface)

            if !quotes.isEmpty || !leads.isEmpty {
                Section {
                    ForEach(quotes) { q in
                        let id = LBLeadLogic.id(quote: q)
                        pickRow(title: q.name.nilIfEmpty ?? "Website lead",
                                subtitle: ["Website", flags.isTest(q) ? "marked test" : "looks like a test"].joined(separator: " · "),
                                picked: pickedLeads.contains(id)) { toggle(&pickedLeads, id) }
                    }
                    ForEach(leads) { l in
                        let id = LBLeadLogic.id(lead: l)
                        pickRow(title: l.author.nilIfEmpty ?? "Nextdoor lead",
                                subtitle: ["Nextdoor", flags.isTest(l) ? "marked test" : "looks like a test", l.postId.isEmpty ? "can't be deleted from here" : nil]
                                    .compactMap { $0 }.joined(separator: " · "),
                                picked: pickedLeads.contains(id)) { if !l.postId.isEmpty { toggle(&pickedLeads, id) } }
                    }
                } header: { SectionHeader(title: "Lawn Bros test leads") } footer: {
                    Text("Deleting removes them from the Lawn Bros sheet. To keep one but stop counting it, mark it as a test instead.")
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Review junk")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Delete \(pickedCount)", role: .destructive) { confirm = true }.disabled(pickedCount == 0)
            }
        }
        .confirmationDialog("Delete \(pickedCount) picked item\(pickedCount == 1 ? "" : "s")? This can't be undone here.",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deletePicked(items: items, quotes: quotes, leads: leads) }
        }
    }

    private func pickRow(title: String, subtitle: String, picked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ListRow(title: title, subtitle: subtitle, symbol: picked ? "checkmark.circle.fill" : "circle",
                    accent: picked ? DS.Palette.critical : DS.Palette.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityHint(picked ? "Picked for deleting" : "Pick to delete")
    }

    private func toggle<T: Hashable>(_ set: inout Set<T>, _ id: T) {
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
    }

    /// Only what you picked and confirmed, through the stores' own delete functions.
    private func deletePicked(items: [Item], quotes: [LBQuote], leads: [LBNextdoorLead]) {
        let doomedItems = items.filter { pickedItems.contains($0.id) }
        let doomedQuotes = quotes.filter { pickedLeads.contains(LBLeadLogic.id(quote: $0)) }.map(\.id)
        let doomedLeads = leads.filter { pickedLeads.contains(LBLeadLogic.id(lead: $0)) }
        pickedItems = []
        pickedLeads = []
        Task {
            for item in doomedItems { await store.delete(item) }
            if !doomedQuotes.isEmpty { await lb.deleteQuotes(doomedQuotes) }
            for l in doomedLeads { await lb.deleteLead(l) }
            DS.Haptics.success()
        }
    }
}
