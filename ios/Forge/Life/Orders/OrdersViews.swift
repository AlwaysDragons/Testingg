import SwiftUI
import UIKit

// The Orders page (Home "Packages" widget, Settings → Orders, or the Orders area), an order's detail,
// the add/edit sheet and Settings → Orders.

extension PackageStatus {
    /// Color only for meaning: delivered positive, a problem warning, out for delivery the accent.
    var color: Color {
        switch self {
        case .delivered: return DS.Palette.positive
        case .exception: return DS.Palette.warning
        case .outForDelivery: return DS.Palette.accent
        default: return DS.Palette.secondary
        }
    }

    var symbol: String {
        switch self {
        case .ordered: return "bag"
        case .processing: return "shippingbox"
        case .shipped: return "box.truck"
        case .outForDelivery: return "box.truck.badge.clock"
        case .delivered: return "checkmark.circle"
        case .exception: return "exclamationmark.triangle"
        case .cancelled: return "xmark.circle"
        }
    }
}

enum OrderLinks {
    /// The email in Gmail (web link; opens the Gmail app when it's installed).
    static func gmail(_ messageId: String) -> URL? {
        URL(string: "https://mail.google.com/mail/u/0/#all/" + GmailClient.pathSafe(messageId))
    }
}

// MARK: - Orders page

@MainActor
struct OrdersView: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(AreaLock.self) private var areaLock

    @State private var showAdd = false
    @State private var showSettings = false
    @State private var showArchived = false
    @State private var confirmDelete: TrackedOrder?

    private var orders: OrdersStore { OrdersStore.shared }
    private var accent: Color { orders.area(store).map { DS.Palette.area(for: $0) } ?? DSArea.custom.color }

    /// The "Orders" area (any case) opens this page instead of the generic area detail.
    static func handles(_ area: Area) -> Bool {
        area.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(OrdersStore.areaName) == .orderedSame
    }

    var body: some View {
        Group {
            if let a = orders.area(store), !areaLock.isOpen(a) {
                EmptyState(symbol: "lock", title: "\(a.name) is locked", actionTitle: "Unlock") { Task { _ = await areaLock.unlock(a) } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task { _ = await areaLock.unlock(a) }
            } else {
                content
            }
        }
        .dsScreen()
        .navigationTitle("Packages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(isPresented: $showAdd) { OrderEditSheet(existing: nil) }
        .navigationDestination(isPresented: $showSettings) { OrdersSettingsView(showsPageLink: false) }
        .confirmationDialog("Delete this order? This can't be undone.", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let o = confirmDelete { Task { await orders.delete(o, store: store) } }
                confirmDelete = nil
            }
        }
    }

    private var content: some View {
        let all = orders.orders(store)
        let s = PackagesSummary.build(all)
        return List {
            if all.isEmpty {
                Section {
                    DSEmptyState(symbol: "shippingbox", title: "No packages yet",
                                 message: GmailAuth.shared.isConnected ? "Find orders and tracking numbers in your Gmail, or add a tracking number."
                                                                       : "Add a tracking number, or connect Gmail in Settings to find orders automatically.",
                                 color: accent,
                                 actionTitle: GmailAuth.shared.isConnected ? "Scan Gmail" : "Add tracking number") {
                        if GmailAuth.shared.isConnected { scan() } else { showAdd = true }
                    }
                    if GmailAuth.shared.isConnected {
                        Button("Add tracking number") { showAdd = true }
                            .font(DS.Typo.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
            section("Arriving today", s.arrivingToday)
            section("In transit", s.inTransit)
            section("Processing", s.processing)
            section("Delivered", s.deliveredRecently)
            if !s.archived.isEmpty {
                Section {
                    Button {
                        withAnimation(DS.Motion.quick) { showArchived.toggle() }
                    } label: {
                        ListRow(title: "Archived", subtitle: SiriSpeech.count(s.archived.count, "order"), symbol: "archivebox") {
                            Image(systemName: showArchived ? "chevron.up" : "chevron.down").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    if showArchived { ForEach(s.archived) { row($0) } }
                }
                .listRowBackground(DS.Palette.surface)
            }
            Section {
                EmptyView()
            } footer: {
                if let line = footerLine { Text(line).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
            }
        }
        .scrollContentBackground(.hidden)
        .refreshable {
            if GmailAuth.shared.isConnected { await orders.scanGmail(store: store, model: model) }
            await orders.refreshTracking(store: store, force: true)
        }
    }

    private var footerLine: String? {
        if orders.isScanning { return "Reading Gmail…" }
        if orders.isTracking { return "Checking USPS…" }
        var parts: [String] = []
        if let note = orders.lastScanNote { parts.append(note) }
        if let e = orders.lastTrackingError { parts.append(e) }
        // Always say when Gmail was last read, so an old note never looks current.
        if let d = orders.lastScanAttempt ?? orders.lastScan { parts.append("Gmail checked " + Summaries.relative(d, now: Date())) }
        if let d = orders.lastTrack, USPSTracker.shared.isConfigured { parts.append("USPS checked " + Summaries.relative(d, now: Date())) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder private func section(_ title: String, _ list: [TrackedOrder]) -> some View {
        if !list.isEmpty {
            Section {
                ForEach(list) { row($0) }
            } header: { SectionHeader(title: title) }
            .listRowBackground(DS.Palette.surface)
        }
    }

    private func row(_ o: TrackedOrder) -> some View {
        NavigationLink { OrderDetailView(orderId: o.id) } label: { OrderRow(order: o) }
            .swipeActions(edge: .leading) {
                if o.status != .delivered {
                    Button("Delivered", systemImage: "checkmark") { DS.Haptics.success(); Task { await orders.markDelivered(o, store: store) } }
                        .tint(DS.Palette.positive)
                }
            }
            .swipeActions(edge: .trailing) {
                Button(o.archived ? "Unarchive" : "Archive", systemImage: "archivebox") {
                    Task { await orders.setArchived(o, !o.archived, store: store) }
                }
            }
            .contextMenu { OrderMenu(order: o, confirmDelete: { confirmDelete = o }) }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if GmailAuth.shared.isConnected { Button("Scan Gmail", systemImage: "envelope") { scan() } }
                if USPSTracker.shared.isConfigured {
                    Button("Refresh USPS tracking", systemImage: "arrow.clockwise") {
                        Task { await orders.refreshTracking(store: store, force: true) }
                    }
                }
                Button("Settings", systemImage: "gearshape") { showSettings = true }
            } label: { Image(systemName: "ellipsis").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }
            .accessibilityLabel("Package options")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { showAdd = true } label: { Image(systemName: "plus").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }
                .accessibilityLabel("Add tracking number")
        }
    }

    private func scan() {
        Task { await orders.scanGmail(store: store, model: model) }
    }
}

/// Merchant + items, carrier and the last 4 of the tracking number, ETA or delivered date; status pill on the right.
@MainActor
struct OrderRow: View {
    let order: TrackedOrder
    var now = Date()

    var body: some View {
        ListRow(title: PackagesSummary.name(order), subtitle: subtitle, symbol: order.status.symbol, accent: order.status.color) {
            DSChip(order.status.title, color: order.status.color)
        }
    }

    private var subtitle: String? {
        var parts: [String] = []
        let known: String? = order.carrier == .unknown || order.carrier == .other ? nil : order.carrier.title
        let carrierPart = [known, order.trackingTail].compactMap { $0 }.joined(separator: " ")
        if !carrierPart.isEmpty { parts.append(carrierPart) }
        let cal = Calendar.current
        if order.status == .delivered, let d = order.deliveredAt {
            parts.append("Delivered " + PackagesSummary.dayWord(d, now: now, calendar: cal))
        } else if let eta = order.eta, !order.status.isFinal {
            parts.append("ETA " + PackagesSummary.dayWord(eta, now: now, calendar: cal))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Track, mark delivered, archive, delete: the long-press menu and the detail's toolbar menu.
@MainActor
struct OrderMenu: View {
    let order: TrackedOrder
    var edit: (() -> Void)? = nil
    let confirmDelete: () -> Void
    @Environment(LifeStore.self) private var store
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let url = CarrierLinks.url(carrier: order.carrier, tracking: order.trackingNumber, orderNumber: order.orderNumber) {
            Button("Track on \(order.carrier.title)", systemImage: "safari") { openURL(url) }
        }
        if let t = order.trackingNumber {
            Button("Copy tracking number", systemImage: "doc.on.doc") { UIPasteboard.general.string = t; DS.Haptics.success() }
        }
        if let edit { Button("Edit", systemImage: "pencil") { edit() } }
        if order.status != .delivered {
            Button("Mark delivered", systemImage: "checkmark.circle") { Task { await OrdersStore.shared.markDelivered(order, store: store) } }
        }
        Button(order.archived ? "Unarchive" : "Archive", systemImage: "archivebox") {
            Task { await OrdersStore.shared.setArchived(order, !order.archived, store: store) }
        }
        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete() }
    }
}

// MARK: - Detail

@MainActor
struct OrderDetailView: View {
    let orderId: UUID
    @Environment(LifeStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var confirmDelete = false

    private var order: TrackedOrder? { OrdersStore.shared.orders(store).first { $0.id == orderId } }

    var body: some View {
        Group {
            if let o = order { content(o) } else {
                EmptyState(symbol: "shippingbox", title: "This order was removed").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .dsScreen()
        .navigationTitle(order.map { $0.merchant.isEmpty ? "Package" : $0.merchant } ?? "Package")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editing) { if let o = order { OrderEditSheet(existing: o) } }
        .confirmationDialog("Delete this order? This can't be undone.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let o = order { Task { await OrdersStore.shared.delete(o, store: store); dismiss() } }
            }
        }
    }

    private func content(_ o: TrackedOrder) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    DSChip(o.status.title, symbol: o.status.symbol, color: o.status.color)
                    Text(o.items.isEmpty ? PackagesSummary.name(o) : o.items.joined(separator: ", "))
                        .font(DS.Typo.bodyEmphasis)
                    Text(PackagesSummary.statusLine(o) + (o.statusDetail.map { " · " + $0 } ?? ""))
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
                .padding(.vertical, DS.Space.xs)
                if let url = CarrierLinks.url(carrier: o.carrier, tracking: o.trackingNumber, orderNumber: o.orderNumber) {
                    Button("Track on \(o.carrier.title)") { openURL(url) }
                        .buttonStyle(DSButtonStyle(kind: .primary))
                        .listRowInsets(EdgeInsets(top: DS.Space.s, leading: DS.Space.m, bottom: DS.Space.s, trailing: DS.Space.m))
                }
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                if let t = o.trackingNumber { copyRow("Tracking number", t) }
                if let n = o.orderNumber { copyRow("Order number", n) }
                if o.carrier != .unknown { ListRow(title: "Carrier") { RowValue(text: o.carrier.title) } }
                if let d = o.orderedAt { ListRow(title: "Ordered") { RowValue(text: d.formatted(date: .abbreviated, time: .omitted)) } }
                if let d = o.deliveredAt, o.status == .delivered {
                    ListRow(title: "Delivered") { RowValue(text: d.formatted(date: .abbreviated, time: .shortened)) }
                } else if let eta = o.eta {
                    ListRow(title: "Expected") { RowValue(text: eta.formatted(date: .abbreviated, time: .omitted)) }
                }
            } header: { SectionHeader(title: "Details") }
            .listRowBackground(DS.Palette.surface)

            if !o.events.isEmpty {
                Section {
                    ForEach(Array(o.events.enumerated()), id: \.offset) { _, e in
                        ListRow(title: e.text, subtitle: e.date.formatted(date: .abbreviated, time: .shortened), symbol: e.status.symbol, accent: e.status.color)
                    }
                } header: { SectionHeader(title: "Timeline") }
                .listRowBackground(DS.Palette.surface)
            }

            if !o.gmailMessageIds.isEmpty {
                Section {
                    ForEach(Array(o.gmailMessageIds.enumerated()), id: \.offset) { i, id in
                        Button {
                            if let url = OrderLinks.gmail(id) { openURL(url) }
                        } label: {
                            ListRow(title: o.gmailMessageIds.count == 1 ? "Open in Gmail" : "Email \(i + 1)", symbol: "envelope")
                        }
                        .buttonStyle(.plain)
                    }
                } header: { SectionHeader(title: "From your email") }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .refreshable { await OrdersStore.shared.refreshTracking(store: store, force: true, only: [o.id]) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    OrderMenu(order: o, edit: { editing = true }, confirmDelete: { confirmDelete = true })
                } label: { Image(systemName: "ellipsis").frame(minWidth: DS.Layout.minTouch, minHeight: DS.Layout.minTouch) }
                .accessibilityLabel("Order options")
            }
        }
    }

    /// Tap (or long-press → Copy) copies the number.
    private func copyRow(_ title: String, _ value: String) -> some View {
        Button {
            UIPasteboard.general.string = value
            DS.Haptics.success()
        } label: {
            ListRow(title: title, subtitle: value) {
                Image(systemName: "doc.on.doc").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Copies it")
        .contextMenu { Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = value } }
    }
}

// MARK: - Add / edit

@MainActor
struct OrderEditSheet: View {
    let existing: TrackedOrder?
    @Environment(LifeStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var number = ""
    @State private var orderNumber = ""
    @State private var merchant = ""
    @State private var items = ""
    @State private var carrier: PackageCarrier? = nil
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var detected: PackageCarrier { TrackingNumbers.carrier(for: number) }
    private var isTracking: Bool { detected != .unknown || !TrackingNumbers.find(in: number).isEmpty }

    private var canSave: Bool {
        let n = number.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        if existing != nil { return !n.isEmpty || !orderNumber.trimmingCharacters(in: .whitespaces).isEmpty || !m.isEmpty }
        return isTracking || (!n.isEmpty && !m.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(numberTitle, text: $number, prompt: Text.dsPrompt(numberPrompt))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .focused($focused)
                    if existing != nil {
                        TextField("Order number", text: $orderNumber, prompt: Text.dsPrompt("Order number"))
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                } footer: { Text(hint) }
                Section {
                    TextField("Store", text: $merchant, prompt: Text.dsPrompt("Store (needed for an order number)"))
                    TextField("Items", text: $items, prompt: Text.dsPrompt("What's in it (optional, comma separated)"))
                    Picker("Carrier", selection: $carrier) {
                        Text(automaticTitle).tag(PackageCarrier?.none)
                        ForEach(PackageCarrier.allCases.filter { $0 != .unknown }) { c in Text(c.title).tag(PackageCarrier?.some(c)) }
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(DS.Palette.critical).font(DS.Typo.caption) }
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle(existing == nil ? "Add package" : "Edit order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!canSave || saving)
                }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium, .large])
    }

    private var numberTitle: String { existing == nil ? "Tracking or order number" : "Tracking number" }
    private var numberPrompt: String { existing == nil ? "Paste a tracking or order number" : "Tracking number" }
    private var automaticTitle: String { detected == .unknown ? "Automatic" : "Automatic (\(detected.title))" }

    private var hint: String {
        let n = number.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { return "Carrier is detected from the number: USPS, UPS, FedEx, DHL or Amazon." }
        if isTracking { return "Looks like \(detected == .unknown ? "a tracking number" : detected.title)." }
        return existing == nil ? "Not a tracking number: saved as an order number for the store below." : "Not a known tracking format; it's kept as typed."
    }

    private func load() {
        if let o = existing {
            number = o.trackingNumber ?? ""
            orderNumber = o.orderNumber ?? ""
            merchant = o.merchant
            items = o.items.joined(separator: ", ")
            carrier = o.carrier == .unknown ? nil : o.carrier
        } else {
            focused = true
            // A copied tracking number fills itself in.
            if UIPasteboard.general.hasStrings, let s = UIPasteboard.general.string, s.count < 60,
               TrackingNumbers.carrier(for: s) != .unknown { number = s.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    private func save() {
        saving = true
        Task {
            let ok: Bool
            if var o = existing {
                let n = TrackingNumbers.stripZipPrefix(TrackingNumbers.normalize(number))
                o.trackingNumber = n.isEmpty ? nil : n
                let on = orderNumber.trimmingCharacters(in: .whitespacesAndNewlines)
                o.orderNumber = on.isEmpty ? nil : on
                o.merchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
                o.items = items.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let auto = n.isEmpty ? o.carrier : TrackingNumbers.carrier(for: n)
                o.carrier = carrier ?? (auto == .unknown ? o.carrier : auto)
                if o.trackingNumber != nil, o.status.rank < PackageStatus.shipped.rank { o.apply(status: .shipped, at: Date(), text: "Added tracking number") }
                o.lastUpdated = Date()
                ok = await OrdersStore.shared.save([o], store: store)
            } else {
                ok = await OrdersStore.shared.addManual(input: number, merchant: merchant, items: items, carrier: carrier, store: store)
            }
            saving = false
            if ok { DS.Haptics.success(); dismiss() } else { error = store.lastError ?? "Couldn't save. Sign in to sync orders." }
        }
    }
}

// MARK: - Settings → Orders

@MainActor
struct OrdersSettingsView: View {
    var showsPageLink = true
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var secret = ""
    @State private var testResult: String?
    @State private var testing = false
    @State private var saved = false

    var body: some View {
        @Bindable var orders = OrdersStore.shared
        Form {
            if showsPageLink {
                Section {
                    NavigationLink { OrdersView() } label: { ListRow(title: "Packages", subtitle: summaryLine, symbol: "shippingbox") }
                }
                .listRowBackground(DS.Palette.surface)
            }
            Section {
                ListRow(title: "Gmail", subtitle: GmailAuth.shared.statusLine, symbol: "envelope")
                Toggle("Scan Gmail when the app opens", isOn: $orders.autoScan)
                    .disabled(!GmailAuth.shared.isConnected)
                if GmailAuth.shared.isConnected {
                    Button(orders.isScanning ? "Reading Gmail…" : "Scan Gmail now") {
                        Task { await orders.scanGmail(store: store, model: model) }
                    }
                    .disabled(orders.isScanning)
                } else {
                    NavigationLink("Connect Gmail") { GmailSettingsView() }
                }
            } header: { SectionHeader(title: "Email") } footer: {
                Text(orders.lastScanNote ?? "Reads order, shipping and delivery emails (last 45 days the first time). Emails are only read, never changed or sent. With your Claude key, each order email is also read by Claude for the store and items.")
            }
            .listRowBackground(DS.Palette.surface)

            Section {
                Toggle("Out for delivery and delivered alerts", isOn: $orders.alertsOn)
            } footer: { Text("Uses your notification setting and quiet hours.") }
            .listRowBackground(DS.Palette.surface)

            Section {
                if saved {
                    ListRow(title: "USPS keys", subtitle: testResult ?? "Saved ••••\(USPSTracker.shared.consumerKey.suffix(4))", symbol: "key") {
                        if testing { ProgressView().controlSize(.small) } else {
                            Button("Test") {
                                testing = true
                                Task { testResult = await USPSTracker.shared.verify(); testing = false }
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                    .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { remove() } }
                    .swipeActions { Button("Remove", role: .destructive) { remove() } }
                } else {
                    SecureField("Consumer key", text: $key, prompt: Text.dsPrompt("Consumer key"))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Consumer secret", text: $secret, prompt: Text.dsPrompt("Consumer secret"))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Save") {
                        USPSTracker.shared.save(key: key, secret: secret)
                        key = ""; secret = ""
                        saved = USPSTracker.shared.isConfigured
                        DS.Haptics.success()
                        Task { await orders.refreshTracking(store: store, force: true) }
                    }
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || secret.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: { SectionHeader(title: "USPS tracking (optional)") } footer: {
                Text("Live USPS status for your packages. Create a free app at developer.usps.com (Apps → Add app), then paste its consumer key and secret. Stored in the Keychain on this phone only. UPS, FedEx, DHL and Amazon update from your emails and open on the carrier's site.")
            }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Orders")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { saved = USPSTracker.shared.isConfigured }
    }

    private var summaryLine: String {
        let s = OrdersStore.shared.summary(store)
        if s.activeCount == 0 { return "Nothing on the way" }
        return "\(s.activeCount) on the way"
    }

    private func remove() {
        USPSTracker.shared.clear()
        saved = false
        testResult = nil
    }
}

#Preview("Orders row") {
    List {
        OrderRow(order: TrackedOrder(id: UUID(), merchant: "Amazon", items: ["Headphones"], trackingNumber: "TBA123456789012",
                                     carrier: .amazon, status: .outForDelivery, lastUpdated: Date()))
        OrderRow(order: TrackedOrder(id: UUID(), merchant: "", trackingNumber: "9400111899223197428490", carrier: .usps,
                                     status: .shipped, eta: Date().addingTimeInterval(2 * 86_400), lastUpdated: Date()))
    }
}
