import SwiftUI

// Lawn Bros → Leads / Jobs / Customers: a "Recent" row of the last people you opened, quoted or booked (one tap back
// to them), and while searching, matches from every list at once (name, address or phone). Logic: LawnBrosRecents.

struct LBRecentSection: View {
    let query: String
    let open: (LBSheet) -> Void
    @MainActor private var recents: LBRecents { LBRecents.shared }
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            recentRow
        } else {
            matches
        }
    }

    /// The sheet for an entry, if it still exists.
    @MainActor private func sheet(_ e: LBRecentEntry) -> LBSheet? {
        switch e.kind {
        case .job: return lb.job(e.key) == nil ? nil : .job(e.key)
        case .quote: return lb.quote(e.key) == nil ? nil : .quote(e.key)
        case .nextdoor: return lb.lead(e.key) == nil ? nil : .nextdoor(e.key)
        case .customer: return lb.customer(e.key) == nil ? nil : .customer(e.key)
        }
    }

    @ViewBuilder private var recentRow: some View {
        let row = recents.row.filter { sheet($0) != nil }
        if !row.isEmpty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.s) {
                        ForEach(row) { e in
                            Button { if let s = sheet(e) { open(s) } } label: {
                                Label(LawnBrosLogic.firstName(e.name).nilIfEmpty ?? e.name, systemImage: e.kind.symbol)
                                    .font(DS.Typo.caption.weight(.semibold))
                                    .lineLimit(1)
                                    .padding(.horizontal, DS.Space.m)
                                    .frame(minHeight: DS.Layout.minTouch)
                                    .background(DS.Palette.raised, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open \(e.name)")
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: DS.Space.xs, leading: DS.Space.m, bottom: DS.Space.xs, trailing: DS.Space.m))
            } header: { SectionHeader(title: "Recent") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    /// Everyone who matches, across leads, jobs and customers (at most 8).
    @ViewBuilder private var matches: some View {
        let q = query
        let flags = LBLocalLeads.shared
        let web = lb.quotes.filter { !flags.isTest($0) && LBRecency.matches(q, name: $0.name, address: $0.address, phone: $0.phone) }
        let nd = lb.leads.filter { !flags.isTest($0) && LBRecency.matches(q, name: $0.author, address: $0.location, phone: $0.phone) }
        let people = lb.customers.filter { LBRecency.matches(q, name: $0.name, address: $0.address, phone: $0.phone) }
        let total = web.count + nd.count + people.count
        if total > 0 {
            Section {
                ForEach(Array(people.prefix(4))) { c in
                    Button { open(.customer(c.key)) } label: {
                        ListRow(title: c.name.nilIfEmpty ?? LawnBrosLogic.formatPhone(c.phone), subtitle: ["Customer", LawnBrosLogic.shortAddress(c.address)].filter { !$0.isEmpty }.joined(separator: " · "), symbol: "person")
                    }
                    .buttonStyle(.plain)
                }
                ForEach(Array(web.prefix(2))) { lead in
                    Button { open(.quote(lead.id)) } label: {
                        ListRow(title: lead.name.nilIfEmpty ?? "(no name)", subtitle: ["Website lead", LawnBrosLogic.shortAddress(lead.address)].filter { !$0.isEmpty }.joined(separator: " · "), symbol: "globe")
                    }
                    .buttonStyle(.plain)
                }
                ForEach(Array(nd.prefix(2))) { l in
                    Button { open(.nextdoor(l.key)) } label: {
                        ListRow(title: l.author.nilIfEmpty ?? "Neighbor", subtitle: ["Nextdoor lead", l.location].filter { !$0.isEmpty }.joined(separator: " · "), symbol: "house")
                    }
                    .buttonStyle(.plain)
                }
            } header: { SectionHeader(title: "People matching") }
            .listRowBackground(DS.Palette.surface)
        }
    }
}
