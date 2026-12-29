import SwiftUI

// Route day: a day's jobs plus any extra jobs or customers you want to fit in, in driving order.
// Ordering is straight-line (nearest neighbour + 2-opt); Apple Maps ETAs refine the drive time when they come back.
// Calls and texts open Phone / Messages prefilled; nothing is sent from here.

struct LBRouteDaySheet: View {
    let accent: Color

    @State private var day = Date()
    /// Extra stops picked for the day: "job:<id>" / "cust:<key>", in the order added.
    @State private var extraIds: [String] = []
    @AppStorage("lawnbros.route.start") private var startMode = "location"   // location | home
    @AppStorage("lawnbros.route.home") private var homeAddress = ""
    @AppStorage("lawnbros.route.return") private var returnToStart = false
    @State private var homeDraft = ""

    @State private var orderedIds: [String] = []
    @State private var coords: [String: LBRoutePoint] = [:]
    @State private var startPoint: LBRoutePoint?
    @State private var startNote = ""
    @State private var planning = false
    /// Apple Maps seconds for the leg ending at each stop id ("return" for the way back).
    @State private var legSeconds: [String: Double] = [:]
    @State private var etaTotal: (seconds: Double, meters: Double)?

    @State private var showAdd = false
    @State private var confirmSchedule = false
    @State private var openJobId: String?
    @Environment(\.openURL) private var openURL
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    private var dayKey: String { LawnBrosLogic.day(day) }

    /// The day's jobs, then the extras (an extra job that's now on this day shows once).
    private var stops: [LBRouteStop] {
        let dayStops = LBRouteLogic.dayStops(lb.jobs, day: dayKey)
        let onDay = Set(dayStops.map(\.id))
        var out = dayStops
        for id in extraIds where !onDay.contains(id) {
            if id.hasPrefix("job:"), let j = lb.job(String(id.dropFirst(4))), j.isActive {
                out.append(LBRouteLogic.stop(job: j, kind: .otherJob))
            } else if id.hasPrefix("cust:"), let c = lb.customer(String(id.dropFirst(5))) {
                out.append(LBRouteLogic.stop(customer: c))
            }
        }
        return out
    }

    /// Stops in planned order (anything added since the last plan goes last until it re-plans).
    private var ordered: [LBRouteStop] {
        let all = stops
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let planned = orderedIds.compactMap { byId[$0] }
        let plannedSet = Set(planned.map(\.id))
        return planned + all.filter { !plannedSet.contains($0.id) }
    }

    /// Booked jobs on the route, in driving order (customers without a job aren't on the Lock Screen route).
    private func routeJobIds(_ list: [LBRouteStop]) -> [String] {
        list.filter { $0.status != "cancelled" }.compactMap(\.jobId)
    }

    private var planKey: String {
        stops.map { $0.id + "|" + $0.address }.joined(separator: ";") + "#" + startMode + "#" + homeAddress + "#\(returnToStart)"
    }

    var body: some View {
        NavigationStack {
            let list = ordered
            List {
                summarySection(list)
                LBWeatherSection(day: dayKey, accent: accent)   // weather check (LawnBrosWeatherViews)
                startSection
                stopsSection(list)
            }
            .lbSheet("Route day")
            .lbPaidPrompt()   // "Paid?" after Mark done
            .toolbar { ToolbarItem(placement: .topBarLeading) { routeMenu(list) } }
            .task(id: planKey) { await plan() }
            .onAppear { homeDraft = homeAddress }
            .onDisappear {
                let h = homeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if h != homeAddress { homeAddress = h }
            }
            .sheet(isPresented: $showAdd) {
                LBRouteAddStopsSheet(day: dayKey, selected: $extraIds).tint(accent)
            }
            .sheet(isPresented: Binding(get: { openJobId != nil }, set: { if !$0 { openJobId = nil } })) {
                if let id = openJobId { LBJobSheet(jobId: id, accent: accent).tint(accent) }
            }
            .confirmationDialog(scheduleTitle, isPresented: $confirmSchedule, titleVisibility: .visible) {
                Button("Schedule") { Task { await scheduleExtras() } }
            }
        }
    }

    // MARK: Sections

    @ViewBuilder
    private func summarySection(_ list: [LBRouteStop]) -> some View {
        let active = list.filter { $0.status != "cancelled" }
        let total = active.reduce(0) { $0 + $1.price }
        let usesLastPrice = active.contains { $0.kind == .customer && $0.price > 0 }
        Section {
            DatePicker("Day", selection: $day, displayedComponents: .date)
            HStack(alignment: .top, spacing: DS.Space.m) {
                StatView(value: "\(active.count)", label: active.count == 1 ? "Stop" : "Stops",
                         secondary: driveText(list))
                    .frame(maxWidth: .infinity, alignment: .leading)
                StatView(value: LawnBrosLogic.money(total), label: "Expected",
                         secondary: usesLastPrice ? "Customers at their last price" : nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, DS.Space.xs)
            if let next = list.first(where: { !$0.isDone && $0.hasAddress }) {
                Button {
                    if let u = LBRouteLogic.appleMapsURL(to: next.address) { openURL(u) }
                } label: {
                    Label("Directions to \(next.customer.nilIfEmpty ?? "next stop")", systemImage: "car")
                }
                .buttonStyle(PrimaryButtonStyle(accent: accent))
                .listRowInsets(EdgeInsets(top: DS.Space.s, leading: DS.Space.m, bottom: DS.Space.s, trailing: DS.Space.m))
            }
            LBRouteLiveActivityButton(day: dayKey, jobIds: routeJobIds(list), accent: accent)   // Lock Screen route (Life/LiveActivity)
        } footer: {
            if planning { Text("Planning the route…") }
        }
        .listRowBackground(DS.Palette.surface)
    }

    private var startSection: some View {
        Section {
            Picker("Start from", selection: $startMode) {
                Text("My location").tag("location")
                Text("Home address").tag("home")
            }
            .pickerStyle(.segmented)
            // Saved on Return, so the map isn't searched on every keystroke.
            TextField("Home or start address", text: $homeDraft)
                .textContentType(.fullStreetAddress)
                .submitLabel(.done)
                .onSubmit { homeAddress = homeDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
            Toggle("End back at start", isOn: $returnToStart)
        } header: { SectionHeader(title: "Start") } footer: {
            if !startNote.isEmpty { Text(startNote) }
        }
        .listRowBackground(DS.Palette.surface)
    }

    @ViewBuilder
    private func stopsSection(_ list: [LBRouteStop]) -> some View {
        let missing = list.filter { coords[$0.id] == nil }   // not found on the map, or no address at all
        Section {
            if list.isEmpty {
                EmptyState(symbol: "map", title: "No stops", message: "Nothing is booked this day. Add jobs or customers to plan a route.")
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                stopRow(s, number: i + 1)
            }
            Button { showAdd = true } label: { Label("Add jobs or customers", systemImage: "plus") }
        } header: {
            SectionHeader(title: "Stops")
        } footer: {
            if !planning && !missing.isEmpty {
                Text("\(missing.count) address\(missing.count == 1 ? "" : "es") couldn't be placed on the map (missing or not found), so \(missing.count == 1 ? "it goes" : "they go") last. Check the address on the job.")
                    .foregroundStyle(DS.Palette.warning)
            }
        }
        .listRowBackground(DS.Palette.surface)
    }

    private func routeMenu(_ list: [LBRouteStop]) -> some View {
        Menu {
            let addresses = list.filter { !$0.isDone && $0.hasAddress && coords[$0.id] != nil }.map(\.address)
            if let next = list.first(where: { !$0.isDone && $0.hasAddress }), let u = LBRouteLogic.appleMapsURL(to: next.address) {
                Button("Next stop in Apple Maps", systemImage: "map") { openURL(u) }
            }
            if let u = LBRouteLogic.googleMapsURL(addresses: addresses, start: startPoint, returnToStart: returnToStart) {
                Button("Full route in Google Maps", systemImage: "point.3.connected.trianglepath.dotted") { openURL(u) }
            }
            if !extrasToSchedule.isEmpty {
                Button("Schedule extras for this day", systemImage: "calendar.badge.plus") { confirmSchedule = true }
            }
            Button("Re-plan", systemImage: "arrow.clockwise") {
                LBRouteGeocoder.shared.retryFailed()
                orderedIds = []
                Task { await plan() }
            }
        } label: {
            Image(systemName: "ellipsis").fontWeight(DS.symbolWeight)
        }
        .disabled(list.isEmpty)
        .accessibilityLabel("Route actions")
    }

    private func stopRow(_ s: LBRouteStop, number: Int) -> some View {
        let located = coords[s.id] != nil
        var bits: [String] = [s.service, LawnBrosLogic.shortAddress(s.address)].filter { !$0.isEmpty }
        if s.kind == .otherJob { bits.append("from " + LawnBrosLogic.dayLabel(s.date)) }
        if s.kind == .customer { bits.append("not booked") }
        if !s.hasAddress { bits.append("no address") } else if !located && !planning { bits.append("not on map") }
        if let sec = legSeconds[s.id] { bits.append(LBRouteLogic.durationText(minutes: sec / 60) + " drive") }
        return Menu {
            if s.hasAddress, let u = LBRouteLogic.appleMapsURL(to: s.address) {
                Button("Directions", systemImage: "car") { openURL(u) }
            }
            if !LawnBrosLogic.digits(s.phone).isEmpty {
                if let u = LawnBrosLogic.telURL(s.phone) { Button("Call", systemImage: "phone") { openURL(u) } }
                let first = LawnBrosLogic.firstName(s.customer)
                let svc = s.service.lowercased().nilIfEmpty ?? "service"
                ForEach(LBConst.jobTemplates, id: \.label) { t in
                    if let u = LawnBrosLogic.smsURL(s.phone, body: LawnBrosLogic.fill(t.text, first: first, service: svc)) {
                        Button("Text: " + t.label, systemImage: "message") { openURL(u) }
                    }
                }
            }
            if let id = s.jobId {
                if !s.isDone, let j = lb.job(id) {
                    Button("Mark done", systemImage: "checkmark") { Task { await lb.setStatus(j, "completed") } }
                }
                Button("Open job", systemImage: "doc.text") { openJobId = id }
            }
            if s.kind != .dayJob {
                Button("Remove from route", systemImage: "minus.circle", role: .destructive) { extraIds.removeAll { $0 == s.id } }
            }
        } label: {
            HStack(spacing: DS.Space.m) {
                // Big, bold stop number: readable in full sun at arm's length.
                Text("\(number)")
                    .font(DS.Typo.smallNumber).monospacedDigit()
                    .foregroundStyle(s.isDone ? DS.Palette.secondary : accent)
                    .frame(minWidth: 28)
                ListRow(title: s.customer.nilIfEmpty ?? "(no name)",
                        subtitle: bits.joined(separator: " · ").nilIfEmpty,
                        symbol: s.isDone ? "checkmark.circle.fill" : ((s.hasAddress && (located || planning)) ? "mappin.circle" : "exclamationmark.triangle"),
                        accent: s.isDone ? DS.Palette.positive : ((s.hasAddress && (located || planning)) ? DS.Palette.secondary : DS.Palette.warning),
                        isDone: s.isDone) {
                    if s.price > 0 { RowValue(text: LawnBrosLogic.money(s.price)) }
                }
            }
        }
        .buttonStyle(.plain)
        // One swipe marks the stop done (then "Paid?"), without opening the menu.
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if let id = s.jobId, !s.isDone, let j = lb.job(id) {
                Button("Done", systemImage: "checkmark") { Task { await lb.setStatus(j, "completed") } }
                    .tint(DS.Palette.positive)
            }
        }
        .accessibilityLabel("Stop \(number), \(s.customer)" + (s.isDone ? ", done" : ""))
        .accessibilityHint(s.isDone ? "" : "Swipe right to mark done. Double-tap for directions, call and text.")
    }

    private func driveText(_ list: [LBRouteStop]) -> String? {
        if let eta = etaTotal {
            return LBRouteLogic.durationText(minutes: eta.seconds / 60) + " · " + LBRouteLogic.milesText(km: eta.meters / 1000) + " driving"
        }
        let located = list.filter { coords[$0.id] != nil }
        guard !located.isEmpty, located.count > 1 || startPoint != nil else { return nil }
        let pts = located.compactMap { coords[$0.id] }
        let km = LBRouteLogic.pathKm(Array(pts.indices), points: pts, start: startPoint, returnToStart: returnToStart)
        return "About " + LBRouteLogic.durationText(minutes: LBRouteLogic.roughDriveMinutes(km: km)) + " · " + LBRouteLogic.milesText(km: km * 1.35) + " (est.)"
    }

    // MARK: Planning

    private func plan() async {
        let list = stops
        planning = true
        defer { planning = false }
        etaTotal = nil
        legSeconds = [:]

        // Start point: the phone's location, else the saved home address.
        var start: LBRoutePoint?
        var note = ""
        let home = homeAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if startMode == "location" {
            start = await LBRouteLocator.shared.current()
            if start == nil {
                if !home.isEmpty, let p = await LBRouteGeocoder.shared.locate(home) {
                    start = p
                    note = "Location unavailable, starting from your home address."
                } else {
                    note = LBRouteLocator.shared.isDenied
                        ? "Location is off for Forge. Turn it on in Settings or add a home address."
                        : "Location unavailable. Add a home address as a fallback."
                }
            }
        } else if !home.isEmpty {
            start = await LBRouteGeocoder.shared.locate(home)
            if start == nil { note = "Couldn't find the home address on the map." }
        } else {
            note = "Add a home address to start from."
        }
        if Task.isCancelled { return }
        startPoint = start
        startNote = note

        // Geocode each stop (cached; uncached ones are spaced out).
        var found: [String: LBRoutePoint] = [:]
        for s in list where s.hasAddress {
            if let p = await LBRouteGeocoder.shared.locate(s.address) { found[s.id] = p }
            if Task.isCancelled { return }
        }
        coords = found

        let idx = LBRouteLogic.order(coords: list.map { found[$0.id] }, start: start, returnToStart: returnToStart)
        withAnimation(DS.Motion.quick) { orderedIds = idx.map { list[$0].id } }
        planning = false

        // Best effort: Apple Maps drive times per leg.
        let path = idx.map { list[$0] }.filter { found[$0.id] != nil }
        var prev = start
        var seconds = 0.0, meters = 0.0, complete = true
        var legs: [String: Double] = [:]
        for s in path {
            guard let here = found[s.id] else { continue }
            if let p = prev {
                if let leg = await LBRouteETA.leg(from: p, to: here) {
                    legs[s.id] = leg.seconds
                    seconds += leg.seconds
                    meters += leg.meters
                } else { complete = false }
                if Task.isCancelled { return }
                legSeconds = legs
            }
            prev = here
        }
        if returnToStart, let start, let last = prev, !path.isEmpty {
            if let leg = await LBRouteETA.leg(from: last, to: start) {
                legs["return"] = leg.seconds
                seconds += leg.seconds
                meters += leg.meters
            } else { complete = false }
        }
        if Task.isCancelled { return }
        legSeconds = legs
        if complete && !legs.isEmpty { etaTotal = (seconds: seconds, meters: meters) }
    }

    // MARK: Scheduling extras (same saves as editing a job / adding jobs)

    private var extrasToSchedule: [LBRouteStop] { stops.filter { $0.kind != .dayJob } }

    private var scheduleTitle: String {
        let ex = extrasToSchedule
        let jobs = ex.filter { $0.kind == .otherJob }.count
        let custs = ex.filter { $0.kind == .customer }.count
        var parts: [String] = []
        if jobs > 0 { parts.append("move \(jobs) job\(jobs == 1 ? "" : "s")") }
        if custs > 0 { parts.append("book \(custs) customer\(custs == 1 ? "" : "s")") }
        return (parts.joined(separator: " and ").capitalizedFirst) + " to " + LawnBrosLogic.dayLabel(dayKey) + "?"
    }

    private func scheduleExtras() async {
        let ex = extrasToSchedule
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        var newJobs: [LBJob] = []
        for (i, s) in ex.enumerated() {
            if s.kind == .otherJob, let id = s.jobId, var j = lb.job(id) {
                j.date = dayKey
                await lb.saveJob(j)
            } else if s.kind == .customer, let key = s.customerKey, let c = lb.customer(key) {
                let latest = c.jobs.first
                var j = LBJob.new(customer: c.name, phone: c.phone, address: c.address,
                                  service: s.service.nilIfEmpty ?? "Lawn Mowing", date: dayKey,
                                  price: latest?.priceText ?? "", assigned: [lb.me])
                j.id = "job_\(stamp + i)"
                newJobs.append(j)
            }
        }
        if !newJobs.isEmpty { await lb.addJobs(newJobs) }
        extraIds.removeAll { id in ex.contains { $0.id == id } }
        DS.Haptics.success()
    }
}

// MARK: - Add stops

/// Pick open jobs from other days and customers to add to the route (multi-select).
struct LBRouteAddStopsSheet: View {
    let day: String
    @Binding var selected: [String]
    @State private var query = ""
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    private func matches(_ parts: [String]) -> Bool {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return true }
        let hay = parts.joined(separator: " ").lowercased()
        return words.allSatisfy { hay.contains($0) }
    }

    var body: some View {
        NavigationStack {
            let jobs = LBRouteLogic.otherJobCandidates(lb.jobs, day: day).filter { matches([$0.customer, $0.address, $0.service]) }
            let customers = LBRouteLogic.customerCandidates(lb.customers, jobs: lb.jobs, day: day).filter { matches([$0.name, $0.address] + $0.services) }
            List {
                Section {
                    if jobs.isEmpty { Text("No open jobs on other days.").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary) }
                    ForEach(Array(jobs.prefix(60))) { j in
                        pickRow(id: "job:" + j.id, title: j.customer.nilIfEmpty ?? "(no name)",
                                subtitle: [LawnBrosLogic.dayLabel(j.date), j.service, j.address.isEmpty ? "no address" : LawnBrosLogic.shortAddress(j.address)]
                                    .filter { !$0.isEmpty }.joined(separator: " · "),
                                price: j.price)
                    }
                } header: { SectionHeader(title: "Open jobs on other days") }
                .listRowBackground(DS.Palette.surface)
                Section {
                    if customers.isEmpty { Text("No other customers with an address.").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary) }
                    ForEach(Array(customers.prefix(80))) { c in
                        pickRow(id: "cust:" + c.key, title: c.name.nilIfEmpty ?? LawnBrosLogic.formatPhone(c.phone),
                                subtitle: ([c.due ? "due" : "", c.services.first ?? "", LawnBrosLogic.shortAddress(c.address)])
                                    .filter { !$0.isEmpty }.joined(separator: " · "),
                                price: c.jobs.first?.price ?? 0)
                    }
                } header: { SectionHeader(title: "Customers") } footer: {
                    Text("Customers aren't booked until you choose Schedule extras for this day.")
                }
                .listRowBackground(DS.Palette.surface)
            }
            .searchable(text: $query, prompt: "Search jobs and customers")
            .lbSheet("Add stops")
        }
    }

    private func pickRow(id: String, title: String, subtitle: String, price: Double) -> some View {
        let on = selected.contains(id)
        return Button {
            if on { selected.removeAll { $0 == id } } else { selected.append(id) }
        } label: {
            ListRow(title: title, subtitle: subtitle.nilIfEmpty,
                    symbol: on ? "checkmark.circle.fill" : "circle",
                    accent: on ? DS.Palette.accent : DS.Palette.secondary) {
                if price > 0 { RowValue(text: LawnBrosLogic.money(price)) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
