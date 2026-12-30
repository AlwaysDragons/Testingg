import SwiftUI
import UIKit

/// Send a quote: pick who it's for, tap services, adjust prices, then text it from your phone.
/// Texting marks a website lead Quoted (price in its notes), or saves a new lead marked Quoted.
struct LBQuoteBuilder: View {
    @State var customer: LBQuoteCustomer?
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var lines: [LBQuoteLine] = []
    @State private var message = ""
    @State private var edited = false
    @State private var search = ""
    @State private var manualName = ""
    @State private var manualPhone = ""
    @State private var manualAddress = ""
    @State private var booking: LBJob?
    @State private var showCustom = false
    @State private var customName = ""
    @State private var customPrice = ""
    @State private var recorded = false
    @State private var started = false
    /// Offer a visit date in the text (and book that day with "Book it").
    @State private var includeDate = false
    @State private var includeTime = false
    @State private var visitDate = LBQuoteBuilder.defaultVisit()
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    /// From "Use this quote" (AI quote from photos): the lines and the AI's message instead of the defaults.
    let prefill: LBQuotePrefill?

    init(customer: LBQuoteCustomer?, accent: Color, prefill: LBQuotePrefill? = nil) {
        _customer = State(initialValue: customer)
        self.accent = accent
        self.prefill = prefill
    }

    var body: some View {
        NavigationStack {
            List {
                if let c = customer { builder(c) } else { picker }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Send a quote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear {
                guard !started else { return }
                started = true
                if let c = customer { pick(c) }
                if let p = prefill, customer != nil {
                    if !p.lines.isEmpty { lines = p.lines }
                    if !p.message.isEmpty {
                        message = p.message
                        edited = true
                    }
                }
            }
            .onChange(of: lines) { _, _ in regenerate() }
            .onChange(of: includeDate) { _, _ in regenerate() }
            .onChange(of: includeTime) { _, _ in regenerate() }
            .onChange(of: visitDate) { _, _ in regenerate() }
            .sheet(item: $booking) { j in
                // Booking a website lead's quote marks the lead Won, like booking from the lead itself.
                LBJobEditor(job: j, isNew: true, onSaved: bookedLeadAction()).tint(accent)
            }
            .alert("Custom item", isPresented: $showCustom) {
                TextField("Service", text: $customName)
                TextField("Price ($)", text: $customPrice).keyboardType(.decimalPad)
                Button("Add") {
                    let n = customName.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { lines.append(LBQuoteLine(name: n, price: LawnBrosLogic.amount(customPrice))) }
                    customName = ""; customPrice = ""
                }
                Button("Cancel", role: .cancel) { customName = ""; customPrice = "" }
            }
        }
    }

    private func pick(_ c: LBQuoteCustomer) {
        customer = c
        lines = LawnBrosLogic.autoLines(for: c.services)
        edited = false
        message = composed(c)
    }

    /// The quote text with the offered visit, if any.
    private func composed(_ c: LBQuoteCustomer) -> String {
        LawnBrosLogic.quoteMessage(c, lines: lines, date: includeDate ? visitDate : nil, withTime: includeTime)
    }

    /// Rewrites the text after a change, unless you've edited it by hand.
    private func regenerate() {
        if !edited, let c = customer { message = composed(c) }
    }

    /// Tomorrow at 10 AM.
    nonisolated static func defaultVisit(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    // MARK: Step 1: who

    @ViewBuilder private var picker: some View {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        // Newest first (latest request or your last touch here), so the lead you're quoting is at the top.
        let recents = LBRecents.shared
        let matching = lb.quotes.filter { l in LBRecency.matches(q, name: l.name, address: l.address, phone: l.phone, extra: [l.services]) }
        let leads = LBRecency.newestFirst(matching) { LBRecency.activity($0, touched: recents.touched(.quote, $0.id)) }.prefix(q.isEmpty ? 8 : 30)
        let custs = q.isEmpty ? [] : Array(lb.customers.filter { LBRecency.matches(q, name: $0.name, address: $0.address, phone: $0.phone) }.prefix(8))
        Section {
            TextField("Search leads and customers", text: $search)
        } header: { SectionHeader(title: "Who's this quote for?", prominent: true) }
        .listRowBackground(DS.Palette.surface)
        Section {
            if leads.isEmpty && custs.isEmpty { Text("No matches.").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary) }
            ForEach(Array(leads)) { l in
                Button { pick(LBQuoteCustomer(name: l.name, phone: l.phone, address: l.address, services: l.services, leadId: l.id)) } label: { LBWebLeadRow(quote: l) }
                    .buttonStyle(.plain)
            }
            ForEach(custs) { c in
                Button { pick(LBQuoteCustomer(name: c.name, phone: c.phone, address: c.address, services: c.services.joined(separator: " "))) } label: {
                    ListRow(title: c.name, subtitle: LawnBrosLogic.shortAddress(c.address).nilIfEmpty, symbol: "person")
                }
                .buttonStyle(.plain)
            }
        } header: { SectionHeader(title: q.isEmpty ? "Recent leads" : "Matches") }
        .listRowBackground(DS.Palette.surface)
        Section {
            TextField("Name", text: $manualName).textContentType(.name)
            TextField("Phone", text: $manualPhone).keyboardType(.phonePad)
            TextField("Address", text: $manualAddress)
            Button("Continue") {
                pick(LBQuoteCustomer(name: manualName.trimmingCharacters(in: .whitespaces), phone: LawnBrosLogic.formatPhone(manualPhone), address: manualAddress))
            }
            .disabled(manualName.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: { SectionHeader(title: "Or type it in") }
        .listRowBackground(DS.Palette.surface)
    }

    // MARK: Step 2: services and message

    @ViewBuilder private func builder(_ c: LBQuoteCustomer) -> some View {
        Section {
            ListRow(title: c.name.nilIfEmpty ?? "Customer",
                    subtitle: [LawnBrosLogic.formatPhone(c.phone), c.address].filter { !$0.isEmpty }.joined(separator: " · ").nilIfEmpty ?? "No contact info",
                    symbol: "person")
            Button("Change") { customer = nil; lines = []; recorded = false }
        }
        .listRowBackground(DS.Palette.surface)

        Section {
            ForEach(LBConst.catalog) { g in
                DisclosureGroup(g.name) {
                    ForEach(g.items, id: \.name) { it in
                        Button {
                            lines.append(LBQuoteLine(name: it.name, price: it.price, per: it.per, unit: it.unit))
                            DS.Haptics.tap()
                        } label: {
                            ListRow(title: it.name, symbol: "plus.circle", accent: DS.Palette.accent) {
                                RowValue(text: LawnBrosLogic.quoteMoney(it.price) + it.per)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .font(DS.Typo.body)
            }
            Button("Custom item") { showCustom = true }
        } header: { SectionHeader(title: "Services") }
        .listRowBackground(DS.Palette.surface)

        Section {
            if lines.isEmpty { Text("Add services above.").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary) }
            ForEach($lines) { $line in
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(line.name + (line.per.isEmpty ? "" : " " + line.per)).font(DS.Typo.body)
                    HStack(spacing: DS.Space.m) {
                        if !line.unit.isEmpty {
                            TextField("Qty", value: $line.qty, format: .number).keyboardType(.decimalPad).frame(maxWidth: 64)
                            Text(line.unit).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                        Spacer()
                        Text("$").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        TextField("Price", value: $line.price, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 88)
                    }
                }
                .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { lines.removeAll { $0.id == line.id } } }
            }
            if !lines.isEmpty {
                ListRow(title: "Total") { RowValue(text: LawnBrosLogic.quoteTotalText(lines), color: DS.Palette.primary) }
            }
        } header: { SectionHeader(title: "Quote") } footer: { if !lines.isEmpty { Text("Swipe a line to remove it.") } }
        .listRowBackground(DS.Palette.surface)

        if !lines.isEmpty {
            Section {
                Toggle("Include a date", isOn: $includeDate.animation(DS.Motion.quick))
                if includeDate {
                    DatePicker("Visit", selection: $visitDate, displayedComponents: includeTime ? [.date, .hourAndMinute] : [.date])
                    Toggle("Include a time", isOn: $includeTime)
                }
                TextField("Message", text: Binding(get: { message }, set: { message = $0; edited = true }), axis: .vertical).lineLimit(6...16)
                if edited { Button("Reset message") { edited = false; message = composed(c) } }
                if !LawnBrosLogic.digits(c.phone).isEmpty {
                    Button {
                        if let u = LawnBrosLogic.smsURL(c.phone, body: message) { openURL(u) }
                        record(c)
                    } label: { Text("Text \(LawnBrosLogic.firstName(c.name))") }
                    .buttonStyle(PrimaryButtonStyle(accent: accent))
                    .listRowInsets(EdgeInsets(top: DS.Space.s, leading: DS.Space.m, bottom: DS.Space.s, trailing: DS.Space.m))
                }
                Button("Copy") { UIPasteboard.general.string = message }
                Button("Book it") {
                    let t = LawnBrosLogic.quoteTotals(lines)
                    let total = t.once + t.recurring.reduce(0) { $0 + $1.1 }
                    booking = LBJob.new(customer: c.name, phone: c.phone, address: c.address, service: LawnBrosLogic.matchService(lines.map(\.name).joined(separator: " ")),
                                        date: includeDate ? LawnBrosLogic.day(visitDate) : LawnBrosLogic.addDays(lb.today, 1),
                                        time: includeDate && includeTime ? LBQuoteBuilder.clock(visitDate) : "09:00",
                                        price: LawnBrosLogic.priceField(total),
                                        notes: lines.map { $0.name + ($0.unit.isEmpty ? "" : " ×\($0.qty.formatted())") }.joined(separator: ", "),
                                        assigned: [lb.who.nilIfEmpty ?? "raoul"])
                }
            } header: { SectionHeader(title: "Text message") } footer: {
                Text(c.leadId != nil ? "Texting opens Messages (you press send) and marks this lead Quoted with the price in its notes."
                     : c.nextdoorKey != nil ? "Texting opens Messages (you press send) and marks this Nextdoor lead Quoted."
                     : "Texting opens Messages (you press send) and saves this as a lead marked Quoted so you can follow up.")
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    /// After "Book it" is saved: the website lead this quote is for becomes Won (booked).
    private func bookedLeadAction() -> (() -> Void)? {
        if let key = customer?.nextdoorKey, customer?.leadId == nil {
            return {
                Task { @MainActor in
                    if let lead = LawnBrosStore.shared.lead(key), lead.status != "booked" {
                        await LawnBrosStore.shared.setLeadStatus(lead, "booked")
                    }
                }
            }
        }
        guard let id = customer?.leadId else { return nil }
        return {
            Task { @MainActor in
                if let lead = LawnBrosStore.shared.quote(id), lead.status != "booked" {
                    await LawnBrosStore.shared.updateQuote(lead, status: "booked")
                }
            }
        }
    }

    /// "14:30" for a job's time field.
    nonisolated static func clock(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 9, c.minute ?? 0)
    }

    /// After opening Messages: note the quote on the lead (once per quote).
    private func record(_ c: LBQuoteCustomer) {
        guard !recorded else { return }
        recorded = true
        let note = LawnBrosLogic.quoteNote(lines)
        let touch = LBRecency.quoteTouch(prefillKind: prefill?.recentKind, prefillKey: prefill?.recentKey, customer: c)
        LBRecents.shared.touch(touch.kind, key: touch.key, name: c.name)
        Task {
            if let id = c.leadId, let lead = lb.quote(id) {
                await lb.updateQuote(lead, status: "quoted", adminNotes: [lead.adminNotes, note].filter { !$0.isEmpty }.joined(separator: "\n"))
            } else if let key = c.nextdoorKey, let lead = lb.lead(key) {
                // A Nextdoor lead (AI quote from its photos): mark it Quoted, don't add a second lead for the same person.
                if lb.stage(lead) != .won { await lb.setStage(lead, .quoted) }
            } else {
                _ = await lb.addLead(name: c.name, phone: c.phone, address: c.address, services: lines.map(\.name).joined(separator: ", "),
                                     notes: "[Quote sent from admin] " + note, status: "quoted")
            }
        }
    }
}

/// What "Use this quote" hands the builder: lines at the AI's price and its drafted message (marked edited, so
/// changing a line doesn't overwrite it; "Reset message" goes back to the standard text).
struct LBQuotePrefill: Hashable {
    var lines: [LBQuoteLine]
    var message: String
    var recentKind: LBRecentKind = .quote
    var recentKey: String = ""
}
