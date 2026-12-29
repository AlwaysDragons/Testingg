import SwiftUI

// forge:// links from widgets, Live Activities, Controls and Shortcuts, opened over whatever is on screen.
// forge://capture and forge://home keep their existing handling in LifeRootView; this adds:
//   forge://quickadd             Quick add sheet
//   forge://reminders            Reminders
//   forge://task/<uuid>          that to-do       forge://reminder/<uuid>  Reminders
//   forge://area/<uuid>          that area
//   forge://nutrition | gym | expense (Money area)
//   forge://workout              the workout being logged (workout Live Activity); Gym when none is running
//   forge://pay                  YMCA pay
//   forge://lawnbros             Lawn Bros        forge://lawnbros/leads   open leads
//   forge://lawnbros/lead/<key>  that Nextdoor lead
//   forge://lawnbros/quote/<id>  that website lead
//   forge://lawnbros/job/<id>    that job (job timer lives there)
//   forge://packages             Orders and packages (package Live Activity)
//   forge://concerts             Concerts from Claude Duet

/// Where a link points, parsed without touching any store (tested in WidgetActionTests).
enum DeepLinkRoute: Equatable {
    case quickAdd, reminders, task(UUID), area(UUID), nutrition, gym, workout, expense, pay, packages, concerts
    case lawnBros, lawnBrosLeads, lawnBrosLead(String), lawnBrosQuote(String), lawnBrosJob(String)

    init?(_ url: URL) {
        guard url.scheme == "forge", let host = url.host?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        let first = parts.first
        switch host {
        case "quickadd": self = .quickAdd
        case "reminders", "reminder": self = .reminders
        case "task": guard let id = first.flatMap(UUID.init(uuidString:)) else { return nil }; self = .task(id)
        case "area": guard let id = first.flatMap(UUID.init(uuidString:)) else { return nil }; self = .area(id)
        case "nutrition", "water": self = .nutrition
        case "gym": self = .gym
        case "workout": self = .workout
        case "expense", "money": self = .expense
        case "pay", "ymca": self = .pay
        case "packages", "orders": self = .packages
        case "concerts", "shows": self = .concerts
        case "lawnbros":
            // pathComponents are already percent-decoded; decoding again broke keys with a literal "%".
            let rest = parts.dropFirst().joined(separator: "/")
            switch first ?? "" {
            case "": self = .lawnBros
            case "leads": self = .lawnBrosLeads
            case "lead" where !rest.isEmpty: self = .lawnBrosLead(rest)
            case "quote" where !rest.isEmpty: self = .lawnBrosQuote(rest)
            case "job" where !rest.isEmpty: self = .lawnBrosJob(rest)
            default: self = .lawnBros
            }
        default: return nil
        }
    }
}

/// Links that arrive before the UI is up (an intent that opened the app) wait here.
@MainActor
enum WidgetDeepLinks {
    static var pending: URL?
    static let notification = Notification.Name("forge.widgetDeepLink")

    static func request(_ url: URL) {
        pending = url
        NotificationCenter.default.post(name: notification, object: url)
    }

    /// Builds a `forge://lawnbros/lead/<key>`-style URL with the key escaped.
    nonisolated static func url(_ host: String, _ path: String...) -> URL? {
        let escaped = path.map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? $0 }
        return URL(string: "forge://\(host)" + escaped.map { "/" + $0 }.joined())
    }
}

private enum DeepSheet: Identifiable {
    case quickAdd, reminders, pay, concerts, area(Area), item(Item)
    var id: String {
        switch self {
        case .quickAdd: return "quickadd"
        case .reminders: return "reminders"
        case .pay: return "pay"
        case .concerts: return "concerts"
        case .area(let a): return "area:" + a.id.uuidString
        case .item(let i): return "item:" + i.id.uuidString
        }
    }
}

@MainActor
private struct WidgetDeepLinkHandler: ViewModifier {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(ChatStore.self) private var chat
    @Environment(ReminderSync.self) private var reminderSync
    @Environment(BriefingService.self) private var briefing
    @Environment(CaptureStore.self) private var captures
    @Environment(EverydayStore.self) private var everyday
    @Environment(CalendarService.self) private var calendar
    @Environment(HabitsStore.self) private var habits
    @Environment(FocusStore.self) private var focus
    @Environment(Celebrations.self) private var celebrations
    @Environment(MeasurementStore.self) private var measurements
    @Environment(MoneyStore.self) private var money
    @Environment(SmartStore.self) private var smart
    @Environment(AdminStore.self) private var admin
    @Environment(AreaLock.self) private var areaLock
    @Environment(CloudSync.self) private var cloud
    @State private var sheet: DeepSheet?
    /// A link that needed data not loaded yet (cold launch from a widget): tried again as the store fills,
    /// for a short while only, so a link to a deleted row doesn't pop up minutes later.
    @State private var retry: (url: URL, at: Date)?

    func body(content: Content) -> some View {
        content
            .onOpenURL { open($0) }
            .onReceive(NotificationCenter.default.publisher(for: WidgetDeepLinks.notification)) { _ in takePending() }
            .onAppear { takePending() }
            .onChange(of: store.areas.count) { retryOpen() }
            .onChange(of: store.items.count) { retryOpen() }
            .sheet(item: $sheet) { s in
                destination(s)
                    .environment(store).environment(model).environment(chat).environment(reminderSync).environment(briefing)
                    .environment(captures).environment(everyday).environment(calendar).environment(habits).environment(focus)
                    .environment(celebrations).environment(measurements).environment(money).environment(smart).environment(admin)
                    .environment(areaLock).environment(cloud)
            }
    }

    private func takePending() {
        guard let url = WidgetDeepLinks.pending else { return }
        WidgetDeepLinks.pending = nil
        if url.host == "capture" { captures.open(); return }
        open(url)
    }

    private func retryOpen() {
        guard let r = retry else { return }
        guard Date().timeIntervalSince(r.at) < 30 else { retry = nil; return }
        if open(r.url, deferIfMissing: false) { retry = nil }
    }

    /// Opens what `url` points to. Returns false when its data isn't loaded (then, if asked, tries again
    /// as the store loads). Rows in a Face ID-locked area open that area instead, which asks to unlock.
    @discardableResult
    private func open(_ url: URL, deferIfMissing: Bool = true) -> Bool {
        guard let route = DeepLinkRoute(url) else { return true }
        let lb = LawnBrosStore.shared
        var found = true
        switch route {
        case .quickAdd: sheet = .quickAdd
        case .reminders: sheet = .reminders
        case .pay: sheet = .pay
        case .concerts: sheet = .concerts
        case .task(let id):
            if let item = store.items.first(where: { $0.id == id }) {
                if let a = store.area(item.areaId), !areaLock.isOpen(a) { sheet = .area(a) } else { sheet = .item(item) }
            } else { found = false }
        case .area(let id):
            if let a = store.area(id) { sheet = .area(a) } else { found = false }
        case .nutrition:
            if let a = store.areas.first(where: { $0.config["targets"] != nil }) ?? store.area(named: "Nutrition") { sheet = .area(a) } else { found = false }
        case .gym:
            if let a = store.areas.first(where: { $0.kind == "gym" }) { sheet = .area(a) } else { found = false }
        case .workout:
            // The Live Activity's tap: back to the live logger (it was minimized or the app was closed),
            // not the Gym page. The workout is restored from disk at launch, so this works on a cold start too.
            if WorkoutSession.shared.isActive {
                sheet = nil
                WorkoutSession.shared.isPresented = true
            } else if let a = store.areas.first(where: { $0.kind == "gym" }) { sheet = .area(a) } else { found = false }
        case .expense:
            // The Money area has "Add expense"; without one, Quick add understands "spent 12 on lunch".
            if let a = store.areas.first(where: { $0.kind == "finance" }) { sheet = .area(a) } else { sheet = .quickAdd }
        case .lawnBros:
            if let a = store.areas.first(where: LawnBrosView.handles) { sheet = .area(a) } else { found = false }
        case .packages:
            // Orders can be Face ID-locked: ask first (the package Live Activity hides while it's locked).
            if let a = OrdersStore.shared.area(store) {
                if areaLock.isOpen(a) { sheet = .area(a) } else { Task { if await areaLock.unlock(a) { sheet = .area(a) } } }
            } else { found = false }
        case .lawnBrosLeads, .lawnBrosLead, .lawnBrosQuote, .lawnBrosJob:
            // Locked Lawn Bros area: open the area (it asks for Face ID) rather than a customer's lead or job.
            if let a = store.areas.first(where: LawnBrosView.handles), !areaLock.isOpen(a) { sheet = .area(a); break }
            guard lb.isSignedIn else { break }
            switch route {
            case .lawnBrosLeads: lb.openRequest = .openLeads
            case .lawnBrosLead(let key): lb.openRequest = .nextdoor(key)
            case .lawnBrosQuote(let id): lb.openRequest = .quote(id)
            case .lawnBrosJob(let id): lb.openRequest = .job(id)
            default: break
            }
        }
        if !found && deferIfMissing { retry = (url, Date()) }
        return found
    }

    @ViewBuilder
    private func destination(_ s: DeepSheet) -> some View {
        switch s {
        case .quickAdd: QuickAddSheet()
        case .reminders: NavigationStack { RemindersView() }
        case .pay: NavigationStack { PaycheckView() }
        case .concerts: NavigationStack { ConcertsView() }
        case .item(let item): NavigationStack { ItemDetailView(item: item) }
        case .area(let a):
            NavigationStack {
                if LawnBrosView.handles(a) { LawnBrosView(area: a) } else if OrdersView.handles(a) { OrdersView() } else { AreaDetailView(area: a) }
            }
        }
    }
}

extension View {
    /// Opens the screens widgets, Live Activities, Controls and Shortcuts link to (`forge://…`).
    func widgetDeepLinks() -> some View { modifier(WidgetDeepLinkHandler()) }
}
