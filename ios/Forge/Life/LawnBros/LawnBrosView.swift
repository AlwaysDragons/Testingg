import SwiftUI

/// The Lawn Bros admin, rebuilt natively: Today, Leads, Jobs, Customers, Money, plus Send a quote.
/// Opened from the Lawn Bros area card on Home. Everything reads and writes the same Apps Script
/// backend as lawnbros.org/admin, so both stay in step.
struct LawnBrosView: View {
    let area: Area
    @State private var tab: LBTab = .today
    @State private var query = ""
    @State private var sheet: LBSheet?
    @State private var confirmSignOut = false
    @State private var showArea = false
    @State private var showJunk = false
    @State private var showSeasonReview = false
    /// The quick before / after camera (LawnBrosJobPhotoViews).
    @State private var camera: LBCameraMode?

    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }
    private var accent: Color { DS.Palette.area(for: area) }

    /// "Lawn Bros" (any case) gets this screen instead of the generic area detail.
    static func handles(_ area: Area) -> Bool {
        area.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Lawn Bros") == .orderedSame
    }

    var body: some View {
        Group {
            if lb.isSignedIn {
                content
            } else {
                LawnBrosPINView(area: area, accent: accent)
            }
        }
        .navigationTitle(area.name)
        .navigationBarTitleDisplayMode(.inline)
        .lbPaidPrompt()   // "Paid? Cash / Venmo / Not yet" after a job is marked done
        .navigationDestination(isPresented: $showArea) { AreaDetailView(area: area) }
        .navigationDestination(isPresented: $showJunk) { JunkReviewView() }
        .navigationDestination(isPresented: $showSeasonReview) { SeasonPlanReviewView() }
        .duplicateLinkSync()   // linked season tasks follow their reminders' dates and done state
        .alert("Lawn Bros", isPresented: Binding(get: { lb.notice != nil }, set: { if !$0 { lb.notice = nil } })) {
            Button("OK", role: .cancel) { lb.notice = nil }
        } message: { Text(lb.notice ?? "") }
    }

    private var content: some View {
        List {
            Section {
                LBTabRow(tab: $tab, accent: accent)   // scrolls, so "Customers" never truncates
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: DS.Space.s, leading: DS.Space.xs, bottom: 0, trailing: DS.Space.xs))
            } footer: {
                if !lb.syncLabel.isEmpty {
                    Text(lb.syncLabel).font(DS.Typo.caption)
                        .foregroundStyle(lb.sync == .offline ? DS.Palette.warning : DS.Palette.secondary)
                        .accessibilityLabel("Sync status: \(lb.syncLabel)")
                }
            }
            if !lb.hasData && lb.sync == .loading {
                Section { ProgressView("Loading Lawn Bros").frame(maxWidth: .infinity) }.listRowBackground(DS.Palette.surface)
            } else {
                if tab == .leads || tab == .jobs || tab == .customers {
                    LBRecentSection(query: query, open: open)   // Recent people, or matches from every list (LawnBrosRecentViews)
                }
                switch tab {
                case .today: LBTodaySections(accent: accent, tab: $tab, open: open)
                case .leads: LBLeadsSections(query: query, accent: accent, open: open)
                case .jobs: LBJobsSections(query: query, accent: accent, open: open)
                case .customers: LBCustomersSections(query: query, accent: accent, open: open)
                case .money: LBMoneySections(accent: accent, open: open)
                case .social: LBSocialSections(query: query, accent: accent, open: open)   // LawnBrosSocialViews
                }
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search Lawn Bros")
        .refreshable { await lb.refresh(force: true) }
        .task { await lb.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("New job", systemImage: "calendar.badge.plus") { open(.editJob(LBJob.new(date: LawnBrosLogic.addDays(lb.today, 0), assigned: [lb.who.isEmpty ? "raoul" : lb.who]), isNew: true)) }
                    Button("Add lead", systemImage: "person.badge.plus") { open(.addLead) }
                    Button("Send a quote", systemImage: "dollarsign") { open(.sendQuote(nil)) }
                    Button("Before / after photos", systemImage: "camera") { camera = .job(LBJobPhotoLogic.defaultJob(lb.jobs, today: lb.today)) }
                    Button("Route day", systemImage: "map") { open(.routeDay) }
                    Button("Log social post", systemImage: "megaphone") { open(.addSocialPost) }
                } label: { Image(systemName: "plus").fontWeight(DS.symbolWeight) }
                .accessibilityLabel("Add")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Job photos", systemImage: "photo.on.rectangle") { open(.jobPhotos) }
                    Button("Reviews", systemImage: "star") { open(.reviews) }
                    Button("Availability", systemImage: "person.crop.circle.badge.checkmark") { open(.availability) }
                    Button("Clean up leads", systemImage: "checklist.unchecked") { open(.cleanupLeads) }
                    Button("Review junk and test leads", systemImage: "testtube.2") { showJunk = true }
                    Button("Season plan vs Reminders", systemImage: "leaf") { showSeasonReview = true }
                    Button("Area items and to-dos", systemImage: "checklist") { showArea = true }
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await lb.refresh(force: true) } }
                    Toggle(isOn: Binding(get: { lb.alertsOn }, set: { lb.alertsOn = $0 })) { Label("Lead alerts", systemImage: "bell") }
                    Button("Sign out of Lawn Bros", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { confirmSignOut = true }
                } label: { Image(systemName: "ellipsis").fontWeight(DS.symbolWeight) }
                .accessibilityLabel("More")
            }
        }
        .confirmationDialog("Sign out of Lawn Bros on this phone?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                LBRecents.shared.clear()   // the Recent row is per sign-in
                Task { await lb.signOut() }
            }
        } message: {
            if !lb.pending.isEmpty {
                Text("Not on the sheet yet: \(SiriSpeech.count(lb.pending.count, "change")). Signing out now loses them. Get signal and wait for “Synced” first.")
            }
        }
        .sheet(item: $sheet) { s in
            LBSheetView(sheet: s, accent: accent).tint(accent)
        }
        .fullScreenCover(item: $camera) { LBJobCameraFlow(mode: $0) }
    }

    private func open(_ s: LBSheet) { sheet = s }
}

enum LBTab: String, CaseIterable, Identifiable {
    case today = "Today", leads = "Leads", jobs = "Jobs", customers = "Customers", money = "Money", social = "Social"
    var id: String { rawValue }
}

/// Every sheet the section opens.
enum LBSheet: Identifiable {
    case job(String)
    case editJob(LBJob, isNew: Bool)
    case quote(String)
    case nextdoor(String)
    case customer(String)
    case addLead
    case sendQuote(LBQuoteCustomer?)
    case reviews
    case availability
    case cleanupLeads
    /// Open Nextdoor and new website leads (a lead alert for several leads opens this).
    case openLeads
    /// A day's jobs in driving order (Route day).
    case routeDay
    /// Lawn Bros → Social: one logged post, or log a new one (LawnBrosSocialViews).
    case socialPost(UUID)
    case addSocialPost
    /// Before / after and quote photos by job (LawnBrosJobPhotoViews).
    case jobPhotos

    var id: String {
        switch self {
        case .job(let i): return "job:" + i
        case .editJob(let j, _): return "edit:" + j.id
        case .quote(let i): return "quote:" + i
        case .nextdoor(let k): return "nd:" + k
        case .customer(let k): return "cust:" + k
        case .addLead: return "addLead"
        case .sendQuote: return "sendQuote"
        case .reviews: return "reviews"
        case .availability: return "availability"
        case .cleanupLeads: return "cleanupLeads"
        case .openLeads: return "openLeads"
        case .routeDay: return "routeDay"
        case .socialPost(let i): return "social:" + i.uuidString
        case .addSocialPost: return "addSocialPost"
        case .jobPhotos: return "jobPhotos"
        }
    }
}

struct LBSheetView: View {
    let sheet: LBSheet
    let accent: Color

    var body: some View {
        switch sheet {
        case .job(let id): LBJobSheet(jobId: id, accent: accent)
        case .editJob(let j, let isNew): LBJobEditor(job: j, isNew: isNew)
        case .quote(let id): LBWebLeadSheet(quoteId: id, accent: accent)
        case .nextdoor(let key): LBNextdoorSheet(leadKey: key, accent: accent)
        case .customer(let key): LBCustomerSheet(customerKey: key, accent: accent)
        case .addLead: LBAddLeadSheet()
        case .sendQuote(let c): LBQuoteBuilder(customer: c, accent: accent)
        case .reviews: LBReviewsSheet(accent: accent)
        case .availability: LBAvailabilitySheet(accent: accent)
        case .cleanupLeads: LBCleanupLeadsSheet()
        case .openLeads: LBOpenLeadsSheet(accent: accent)
        case .routeDay: LBRouteDaySheet(accent: accent)
        case .socialPost(let i): LBSocialPostSheet(postId: i, accent: accent)
        case .addSocialPost: LBSocialAddSheet()
        case .jobPhotos: LBJobPhotosSheet(accent: accent)
        }
    }
}

// MARK: - PIN sign-in

/// Sign in with the same PIN as the web admin. The PIN goes only to the server and is never kept.
struct LawnBrosPINView: View {
    let area: Area
    let accent: Color
    @State private var pickWho = ""
    @State private var pin = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    var body: some View {
        ScrollView {
            VStack(spacing: DS.Space.l) {
                VStack(spacing: DS.Space.s) {
                    Image(systemName: "lock").font(.title2.weight(DS.symbolWeight)).foregroundStyle(accent)
                    Text("Sign in to Lawn Bros").font(DS.Typo.title)
                    Text("Use your admin PIN. It stays signed in on this phone until you sign out.")
                        .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).multilineTextAlignment(.center)
                }
                .padding(.top, DS.Space.xl)
                Picker("Who", selection: $pickWho) {
                    Text("Anyone").tag("")
                    ForEach(LBConst.team) { Text($0.label).tag($0.id) }
                }
                .pickerStyle(.segmented)
                SecureField("PIN", text: $pin)
                    .keyboardType(.numberPad)
                    .textContentType(.password)
                    .focused($focused)
                    .dsField()
                    .onSubmit(signIn)
                if let error {
                    Text(error).font(DS.Typo.caption).foregroundStyle(DS.Palette.critical)
                }
                Button(action: signIn) {
                    if busy { ProgressView().tint(.white) } else { Text("Sign in") }
                }
                .buttonStyle(PrimaryButtonStyle(accent: accent))
                .disabled(busy || pin.isEmpty)
                NavigationLink { AreaDetailView(area: area) } label: {
                    Text("Area items and to-dos").font(DS.Typo.caption)
                }
            }
            .padding(DS.Space.m)
        }
        .dsScreen()
        .onAppear { focused = true }
    }

    private func signIn() {
        guard !busy else { return }
        busy = true
        error = nil
        let entered = pin
        pin = ""   // never kept, even in view state
        Task {
            error = await lb.signIn(who: pickWho, pin: entered)
            busy = false
            if error == nil { DS.Haptics.success() }
        }
    }
}
