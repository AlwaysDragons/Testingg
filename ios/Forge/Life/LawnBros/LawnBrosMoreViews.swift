import SwiftUI
import UIKit

// The rest of the web admin as native screens: website reviews, crew availability, bulk lead
// clean-up, the open-leads list a lead alert opens, the season goal and the 14-day day grid.
// Reviews, availability and clean-up open from the section's ⋯ menu; the goal lives on Money.

/// A day in a 7-column grid: weekday, date, then one small line under it.
struct LBDayCell<Bottom: View>: View {
    let day: String
    var selected = false
    var accent: Color = DS.Palette.accent
    @ViewBuilder var bottom: Bottom

    var body: some View {
        let d = LawnBrosLogic.date(fromDay: day)
        VStack(spacing: 2) {
            Text(d?.formatted(.dateTime.weekday(.abbreviated)) ?? "").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            Text(d?.formatted(.dateTime.day()) ?? day).font(DS.Typo.body).monospacedDigit()
            bottom
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, minHeight: 56)
        .padding(.vertical, DS.Space.xs)
        .background(selected ? accent.opacity(0.18) : DS.Palette.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        .contentShape(Rectangle())
    }
}

private let lbWeekColumns = Array(repeating: GridItem(.flexible(), spacing: DS.Space.xs), count: 7)

// MARK: - Jobs: 14-day strip

/// The next 14 days with their job counts. Tap a day to see only its jobs; tap again to clear.
struct LBDayStrip: View {
    let jobs: [LBJob]
    let today: String
    let accent: Color
    @Binding var selected: String?

    var body: some View {
        LazyVGrid(columns: lbWeekColumns, spacing: DS.Space.xs) {
            ForEach(LawnBrosLogic.dayStrip(jobs, today: today)) { d in
                Button {
                    withAnimation(DS.Motion.quick) { selected = selected == d.day ? nil : d.day }
                } label: {
                    LBDayCell(day: d.day, selected: selected == d.day, accent: accent) {
                        Text(d.jobs > 0 ? "\(d.jobs)" : " ").font(DS.Typo.caption).foregroundStyle(accent).monospacedDigit()
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(LawnBrosLogic.dayLabel(d.day) + ", \(d.jobs) job\(d.jobs == 1 ? "" : "s")")
                .accessibilityAddTraits(selected == d.day ? .isSelected : [])
            }
        }
        .padding(.vertical, DS.Space.xs)
    }
}

// MARK: - Money: season goal

/// The season goal row on Money: earned + booked against the goal you set (nothing is assumed).
struct LBGoalSection: View {
    let year: String
    let season: LawnBrosLogic.Season
    let accent: Color
    @State private var editing = false
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        let goal = lb.goal(year)
        Section {
            Button { editing = true } label: {
                if let p = LawnBrosLogic.goalProgress(earned: season.earned, booked: season.booked, goal: goal) {
                    ListRow(title: "\(p.percent)% of \(LawnBrosLogic.money(goal))",
                            subtitle: LawnBrosLogic.money(season.earned) + " earned + " + LawnBrosLogic.money(season.booked) + " booked",
                            symbol: "target", accent: accent) {
                        ProgressRing(progress: p.earned + p.booked, accent: accent, lineWidth: 4, size: 28)
                    }
                } else {
                    ListRow(title: "Set a goal for \(year)", subtitle: "Earned and booked jobs count toward it", symbol: "target", accent: accent)
                }
            }
            .buttonStyle(.plain)
        } header: { SectionHeader(title: "Season goal") }
        .listRowBackground(DS.Palette.surface)
        .sheet(isPresented: $editing) { LBGoalSheet(year: year).tint(accent) }
    }
}

struct LBGoalSheet: View {
    let year: String
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Revenue goal ($)", text: $text).keyboardType(.decimalPad)
                } footer: { Text("Kept on this phone, like the web admin's goal.") }
                if lb.goal(year) > 0 {
                    Section { Button("Remove goal", role: .destructive) { lb.setGoal(year, 0); dismiss() } }
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Goal for \(year)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { lb.setGoal(year, LawnBrosLogic.amount(text)); dismiss() }
                        .disabled(LawnBrosLogic.amount(text) <= 0)
                }
            }
            .onAppear { let g = lb.goal(year); text = g > 0 ? String(Int(g.rounded())) : "" }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Reviews

/// Website reviews (they show on the homepage): count and average, ask a customer, add or edit.
struct LBReviewsSheet: View {
    let accent: Color
    @State private var editing: LBReview?
    @State private var copied = false
    @State private var deleting: LBReview?
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            let reviews = Array(lb.reviews.reversed())
            List {
                Section {
                    StatView(value: "\(reviews.count)", label: "Reviews on the website",
                             secondary: LawnBrosLogic.reviewAverage(reviews).map { String(format: "Average %.1f of 5", $0) })
                        .padding(.vertical, DS.Space.xs)
                }
                .listRowBackground(DS.Palette.surface)
                Section {
                    NavigationLink { LBReviewAskList(accent: accent) } label: {
                        ListRow(title: "Ask a customer", subtitle: "Opens Messages, you press send", symbol: "star", accent: accent)
                    }
                    Button { UIPasteboard.general.string = LBConst.reviewLink; copied = true; DS.Haptics.success() } label: {
                        ListRow(title: copied ? "Copied" : "Copy review link", symbol: "doc.on.doc", accent: accent)
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(DS.Palette.surface)
                Section {
                    if reviews.isEmpty { EmptyState(symbol: "star", title: "No reviews yet", message: "Add the ones customers leave so the website shows them.") }
                    ForEach(reviews) { r in
                        Button { editing = r } label: {
                            ListRow(title: r.name.nilIfEmpty ?? "Customer", subtitle: String(r.body.prefix(90)).nilIfEmpty, symbol: "star") {
                                RowValue(text: "\(r.rating) of 5")
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { DS.Haptics.warning(); deleting = r } }
                    }
                } header: { SectionHeader(title: "Reviews") }
                .listRowBackground(DS.Palette.surface)
            }
            .lbSheet("Reviews")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Add", systemImage: "plus") { editing = LBReview.new() }.accessibilityLabel("Add a review")
                }
            }
            .sheet(item: $editing) { LBReviewEditor(review: $0).tint(accent) }
            // A review shows on the website: ask before taking it down.
            .confirmationDialog("Delete this review?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { r in
                Button("Delete review", role: .destructive) {
                    deleting = nil
                    Task { await lb.deleteReview(r.id) }
                }
            } message: { r in Text("\(r.name.nilIfEmpty ?? "This customer")'s review comes off the website.") }
        }
    }
}

/// Customers with a phone and a finished job, latest first: tap to open Messages with the review text.
struct LBReviewAskList: View {
    let accent: Color
    @Environment(\.openURL) private var openURL
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        let list = LawnBrosLogic.reviewAskList(lb.customers)
        let template = LBConst.customerTemplates.first { $0.label == "Ask for a review" }?.text ?? ""
        List {
            Section {
                if list.isEmpty { EmptyState(symbol: "person", title: "Nobody to ask yet", message: "Customers with a phone and a finished job show up here.") }
                ForEach(list) { c in
                    Button {
                        let text = LawnBrosLogic.fill(template, first: LawnBrosLogic.firstName(c.name), service: (c.services.first ?? "yard work").lowercased())
                        if let url = LawnBrosLogic.smsURL(c.phone, body: text) { openURL(url) }
                    } label: {
                        ListRow(title: c.name.nilIfEmpty ?? LawnBrosLogic.formatPhone(c.phone), subtitle: "Last job " + LawnBrosLogic.dayLabel(c.last), symbol: "message", accent: accent)
                    }
                    .buttonStyle(.plain)
                }
            } footer: { Text("Texts go out from your phone. Nothing is sent until you press send.") }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Ask for a review")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Add or edit a review. Fields this form doesn't show are kept.
struct LBReviewEditor: View {
    let review: LBReview
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var area = ""
    @State private var rating = 5
    @State private var source = "Google"
    @State private var services = ""
    @State private var text = ""
    @State private var loaded = false
    @State private var confirmDelete = false
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    private var isNew: Bool { lb.review(review.id) == nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name).textContentType(.name)
                    TextField("Area, e.g. Ross Bridge", text: $area)
                    Picker("Rating", selection: $rating) { ForEach([5, 4, 3, 2, 1], id: \.self) { Text("\($0) of 5").tag($0) } }
                    Picker("Source", selection: $source) {
                        ForEach(LBReview.sources + (LBReview.sources.contains(source) ? [] : [source]), id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Services", text: $services)
                    TextField("Review", text: $text, axis: .vertical).lineLimit(3...10)
                } footer: { Text("Shows on the website homepage.") }
                if !isNew {
                    Section { Button("Delete review", role: .destructive) { confirmDelete = true } }
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle(isNew ? "Add a review" : "Edit review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Delete this review from the website?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { let id = review.id; dismiss(); Task { await lb.deleteReview(id) } }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                name = review.name; area = review.area; rating = review.rating
                source = review.source.nilIfEmpty ?? "Google"; services = review.services; text = review.body
            }
        }
    }

    private func save() {
        var r = review   // keeps every field this form doesn't show
        r.name = name.trimmingCharacters(in: .whitespaces)
        r.area = area.trimmingCharacters(in: .whitespaces)
        r.rating = rating
        r.source = source
        r.services = services.trimmingCharacters(in: .whitespaces)
        r.body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        dismiss()
        Task { await lb.saveReview(r) }
    }
}

// MARK: - Availability

/// My next 14 days (tap to switch Available → Maybe → Busy → Off) and the rest of the crew's week.
struct LBAvailabilitySheet: View {
    let accent: Color
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    static func symbol(_ status: String) -> String {
        switch status {
        case "available": return "checkmark.circle.fill"
        case "maybe": return "questionmark.circle"
        case "busy": return "minus.circle.fill"
        case "off": return "moon"
        default: return "circle.dashed"
        }
    }

    static func color(_ status: String) -> Color {
        switch status {
        case "available": return DS.Palette.positive
        case "maybe", "busy": return DS.Palette.warning
        default: return DS.Palette.secondary
        }
    }

    var body: some View {
        NavigationStack {
            let t = lb.today
            let days = (0..<14).map { LawnBrosLogic.addDays(t, $0) }
            List {
                Section {
                    LazyVGrid(columns: lbWeekColumns, spacing: DS.Space.xs) {
                        ForEach(days, id: \.self) { d in
                            let v = lb.data.availability(on: d, member: lb.me)
                            Button { Task { await lb.cycleAvailability(d) } } label: {
                                LBDayCell(day: d, accent: accent) {
                                    Image(systemName: Self.symbol(v)).font(DS.Typo.caption.weight(DS.symbolWeight)).foregroundStyle(Self.color(v))
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(LawnBrosLogic.dayLabel(d) + ": " + LBAvail.label(v))
                            .accessibilityHint("Switches to " + LBAvail.label(LBAvail.next(after: v)))
                        }
                    }
                    .padding(.vertical, DS.Space.xs)
                } header: { SectionHeader(title: "My availability · " + LBConst.teamName(lb.me)) } footer: {
                    Text("Tap a day to switch Available, Maybe, Busy, Off.")
                }
                .listRowBackground(DS.Palette.surface)

                Section {
                    ForEach(LBConst.team.filter { $0.id != lb.me }) { m in
                        let set = days.prefix(7).compactMap { d -> String? in
                            let v = lb.data.availability(on: d, member: m.id)
                            return v.isEmpty ? nil : (LawnBrosLogic.date(fromDay: d)?.formatted(.dateTime.weekday(.abbreviated)) ?? d) + " " + LBAvail.label(v).lowercased()
                        }
                        ListRow(title: m.label, subtitle: set.isEmpty ? "Nothing set" : set.joined(separator: " · "), symbol: "person")
                    }
                } header: { SectionHeader(title: "Team, next 7 days") }
                .listRowBackground(DS.Palette.surface)
            }
            .lbSheet("Availability")
        }
    }
}

// MARK: - Clean up leads (bulk delete)

/// Select website leads and delete them together (test or junk leads). Queued when offline.
struct LBCleanupLeadsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var confirm = false
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            let all = lb.quotes
            List(selection: $selected) {
                Section {
                    if all.isEmpty { EmptyState(symbol: "tray", title: "No website leads") }
                    ForEach(all) { q in LBWebLeadRow(quote: q).tag(q.id) }
                } header: {
                    SectionHeader(title: "\(selected.count) of \(all.count) selected",
                                  actionTitle: all.isEmpty ? nil : (selected.count == all.count ? "Clear" : "Select all")) {
                        selected = selected.count == all.count ? [] : Set(all.map(\.id))
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Clean up leads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Delete \(selected.count)", role: .destructive) { confirm = true }.disabled(selected.isEmpty)
                }
            }
            .confirmationDialog("Delete \(selected.count) lead\(selected.count == 1 ? "" : "s") from the Quotes sheet? You can restore them from the sheet's version history.",
                                isPresented: $confirm, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    let ids = Array(selected)
                    dismiss()
                    Task { await lb.deleteQuotes(ids) }
                }
            }
        }
    }
}

// MARK: - Open leads (from a lead alert with several new leads)

struct LBOpenLeadsSheet: View {
    let accent: Color
    @State private var open: LBSheet?
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if lb.openLeads.isEmpty && lb.newQuotes.isEmpty { EmptyState(symbol: "tray", title: "Nothing waiting", message: "New leads show up here.") }
                    ForEach(lb.prioritizedOpenLeads) { l in Button { open = .nextdoor(l.key) } label: { LBNextdoorRow(lead: l) }.buttonStyle(.plain) }
                    ForEach(lb.prioritizedNewQuotes) { q in Button { open = .quote(q.id) } label: { LBWebLeadRow(quote: q) }.buttonStyle(.plain) }
                }
                .listRowBackground(DS.Palette.surface)
            }
            .lbSheet("Waiting on you")
            .sheet(item: $open) { LBSheetView(sheet: $0, accent: accent).tint(accent) }
        }
    }
}
