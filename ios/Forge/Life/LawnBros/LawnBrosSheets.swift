import SwiftUI
import UIKit

// Detail and edit sheets. Texts, calls and Nextdoor replies only ever open the right app with
// the words filled in: you press send yourself.

/// Call / Text / Map / Directions / Email rows (only the ones with data).
struct LBContactRows: View {
    let phone: String
    let address: String
    var email = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        if !LawnBrosLogic.digits(phone).isEmpty {
            row("Call", LawnBrosLogic.formatPhone(phone), "phone", LawnBrosLogic.telURL(phone))
            row("Text", nil, "message", LawnBrosLogic.smsURL(phone))
        }
        if !address.trimmingCharacters(in: .whitespaces).isEmpty {
            row("Map", address, "mappin", LawnBrosLogic.mapURL(address))
            row("Directions", nil, "location", LawnBrosLogic.directionsURL(address))
        }
        if !email.isEmpty { row("Email", email, "envelope", URL(string: "mailto:" + email)) }
    }

    private func row(_ title: String, _ sub: String?, _ symbol: String, _ url: URL?) -> some View {
        // Long addresses wrap to two lines instead of cutting off.
        Button { if let url { openURL(url) } } label: { LBWrapRow(title: title, subtitle: sub, symbol: symbol, accent: DS.Palette.accent) }
            .buttonStyle(.plain)
    }
}

/// "Quick texts": each opens Messages with the text filled in.
struct LBQuickTexts: View {
    let templates: [LBConst.Template]
    let phone: String
    let first: String
    let service: String
    var onOpen: (() -> Void)? = nil
    @Environment(\.openURL) private var openURL

    var body: some View {
        Menu {
            ForEach(templates, id: \.label) { t in
                Button(t.label) {
                    if let url = LawnBrosLogic.smsURL(phone, body: LawnBrosLogic.fill(t.text, first: first, service: service)) { openURL(url); onOpen?() }
                }
            }
        } label: { ListRow(title: "Quick texts", subtitle: "Opens Messages, you press send", symbol: "text.bubble", accent: DS.Palette.accent) }
    }
}

/// A labelled value row (skipped when empty).
struct LBInfoRow: View {
    let label: String
    let value: String
    var body: some View {
        if !value.trimmingCharacters(in: .whitespaces).isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                Text(value).font(DS.Typo.body).textSelection(.enabled)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct LBSheetChrome: ViewModifier {
    let title: String
    @Environment(\.dismiss) private var dismiss
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

extension View {
    func lbSheet(_ title: String) -> some View { modifier(LBSheetChrome(title: title)) }
}

// MARK: - Job

struct LBJobSheet: View {
    let jobId: String
    let accent: Color
    @State private var editing: LBJob?
    @State private var showRepeat = false
    @State private var showInvoice = false
    @State private var confirmDelete = false
    @State private var posting: LBSocialPrefill?
    /// "Book next visit": the new job, shown in the editor.
    @State private var booking: LBJob?
    @Environment(\.dismiss) private var dismiss
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            if let j = lb.job(jobId) {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            Text(j.customer.nilIfEmpty ?? "Job").font(DS.Typo.title)
                            Text([LawnBrosLogic.dayLabel(j.date), LawnBrosLogic.timeLabel(j.time), j.duration > 0 ? "\(j.duration) min" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            LBUnpaidBadge(job: j)
                        }
                        Picker("Status", selection: Binding(get: { j.status }, set: { s in Task { await lb.setStatus(j, s) } })) {
                            ForEach(LBConst.jobStatuses) { Text($0.label).tag($0.id) }
                        }
                        .pickerStyle(.segmented)
                    }
                    .listRowBackground(DS.Palette.surface)
                    Section {
                        LBInfoRow(label: "Service", value: j.service)
                        LBInfoRow(label: "Price", value: j.price > 0 ? LawnBrosLogic.money(j.price) : "")
                        LBInfoRow(label: "Crew", value: j.assigned.map(LBConst.teamName).joined(separator: ", "))
                        LBInfoRow(label: "Notes", value: j.notes)
                        LBInfoRow(label: "One-time", value: j.oneTime ? "Yes, won't show in Rebook" : "")
                    }
                    .listRowBackground(DS.Palette.surface)
                    Section {
                        LBContactRows(phone: j.phone, address: j.address)
                        if !LawnBrosLogic.digits(j.phone).isEmpty {
                            LBQuickTexts(templates: LBConst.jobTemplates, phone: j.phone, first: LawnBrosLogic.firstName(j.customer), service: j.service.lowercased().nilIfEmpty ?? "service")
                        }
                    }
                    .listRowBackground(DS.Palette.surface)
                    if LBPaidPrompt.shared.isUnpaid(j) {
                        // Answered "Not yet" earlier: mark it paid here instead of hunting for it on Money.
                        Section {
                            HStack(spacing: DS.Space.s) {
                                ForEach(LBPaidLogic.Method.allCases, id: \.self) { m in
                                    Button { LBPaidPrompt.shared.markPaid(m, job: j, today: lb.today) } label: {
                                        Text("Paid: \(m.rawValue)").frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                    .accessibilityLabel("Mark paid by \(m.rawValue)")
                                }
                            }
                            .controlSize(.large)
                            .tint(accent)
                        } header: { SectionHeader(title: "Still owed") }
                        .listRowBackground(DS.Palette.surface)
                    }
                    if let day = LBNextVisit.suggestion(for: j, jobs: lb.jobs, today: lb.today) {
                        // Finished repeat job, nothing booked after it: one tap to the next visit (you still tap Save).
                        Section {
                            Button { booking = LBNextVisit.job(after: j, on: day) } label: {
                                ListRow(title: "Book next visit", subtitle: LawnBrosLogic.dayLabel(day) + " · same service and price",
                                        symbol: "calendar.badge.plus", accent: accent)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens a new job filled in. Nothing is saved until you tap Save.")
                        }
                        .listRowBackground(DS.Palette.surface)
                    }
                    LBJobPhotosSection(job: j, accent: accent)   // before / after photos (LawnBrosJobPhotoViews)
                    if j.status == "completed", let draft = socialPrefill(j) {
                        Section {
                            Button { posting = draft } label: {
                                Label("Log a social post with these photos", systemImage: "square.and.pencil")
                            }
                        } footer: { Text("Saves an idea in Social with the photos attached. Nothing is posted.") }
                        .listRowBackground(DS.Palette.surface)
                    }
                    Section {
                        LBJobTimerButton(job: j)   // Lawn job timer + Live Activity (WidgetHub)
                        Button("Edit job") { editing = j }
                        Button("Photos and invoice") { showInvoice = true }   // LawnBrosInvoiceViews
                        Button("Repeat…") { showRepeat = true }
                        Button("Delete job", role: .destructive) { confirmDelete = true }
                    }
                    .listRowBackground(DS.Palette.surface)
                }
                .lbSheet("Job")
                .lbPaidPrompt()   // "Paid?" after setting Completed
                .onAppear { LBRecents.shared.touch(.job, key: j.id, name: j.customer) }
                .sheet(item: $editing) { LBJobEditor(job: $0, isNew: false).tint(accent) }
                .sheet(item: $booking) { LBJobEditor(job: $0, isNew: true).tint(accent) }
                .sheet(isPresented: $showRepeat) { LBRepeatSheet(job: j).tint(accent) }
                .sheet(isPresented: $showInvoice) { LBInvoiceSheet(jobId: j.id, accent: accent).tint(accent) }
                .sheet(item: $posting) { LBSocialAddSheet(prefill: $0).tint(accent) }
                .confirmationDialog("Delete this job for \(j.customer.nilIfEmpty ?? "this customer")? Use Cancelled to keep a record.", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { Task { await lb.deleteJob(j.id); dismiss() } }
                }
            } else {
                EmptyState(symbol: "calendar", title: "Job not found", message: "It may have been deleted on another device.").lbSheet("Job")
            }
        }
    }
}

extension LBJobSheet {
    /// The post a finished job's uploaded photos start (nil without any).
    @MainActor func socialPrefill(_ j: LBJob) -> LBSocialPrefill? {
        let items = LBJobPhotoStore.shared.items(for: LBJobPhotoLogic.subject(j))
        let ids = LBJourney.socialPhotoIds(items)
        guard !ids.isEmpty else { return nil }
        let pair = items.contains { $0.kind == .before && !$0.isPending } && items.contains { $0.kind == .after && !$0.isPending }
        let d = LBJourney.socialDraft(service: j.service, hasBeforeAfter: pair)
        return LBSocialPrefill(title: d.title, caption: d.caption, photoIds: ids)
    }
}

/// New or edit job (Cancel / Save). Unknown fields on the job are kept as they were.
struct LBJobEditor: View {
    let job: LBJob
    let isNew: Bool
    /// Called after saving (e.g. mark the lead it came from as booked).
    var onSaved: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var customer = ""
    @State private var phone = ""
    @State private var price = ""
    @State private var address = ""
    @State private var service = "Lawn Mowing"
    @State private var date = Date()
    @State private var hasTime = true
    @State private var time = Date()
    @State private var crew: Set<String> = []
    @State private var minutes = 60
    @State private var cost = ""
    @State private var oneTime = false
    @State private var notes = ""
    @State private var loaded = false
    /// A known customer was picked from the suggestions (they stop showing).
    @State private var picked = false
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Customer", text: $customer).textContentType(.name)
                    if isNew && !picked && job.customer.isEmpty {
                        // Someone you've worked for: one tap fills phone, address, usual service and last price.
                        ForEach(LBCustomerFill.suggestions(customer, customers: lb.customers)) { c in
                            Button { use(c) } label: {
                                ListRow(title: c.name.nilIfEmpty ?? "Customer", subtitle: LBCustomerFill.summary(c).nilIfEmpty,
                                        symbol: "person.crop.circle.badge.checkmark", accent: DS.Palette.accent)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Fills in their phone, address, service and last price")
                        }
                    }
                    TextField("Phone", text: $phone).keyboardType(.phonePad).textContentType(.telephoneNumber)
                    TextField("Address", text: $address).textContentType(.fullStreetAddress)
                }
                Section {
                    Picker("Service", selection: $service) {
                        ForEach(LBConst.services + (LBConst.services.contains(service) ? [] : [service]), id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Price ($)", text: $price).keyboardType(.decimalPad)
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    Toggle("Set a time", isOn: $hasTime)
                    if hasTime { DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute) }
                    Stepper("Minutes on site: \(minutes)", value: $minutes, in: 0...720, step: 15)
                    TextField("Costs ($), materials and fees", text: $cost).keyboardType(.decimalPad)
                }
                LBJobConflictSection(jobId: job.id, day: date, time: hasTime ? time : nil, minutes: minutes)   // shift / class / event / rain
                Section("Crew") {
                    ForEach(LBConst.team) { m in
                        Toggle(m.label, isOn: Binding(get: { crew.contains(m.id) }, set: { if $0 { crew.insert(m.id) } else { crew.remove(m.id) } }))
                    }
                }
                Section {
                    Toggle("One-time job", isOn: $oneTime)
                    TextField("Notes: gate code, dog, what to bring", text: $notes, axis: .vertical).lineLimit(2...6)
                } footer: { Text("One-time jobs don't remind you to rebook.") }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle(isNew ? "New job" : "Edit job")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(customer.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: fill)
        }
    }

    /// Fills from a known customer; only empty fields (and the default service) change.
    private func use(_ c: LBCustomer) {
        let f = LBCustomerFill.fill(from: c)
        withAnimation(DS.Motion.quick) {
            customer = c.name
            if phone.trimmingCharacters(in: .whitespaces).isEmpty { phone = f.phone }
            if address.trimmingCharacters(in: .whitespaces).isEmpty { address = f.address }
            if !f.service.isEmpty && (service == job.service || service == "Lawn Mowing") { service = f.service }
            if price.trimmingCharacters(in: .whitespaces).isEmpty { price = f.price }
            picked = true
        }
        DS.Haptics.selection()
    }

    private func fill() {
        guard !loaded else { return }
        loaded = true
        customer = job.customer; phone = job.phone; price = job.priceText; address = job.address
        service = job.service.nilIfEmpty ?? "Lawn Mowing"
        date = LawnBrosLogic.date(fromDay: job.date) ?? Date()
        hasTime = !job.time.isEmpty
        time = LawnBrosLogic.start(of: job) ?? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
        crew = Set(job.assigned)
        minutes = job.raw["duration"] == nil ? 60 : job.duration
        cost = job.costText; oneTime = job.oneTime; notes = job.notes
    }

    private func save() {
        var j = job   // keeps every field this form doesn't show
        j.customer = customer.trimmingCharacters(in: .whitespaces)
        j.phone = LawnBrosLogic.formatPhone(phone.trimmingCharacters(in: .whitespaces))
        j.address = address.trimmingCharacters(in: .whitespaces)
        j.service = service
        j.date = LawnBrosLogic.day(date)
        if hasTime {
            let c = Calendar.current.dateComponents([.hour, .minute], from: time)
            j.time = String(format: "%02d:%02d", c.hour ?? 9, c.minute ?? 0)
        } else { j.time = "" }
        j.duration = minutes
        j.priceText = price.trimmingCharacters(in: .whitespaces)
        j.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        j.status = job.status
        j.assigned = LBConst.team.map(\.id).filter { crew.contains($0) }
        j.costText = cost.trimmingCharacters(in: .whitespaces)
        j.oneTime = oneTime
        if j.id.isEmpty { j.id = "job_\(Int(Date().timeIntervalSince1970 * 1000))" }
        let done = onSaved
        LBRecents.shared.touch(.job, key: j.id, name: j.customer)   // a job you just saved is at the top of Recent
        dismiss()
        Task {
            await lb.saveJob(j)
            done?()
        }
    }
}

/// Repeat a job every 1-4 weeks for N more visits (same time, price and crew).
struct LBRepeatSheet: View {
    let job: LBJob
    @Environment(\.dismiss) private var dismiss
    @State private var every = 14
    @State private var count = 4
    /// Save tapped: a second tap while the sheet closes must not add the visits twice.
    @State private var saved = false
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            Form {
                Picker("How often", selection: $every) {
                    Text("Every week").tag(7); Text("Every 2 weeks").tag(14); Text("Every 3 weeks").tag(21); Text("Every 4 weeks").tag(28)
                }
                Picker("More visits", selection: $count) {
                    ForEach([1, 2, 3, 4, 6, 8, 10, 12, 16], id: \.self) { Text("\($0)").tag($0) }
                }
                Section { } footer: { Text("Starts after \(LawnBrosLogic.dayLabel(job.date)). You can move or cancel any visit later.") }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Repeat this job")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard !saved else { return }
                        saved = true
                        let added = LawnBrosLogic.repeats(of: job, every: every, count: count)
                        dismiss()
                        Task { await lb.addJobs(added) }
                    }
                    .disabled(saved)
                }
            }
        }
    }
}

// MARK: - Website lead

struct LBWebLeadSheet: View {
    let quoteId: String
    let accent: Color
    @State private var notes = ""
    @State private var loadedNotes = false
    @State private var booking: LBJob?
    @State private var quoting: LBQuoteCustomer?
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            if let q = lb.quote(quoteId) {
                let svc = q.services.lowercased().nilIfEmpty ?? "your project"
                List {
                    Section {
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            Text(q.name.nilIfEmpty ?? "Lead").font(DS.Typo.title)
                            Text([q.services, LawnBrosLogic.ago(q.timestamp)].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                        // New → Contacted → Quoted → Won / Lost (saved as the sheet's status; Won = booked, Lost = dead).
                        Picker("Status", selection: Binding(get: { LBLeadLogic.stage(q) }, set: { s in Task { await lb.setStage(q, s) } })) {
                            ForEach(LBLeadStage.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                    .listRowBackground(DS.Palette.surface)
                    if LBLeadLogic.stage(q) == .won && !LBJourney.hasJob(phone: q.phone, name: q.name, in: lb.jobs, today: lb.today) {
                        LBBookWonSection(name: q.name, accent: accent) { booking = webJob(q) }
                    }
                    Section {
                        LBInfoRow(label: "Address", value: q.address)
                        LBInfoRow(label: "Services", value: q.services)
                        LBInfoRow(label: "Their notes", value: q.notes)
                    }
                    .listRowBackground(DS.Palette.surface)
                    Section {
                        TextField("Price you gave, gate code, follow-up date", text: $notes, axis: .vertical).lineLimit(2...6)
                        if notes != q.adminNotes {
                            Button("Save notes") { Task { await lb.updateQuote(q, adminNotes: notes) } }
                        }
                    } header: { SectionHeader(title: "Your notes") }
                    .listRowBackground(DS.Palette.surface)
                    Section {
                        LBContactRows(phone: q.phone, address: q.address, email: q.email)
                        if !LawnBrosLogic.digits(q.phone).isEmpty {
                            LBQuickTexts(templates: LBConst.leadTemplates, phone: q.phone, first: LawnBrosLogic.firstName(q.name), service: svc)
                        }
                    }
                    .listRowBackground(DS.Palette.surface)
                    LBQuotePhotosSection(subject: LBQuoteSubjectInfo(source: .website, ref: q.id, name: q.name, phone: q.phone, address: q.address,
                                                                     services: q.services, notes: [q.notes, q.adminNotes].filter { !$0.isEmpty }.joined(separator: "\n")),
                                         accent: accent)
                    Section {
                        Button("Build a quote") {
                            quoting = LBQuoteCustomer(name: q.name, phone: q.phone, address: q.address, services: q.services, leadId: q.id)
                        }
                        Button("Book a job") { booking = webJob(q) }
                        Button("Delete lead", role: .destructive) { confirmDelete = true }
                    }
                    .listRowBackground(DS.Palette.surface)
                    LBTestLeadToggle(id: LBLeadLogic.id(quote: q))
                }
                .lbSheet("Website lead")
                .onAppear {
                    if !loadedNotes { notes = q.adminNotes; loadedNotes = true }
                    LBRecents.shared.touch(.quote, key: q.id, name: q.name)
                }
                .sheet(item: $booking) { j in
                    LBJobEditor(job: j, isNew: true) { Task { await lb.updateQuote(q, status: "booked") } }.tint(accent)
                }
                .sheet(item: Binding(get: { quoting.map { LBQuoteTarget(customer: $0) } }, set: { quoting = $0?.customer })) { t in
                    LBQuoteBuilder(customer: t.customer, accent: accent).tint(accent)
                }
                .confirmationDialog("Delete the lead from \(q.name.nilIfEmpty ?? "this person")? This removes it from the Quotes sheet.", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { Task { if await lb.deleteQuote(q) { dismiss() } } }
                }
            } else {
                EmptyState(symbol: "tray", title: "Lead not found").lbSheet("Website lead")
            }
        }
    }
}

extension LBWebLeadSheet {
    /// A new job for this lead: tomorrow, their service, and the price you quoted them (from the notes).
    @MainActor func webJob(_ q: LBQuote) -> LBJob {
        let lb = LawnBrosStore.shared
        return LBJob.new(customer: q.name, phone: q.phone, address: q.address, service: LawnBrosLogic.matchService(q.services),
                         date: LawnBrosLogic.addDays(lb.today, 1), price: LBJourney.quotedPrice(fromNotes: q.adminNotes) ?? "",
                         notes: [q.notes, q.adminNotes].filter { !$0.isEmpty }.joined(separator: "\n"),
                         assigned: [lb.who.nilIfEmpty ?? "raoul"])
    }
}

/// "Won, nothing booked yet": one button that opens a new job for them (you pick the day and save).
struct LBBookWonSection: View {
    let name: String
    let accent: Color
    let book: () -> Void

    var body: some View {
        Section {
            Button(action: book) {
                Label("Book the job", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(accent: accent))
            .listRowInsets(EdgeInsets(top: DS.Space.s, leading: DS.Space.m, bottom: DS.Space.s, trailing: DS.Space.m))
            .accessibilityHint("Opens a new job for \(LawnBrosLogic.firstName(name).nilIfEmpty ?? "this customer")")
        } footer: { Text("Won, but no job on the schedule yet.") }
        .listRowBackground(DS.Palette.surface)
    }
}

/// Identifiable wrapper so a quote builder can be a `sheet(item:)`.
struct LBQuoteTarget: Identifiable {
    var customer: LBQuoteCustomer
    var id: String { customer.leadId ?? customer.name + customer.phone }
}

// MARK: - Nextdoor lead

struct LBNextdoorSheet: View {
    let leadKey: String
    let accent: Color
    @State private var message = ""
    @State private var loaded = false
    @State private var booking: LBJob?
    @State private var confirmDelete = false
    @State private var copied = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            if let l = lb.lead(leadKey) {
                let status = LawnBrosLogic.doneStatuses[l.status] != nil ? l.status : ""
                let url = LawnBrosLogic.postURL(l)
                List {
                    Section {
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            Text(l.author.nilIfEmpty ?? "Nextdoor lead").font(DS.Typo.title)
                            Text([l.location, LawnBrosLogic.ago(l.postDate.nilIfEmpty ?? l.scraped)].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                        if !l.content.isEmpty { Text(l.content).font(DS.Typo.body).foregroundStyle(DS.Palette.secondary).textSelection(.enabled) }
                        LBInfoRow(label: "Looking for", value: l.services.nilIfEmpty ?? l.intent)
                        LBInfoRow(label: "Area", value: l.area)
                        LBInfoRow(label: "Phone", value: LawnBrosLogic.formatPhone(l.phone))
                    }
                    .listRowBackground(DS.Palette.surface)

                    Section {
                        TextField("Your reply", text: $message, axis: .vertical).lineLimit(4...12)
                        if let url {
                            Button {
                                UIPasteboard.general.string = message
                                openURL(url)
                                Task { await lb.setLeadStatus(l, "replied") }
                                DS.Haptics.success()
                            } label: { Text("Copy and open post") }
                            .buttonStyle(PrimaryButtonStyle(accent: accent))
                            .listRowInsets(EdgeInsets(top: DS.Space.s, leading: DS.Space.m, bottom: DS.Space.s, trailing: DS.Space.m))
                        }
                        Button(copied ? "Copied" : "Copy only") { UIPasteboard.general.string = message; copied = true }
                        if !LawnBrosLogic.digits(l.phone).isEmpty {
                            Button("Text instead") {
                                if let u = LawnBrosLogic.smsURL(l.phone, body: message) { openURL(u) }
                                Task { await lb.setLeadStatus(l, "replied") }
                            }
                        }
                    } header: { SectionHeader(title: "Your reply") } footer: {
                        Text("Edit if you want. The button copies your reply and opens their post: paste it from your own account and send it yourself. It's then marked Replied.")
                    }
                    .listRowBackground(DS.Palette.surface)

                    Section {
                        // Contacted = Replied and Lost = Not a fit on the sheet; Quoted is kept on this phone only.
                        Picker("Status", selection: Binding(get: { lb.stage(l) }, set: { s in Task { await lb.setStage(l, s) } })) {
                            ForEach(LBLeadStage.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.menu)
                        if !l.statusAt.isEmpty, !status.isEmpty {
                            Text("Marked " + (LawnBrosLogic.doneStatuses[status] ?? "") + " " + LawnBrosLogic.ago(l.statusAt)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                    } header: { SectionHeader(title: "Status") }
                    .listRowBackground(DS.Palette.surface)

                    if lb.stage(l) == .won && !LBJourney.hasJob(phone: l.phone, name: l.author, in: lb.jobs, today: lb.today) {
                        LBBookWonSection(name: l.author, accent: accent) {
                            booking = LBJob.new(customer: l.author, phone: l.phone, address: l.location, service: LawnBrosLogic.matchService(l.services),
                                                date: LawnBrosLogic.addDays(lb.today, 1), notes: "From Nextdoor: " + String(l.content.prefix(200)),
                                                assigned: [lb.who.nilIfEmpty ?? "raoul"])
                        }
                    }

                    LBQuotePhotosSection(subject: LBQuoteSubjectInfo(source: .nextdoor, ref: leadKey, name: l.author, phone: l.phone, address: l.location,
                                                                     services: l.services.nilIfEmpty ?? l.intent, notes: String(l.content.prefix(1500))),
                                         accent: accent)
                    Section {
                        Menu {
                            ForEach(LBConst.nextdoorTemplates, id: \.label) { t in
                                Button(t.label) {
                                    message = LawnBrosLogic.fill(t.text, first: LawnBrosLogic.firstName(l.author),
                                                                 service: (l.services.split(separator: ",").first.map(String.init) ?? "yard work").lowercased())
                                }
                            }
                        } label: { ListRow(title: "Other replies", subtitle: "Replace the draft", symbol: "text.bubble", accent: DS.Palette.accent) }
                        Button("Book a job") {
                            booking = LBJob.new(customer: l.author, phone: l.phone, address: l.location, service: LawnBrosLogic.matchService(l.services),
                                                date: LawnBrosLogic.addDays(lb.today, 1), notes: "From Nextdoor: " + String(l.content.prefix(200)),
                                                assigned: [lb.who.nilIfEmpty ?? "raoul"])
                        }
                        if !LawnBrosLogic.digits(l.phone).isEmpty, let tel = LawnBrosLogic.telURL(l.phone) {
                            Button("Call") { openURL(tel) }
                        }
                        if !l.postId.isEmpty { Button("Delete lead", role: .destructive) { confirmDelete = true } }
                    }
                    .listRowBackground(DS.Palette.surface)
                    LBTestLeadToggle(id: LBLeadLogic.id(lead: l))
                }
                .lbSheet("Nextdoor lead")
                .onAppear {
                    if !loaded { message = LawnBrosLogic.draft(for: l); loaded = true }
                    LBRecents.shared.touch(.nextdoor, key: leadKey, name: l.author)
                }
                .sheet(item: $booking) { j in
                    // Won only once the job is saved (Cancel leaves the lead where it was).
                    LBJobEditor(job: j, isNew: true) {
                        Task { @MainActor in
                            if let fresh = lb.lead(leadKey), fresh.status != "booked" { await lb.setLeadStatus(fresh, "booked") }
                        }
                    }
                    .tint(accent)
                }
                .confirmationDialog("Delete this Nextdoor lead from the sheet?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { Task { if await lb.deleteLead(l) { dismiss() } } }
                }
            } else {
                EmptyState(symbol: "house", title: "Lead not found").lbSheet("Nextdoor lead")
            }
        }
    }
}

// MARK: - Customer

struct LBCustomerSheet: View {
    let customerKey: String
    let accent: Color
    @State private var booking: LBJob?
    @State private var quoting: LBQuoteCustomer?
    @State private var openJob: String?
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            if let c = lb.customer(customerKey) {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            Text(LawnBrosLogic.money(c.spent)).font(DS.Typo.hero).lineLimit(1).minimumScaleFactor(0.6)
                            Text(c.name.nilIfEmpty ?? LawnBrosLogic.formatPhone(c.phone)).font(DS.Typo.body).lineLimit(2)   // long names wrap
                            Text("\(c.visits) job\(c.visits == 1 ? "" : "s") done" + (c.next.isEmpty ? "" : " · next " + LawnBrosLogic.dayLabel(c.next)))
                                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).lineLimit(2)
                        }
                        .padding(.vertical, DS.Space.xs)
                        .accessibilityElement(children: .combine)
                    }
                    .listRowBackground(DS.Palette.surface)
                    Section {
                        LBContactRows(phone: c.phone, address: c.address)
                        if !LawnBrosLogic.digits(c.phone).isEmpty {
                            LBQuickTexts(templates: LBConst.customerTemplates, phone: c.phone, first: LawnBrosLogic.firstName(c.name),
                                         service: (c.services.first ?? "yard work").lowercased())
                        }
                    }
                    .listRowBackground(DS.Palette.surface)
                    Section {
                        // Real buttons, side by side: the main action filled, the other outlined.
                        HStack(spacing: DS.Space.s) {
                            Button {
                                booking = LBJob.new(customer: c.name, phone: c.phone, address: c.address, service: c.services.first ?? "Lawn Mowing",
                                                    date: LawnBrosLogic.addDays(lb.today, 1), price: c.jobs.first?.priceText ?? "", assigned: [lb.who.nilIfEmpty ?? "raoul"])
                            } label: { Label("New job", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent)
                            Button {
                                quoting = LBQuoteCustomer(name: c.name, phone: c.phone, address: c.address, services: c.services.joined(separator: ", "))
                            } label: { Label("Send a quote", systemImage: "dollarsign").frame(maxWidth: .infinity) }
                            .buttonStyle(.bordered)
                        }
                        .controlSize(.large)
                        .tint(accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityHint("For \(LawnBrosLogic.firstName(c.name))")
                        if !c.last.isEmpty {
                            Toggle("One-time customer", isOn: Binding(get: { c.oneTime }, set: { v in Task { await lb.setOneTime(c, v) } }))
                        }
                    } footer: { if !c.last.isEmpty { Text("One-time customers don't show in Rebook. Their job history stays.") } }
                    .listRowBackground(DS.Palette.surface)
                    LBQuotePhotosSection(subject: LBQuoteSubjectInfo(source: .customer, ref: customerKey, name: c.name, phone: c.phone, address: c.address,
                                                                     services: c.services.joined(separator: ", "), notes: "",
                                                                     existingRate: c.jobs.first.map { [$0.service, $0.priceText].filter { !$0.isEmpty }.joined(separator: " ") } ?? ""),
                                         accent: accent)
                    Section {
                        ForEach(c.jobs) { j in Button { openJob = j.id } label: { LBJobRow(job: j, showDay: true) }.buttonStyle(.plain) }
                    } header: { SectionHeader(title: "History") }
                    .listRowBackground(DS.Palette.surface)
                }
                .lbSheet("Customer")
                .onAppear { LBRecents.shared.touch(.customer, key: customerKey, name: c.name) }
                .sheet(item: $booking) { LBJobEditor(job: $0, isNew: true).tint(accent) }
                .sheet(item: Binding(get: { quoting.map { LBQuoteTarget(customer: $0) } }, set: { quoting = $0?.customer })) { t in
                    LBQuoteBuilder(customer: t.customer, accent: accent).tint(accent)
                }
                .sheet(item: Binding(get: { openJob.map { LBIdBox(id: $0) } }, set: { openJob = $0?.id })) { b in
                    LBJobSheet(jobId: b.id, accent: accent).tint(accent)
                }
            } else {
                EmptyState(symbol: "person", title: "Customer not found").lbSheet("Customer")
            }
        }
    }
}

struct LBIdBox: Identifiable { var id: String }

// MARK: - Add lead

/// Someone called, texted or stopped you on a job: saved to the Quotes sheet like a website request.
struct LBAddLeadSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var phone = ""
    @State private var address = ""
    @State private var services = ""
    @State private var source = "Phone call"
    @State private var notes = ""
    @State private var saving = false
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name).textContentType(.name)
                    TextField("Phone", text: $phone).keyboardType(.phonePad)
                    TextField("Address", text: $address)
                    TextField("Services, e.g. Pine Straw & Mulch", text: $services)
                    Picker("Where they came from", selection: $source) { ForEach(LBConst.leadSources, id: \.self) { Text($0).tag($0) } }
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...6)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Add a lead")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        let by = LBConst.teamName(lb.who).nilIfEmpty ?? "admin"
                        Task {
                            let ok = await lb.addLead(name: name.trimmingCharacters(in: .whitespaces), phone: phone, address: address, services: services,
                                                      notes: "[\(source), added in admin by \(by)] " + notes)
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
        }
    }
}
