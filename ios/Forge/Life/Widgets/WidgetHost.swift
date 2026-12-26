import EventKit
import SwiftUI
import UIKit

// The live side of every Home widget: reads the stores already loaded, builds the snapshot, picks the
// empty/loading/stale state, and carries out the in-place actions (light haptic, instant UI, Undo).
// Texts, calls and quotes open prefilled; nothing is sent automatically. Hevy is only opened, never written.

/// Full pages a widget opens (pushed by Home).
enum WidgetRoute: Hashable {
    case reminders, lawnBros, paycheck, people, inbox, cloud
    case area(UUID)
}

/// Long-press menu entries Home provides (resize, configure, hide). Nil in previews and the gallery.
struct WidgetMenuHandlers {
    var resize: (ForgeWidgetSize) -> Void
    var configure: () -> Void
    var hide: () -> Void
    var editHome: () -> Void
}

/// The suggestion the Assistant widget shows, cached on this phone for a few hours.
@Observable
@MainActor
final class AssistantWidgetModel {
    static let shared = AssistantWidgetModel()
    private static let key = "home.assistant"
    private static let maxAge: TimeInterval = 3 * 3600

    private(set) var suggestion: AssistantSuggestion?
    private(set) var phase: WidgetPhase = .ready

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let s = try? JSONDecoder().decode(AssistantSuggestion.self, from: data),
           Date().timeIntervalSince(s.fetchedAt) < Self.maxAge {
            suggestion = s
        }
    }

    func set(_ s: AssistantSuggestion?) {
        suggestion = s
        if let s, let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: Self.key) }
        else { UserDefaults.standard.removeObject(forKey: Self.key) }
    }

    /// Asks the existing `next_action` task for one suggestion (only when tapped, never on every visit).
    func load(client: SupabaseClient?, deviceContext: String?) async {
        guard let client else { phase = .error("Sign in to get suggestions"); return }
        phase = .loading
        var params: [String: JSONValue] = [:]
        if let deviceContext { params["device_context"] = .string(deviceContext) }
        do {
            let r = try await AgentClient(supabase: client).task("next_action", params: params, as: NextAction.self).result
            set(AssistantSuggestion(title: r.action.title, why: r.why, itemId: r.action.itemId, area: r.action.area,
                                    minutes: r.action.minutes, fetchedAt: Date()))
            phase = .ready
        } catch {
            phase = .error(ChatStore.friendly(error))
        }
    }

    func clearError() { if case .error = phase { phase = .ready } }
}

private enum WidgetSheet: Identifiable {
    case snooze(WidgetTask)
    case addToGap(Date)
    case logTime(LogTarget)
    case logMeal(Area)

    var id: String {
        switch self {
        case .snooze(let t): return "snooze:" + t.id
        case .addToGap(let d): return "gap:\(d.timeIntervalSince1970)"
        case .logTime(let t): return "log:" + t.person
        case .logMeal(let a): return "meal:" + a.id.uuidString
        }
    }
}

/// Holds a value written inside a store closure (the new row's id, for Undo).
private final class Captured<T> { var value: T? }

struct WidgetHost: View {
    let spec: ForgeWidgetSpec
    /// What the Right now card already shows (left out here).
    var covered: Set<String> = []
    /// Gallery/editor previews: real data, no actions.
    var isPreview = false
    /// Changes every minute on Home (TimelineView), so time-based widgets redraw; the actual time is read live.
    var clock: Date? = nil
    var open: (WidgetRoute) -> Void = { _ in }
    var menu: WidgetMenuHandlers? = nil

    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(CloudSync.self) private var cloud
    @Environment(CalendarService.self) private var calendar
    @Environment(CaptureStore.self) private var captures
    @Environment(HabitsStore.self) private var habits
    @Environment(FocusStore.self) private var focus
    @Environment(MoneyStore.self) private var money
    @Environment(AdminStore.self) private var admin
    @Environment(EverydayStore.self) private var everyday
    @Environment(ChatStore.self) private var chat
    @Environment(AreaLock.self) private var areaLock
    @Environment(WidgetUndo.self) private var undo: WidgetUndo?
    @Environment(\.openURL) private var openURL
    @Environment(\.selectTab) private var selectTab

    @State private var doneTasks: Set<String> = []
    @State private var doneHabits: Set<UUID> = []
    @State private var sheet: WidgetSheet?
    @State private var pickedDate = Date()
    @State private var gapTitle = ""

    private var now: Date { Date() }
    private var cal: Calendar { .current }
    private var accent: Color { spec.accentColor }
    private var shown: [ForgeWidgetAction] { spec.settings.shownActions(for: spec.kind) }
    private var metric: String? { spec.settings.metric(for: spec.kind) }

    var body: some View {
        content
            .allowsHitTesting(!isPreview)
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .onTapGesture { guard !isPreview else { return }; DS.Haptics.tap(); openPage() }
            .accessibilityAction(named: "Open") { openPage() }
            .contextMenu { if !isPreview { contextMenu } }
            .sheet(item: $sheet) { sheetView($0) }
    }

    // MARK: Content per kind

    /// Snapshots and the empty/content decision, shared with Home's grid (`WidgetSources`).
    private var sources: WidgetSources {
        WidgetSources(store: store, model: model, cloud: cloud, calendar: calendar, habits: habits, money: money, admin: admin,
                      captures: captures, focus: focus, areaLock: areaLock, now: now, cal: cal)
    }

    /// Body when there's content, else the one-tap setup or the small calm card (the grid gives it one small cell).
    @ViewBuilder private var content: some View {
        let choice = sources.choice(spec, covered: covered)
        if case .content = choice {
            kindBody
        } else {
            WidgetEmptyCard(kind: spec.kind, accent: accent, choice: choice, send: handle)
        }
    }

    @ViewBuilder private var kindBody: some View {
        switch spec.kind {
        case .nowNext: nowNext
        case .tasks: tasks
        case .lawnBros: lawnBros
        case .paycheck: paycheck
        case .gym: gym
        case .nutrition: nutrition
        case .habits: habitsWidget
        case .people: people
        case .money: moneyWidget
        case .checkin: checkin
        case .quickAdd: QuickAddWidgetBody(size: spec.size, accent: accent, send: handle)
        case .assistant: assistant
        case .focus, .inbox: legacy
        case .calendar: calendarWidget
        case .leads: leadsWidget
        case .liftProgress: liftWidget
        case .health: healthWidget
        case .custom: customWidget
        case .packages: PackagesWidgetBody(summary: sources.packagesSummary(), size: spec.size, accent: accent, now: now)
        case .concerts: ConcertsWidgetBody(summary: sources.concertsSummary(), size: spec.size, accent: accent, now: now)   // Life/Concerts
        }
    }

    // Gallery-only kinds (snapshots in WidgetSourcesMore.swift, views in WidgetsMore.swift).

    @ViewBuilder private var calendarWidget: some View {
        CalendarWidgetBody(snapshot: sources.calendarDay(spec), size: spec.size, accent: accent, actions: shown, now: now, send: handle)
    }

    @ViewBuilder private var leadsWidget: some View {
        let lb = LawnBrosStore.shared
        if !lb.hasData {
            ForgeWidgetShell(kind: .leads, accent: accent, size: spec.size,
                             phase: lb.sync == .offline ? .error("Couldn't reach Lawn Bros") : .loading,
                             retry: { await lb.refresh(force: true) }) { EmptyView() }
                .task { await lb.refresh() }
        } else {
            LeadsWidgetBody(snapshot: sources.leads(), size: spec.size, accent: accent, actions: shown, send: handle)
                .overlay(alignment: .bottomTrailing) { staleNote(lb.lastSync) }
        }
    }

    @ViewBuilder private var liftWidget: some View {
        if let s = sources.liftProgress(spec) {
            LiftProgressWidgetBody(snapshot: s, size: spec.size, accent: accent, actions: shown, now: now, send: handle)
        }
    }

    @ViewBuilder private var healthWidget: some View {
        HealthWidgetBody(snapshot: sources.healthSnapshot(), size: spec.size, accent: accent, actions: shown, metric: metric,
                         isSyncing: model.isSyncing, send: handle)
    }

    @ViewBuilder private var customWidget: some View {
        if let s = sources.customMetric(spec) {
            CustomMetricWidgetBody(snapshot: s, size: spec.size, accent: accent, now: now, send: handle)
        }
    }

    private var calendarOn: Bool { sources.calendarOn }

    private var nowNextSnapshot: NowNextSnapshot { sources.nowNext(covered: covered) }

    @ViewBuilder private var nowNext: some View {
        let s = nowNextSnapshot
        NowNextWidgetBody(snapshot: s, size: spec.size, accent: accent, actions: shown,
                          hasLocation: location(for: s.current ?? s.next) != nil, now: now, send: handle)
    }

    @ViewBuilder private var tasks: some View {
        TasksWidgetBody(snapshot: sources.tasks(spec, covered: covered), size: spec.size, accent: accent, actions: shown,
                        done: doneTasks, send: handle)
    }

    @ViewBuilder private var lawnBros: some View {
        let lb = LawnBrosStore.shared
        if !lb.hasData {
            // First load on this phone (nothing cached yet): skeleton, or a retry when it couldn't connect.
            ForgeWidgetShell(kind: .lawnBros, accent: accent, size: spec.size,
                             phase: lb.sync == .offline ? .error("Couldn't reach Lawn Bros") : .loading,
                             retry: { await lb.refresh(force: true) }) { EmptyView() }
                .task { await lb.refresh() }
        } else {
            LawnBrosWidgetBody(snapshot: sources.lawnBros(), size: spec.size, accent: accent, actions: shown, metric: metric, send: handle)
                .overlay(alignment: .bottomTrailing) { staleNote(lb.lastSync) }
        }
    }

    /// "Updated 7h ago" when the Lawn Bros sheet hasn't synced in a while.
    @ViewBuilder private func staleNote(_ date: Date?) -> some View {
        if let date, now.timeIntervalSince(date) > 6 * 3600 {
            DSStaleLabel(updated: date, staleAfter: 6 * 3600).padding(DS.Space.m)
        }
    }

    @ViewBuilder private var paycheck: some View {
        if let s = sources.pay(spec, covered: covered) {
            PayWidgetBody(snapshot: s, size: spec.size, accent: accent, actions: shown, now: now, send: handle)
        }
    }

    private var gymSnapshot: GymSnapshot? { sources.gym(spec) }

    @ViewBuilder private var gym: some View {
        if let s = gymSnapshot {
            GymWidgetBody(snapshot: s, size: spec.size, accent: accent, actions: shown, metric: metric, now: now, send: handle)
        }
    }

    private var nutritionArea: Area? { sources.nutritionArea }

    private func nutritionSnapshot(_ area: Area) -> NutritionSnapshot { sources.nutrition(area) }

    @ViewBuilder private var nutrition: some View {
        if let area = nutritionArea {
            NutritionWidgetBody(snapshot: nutritionSnapshot(area), size: spec.size, accent: accent, actions: shown, metric: metric, send: handle)
        }
    }

    @ViewBuilder private var habitsWidget: some View {
        HabitsWidgetBody(snapshot: sources.habitsSnapshot(), size: spec.size, accent: accent, actions: shown, done: doneHabits, send: handle)
    }

    @ViewBuilder private var people: some View {
        PeopleWidgetBody(snapshot: sources.people(), size: spec.size, accent: accent, actions: shown, now: now, send: handle)
    }

    @ViewBuilder private var moneyWidget: some View {
        MoneyWidgetBody(snapshot: sources.moneySnapshot(), size: spec.size, accent: accent, actions: shown, metric: metric, send: handle)
    }

    @ViewBuilder private var checkin: some View {
        CheckinWidgetBody(snapshot: CheckinSnapshot.build(checkins: everyday.checkins, now: now, calendar: cal),
                          size: spec.size, accent: accent, actions: shown, send: handle)
    }

    @ViewBuilder private var assistant: some View {
        let m = AssistantWidgetModel.shared
        AssistantWidgetBody(suggestion: m.suggestion, size: spec.size, accent: accent, actions: shown, phase: m.phase,
                            retry: { await loadAssistant() }, send: handle)
    }

    @ViewBuilder private var legacy: some View {
        let hero: Summaries.Hero = {
            var i = HomeWidget.Inputs()
            i.focusMinutesToday = sources.focusMinutesToday
            i.focusRunningArea = focus.active?.areaName
            i.focusEndsAt = focus.active?.endsAt
            i.inboxCount = captures.inbox.count
            return (spec.kind == .focus ? HomeWidget.focus : HomeWidget.inbox).card(i).hero
        }()
        HeroWidgetBody(kind: spec.kind, hero: hero, size: spec.size, accent: accent)
    }

    // MARK: Opening the full page

    private func openPage() {
        switch spec.kind {
        case .nowNext, .habits: selectTab(.today)
        case .tasks: if metric == "reminders" { open(.reminders) } else { selectTab(.today) }
        case .lawnBros: open(.lawnBros)
        case .paycheck: open(.paycheck)
        case .gym: if let g = store.areas.first(where: { $0.kind == "gym" }) { open(.area(g.id)) }
        case .nutrition: if let a = nutritionArea { open(.area(a.id)) } else { handle(.setup(.createNutrition)) }
        case .people: open(.people)
        case .money: Task { if let a = await store.financeArea() { open(.area(a.id)) } }
        case .checkin: everyday.showCheckin = true
        case .quickAdd: captures.open()
        case .assistant: focus.showNextAction = true
        case .focus: focus.showSheet = true
        case .inbox: open(.inbox)
        case .calendar: selectTab(.today)
        case .leads:
            open(.lawnBros)
            // Straight to the open leads, unless the area is locked (then Lawn Bros asks for Face ID first).
            if !sources.lawnBrosLocked { LawnBrosStore.shared.openRequest = .openLeads }
        case .liftProgress: if let g = sources.gymArea { open(.area(g.id)) }
        case .health: if let h = sources.healthArea { open(.area(h.id)) } else { selectTab(.settings) }
        case .custom: if let a = sources.customArea(spec) { open(.area(a.id)) } else { menu?.configure() }
        case .packages: Task { if let a = await OrdersStore.shared.ensureArea(store) { open(.area(a.id)) } }
        case .concerts: ConcertsLinks.open()   // forge://concerts
        }
    }

    // MARK: Long-press menu: quick actions, resize, configure, hide

    @ViewBuilder private var contextMenu: some View {
        Section("Quick actions") {
            switch spec.kind {
            case .tasks: Button("Add task", systemImage: "plus") { handle(.action(.add)) }
            case .nowNext: Button("Add task to this gap", systemImage: "plus.circle") { handle(.action(.addTaskToGap)) }
            case .lawnBros: Button("New quote", systemImage: "doc.text") { handle(.action(.newQuote)) }
            case .gym:
                Button("Start in Hevy", systemImage: "play.fill") { handle(.action(.startWorkout)) }
                Button("Swap day", systemImage: "arrow.triangle.2.circlepath") { handle(.action(.swapDay)) }
                Button("Ask coach", systemImage: "sparkles") { handle(.action(.askCoach)) }
            case .nutrition:
                ForEach(WaterAmount.quickAmounts(imperial: model.useLbs), id: \.label) { q in
                    Button(q.label + " water", systemImage: "drop") { handle(.action(.water, value: q.ml)) }
                }
                Button("Log a meal", systemImage: "fork.knife") { handle(.action(.logMeal)) }
            case .money: Button("Add expense", systemImage: "minus.circle") { handle(.action(.addExpense)) }
            case .paycheck: Button("Switch pay period", systemImage: "arrow.left.arrow.right") { handle(.action(.switchPeriod)) }
            case .assistant: Button("New suggestion", systemImage: "sparkles") { handle(.action(.askMore, target: "refresh")) }
            case .checkin: Button("Open check-in", systemImage: "sun.horizon") { everyday.showCheckin = true }
            case .calendar: Button("Add event", systemImage: "calendar.badge.plus") { handle(.action(.addEvent)) }
            case .liftProgress: Button("Switch lift", systemImage: "arrow.left.arrow.right") { handle(.action(.switchLift)) }
            case .health: Button("Sync Apple Health", systemImage: "arrow.clockwise") { handle(.action(.syncHealth)) }
            default: EmptyView()
            }
            Button("Open", systemImage: "arrow.up.forward.app") { openPage() }
        }
        if let menu {
            Section("Layout") {
                if spec.kind.sizes.count > 1 {
                    Menu {
                        ForEach(spec.kind.sizes) { s in
                            Button { menu.resize(s) } label: {
                                if s == spec.size { Label(s.title, systemImage: "checkmark") } else { Text(s.title) }
                            }
                        }
                    } label: { Label("Resize", systemImage: "arrow.up.left.and.arrow.down.right") }
                }
                Button("Configure", systemImage: "slider.horizontal.3") { menu.configure() }
                Button("Edit Home", systemImage: "square.grid.2x2") { menu.editHome() }
                Button("Hide from Home", systemImage: "eye.slash", role: .destructive) { menu.hide() }
            }
        }
    }

    // MARK: Actions

    private func handle(_ intent: WidgetIntent) {
        guard !isPreview else { return }
        switch intent {
        case .open: openPage()
        case .setup(let s): setup(s)
        case .action(let a, let target, let value): perform(a, target: target, value: value)
        }
    }

    private func setup(_ s: WidgetSetup) {
        switch s {
        case .signIn: open(.cloud)
        case .allowCalendar:
            Task {
                if await calendar.requestAccess() {
                    if !store.isEnabled(.calendar) { await store.setFeature(.calendar, true) }
                    PaycheckStore.shared.reload()
                }
            }
        case .signInLawnBros: open(.lawnBros)
        case .connectHevy: selectTab(.settings)
        case .createNutrition: Task { _ = await store.nutritionArea() }
        case .addHabit: chat.open(prefill: "Add a daily habit: ")
        case .addPerson: open(.people)
        case .turnOnCheckins: Task { await store.setFeature(.checkins, true) }
        case .turnOnMoney: Task { await store.setFeature(.money, true) }
        case .connectHealth: Task { await model.refreshAll() }   // asks for Apple Health access, then reads it
        case .chooseMetric: menu?.configure()
        }
    }

    private func perform(_ a: ForgeWidgetAction, target: String?, value: Double?) {
        switch a {
        case .checkOff: if let target { checkOff(target) }
        case .snooze: if let target { snooze(target, choice: Int(value ?? 0)) }
        case .add: captures.open()
        case .addTaskToGap:
            gapTitle = ""
            sheet = .addToGap(nowNextSnapshot.freeFrom ?? now)
        case .directions:
            let s = nowNextSnapshot
            if let place = location(for: s.current ?? s.next),
               let url = URL(string: "https://maps.apple.com/?daddr=" + LawnBrosLogic.encode(place) + "&dirflg=d") { openURL(url) }
        case .text: if let target { text(target) }
        case .call: if let target { call(target) }
        case .markContacted: if let target { markContacted(target) }
        case .newQuote: LawnBrosStore.shared.openRequest = .sendQuote(nil)
        case .switchPeriod:
            var s = spec
            s.settings.setOption("period", spec.settings.option("period") == "next" ? nil : "next")
            HomeLayoutStore.shared.edit(undoable: false) { $0.update(s) }
        case .startWorkout: startHevy()
        case .swapDay: swapDay()
        case .askCoach:
            let g = gymSnapshot
            chat.open(prefill: g.map { "Coach: today looks like \($0.focus.display.lowercased()) day (\($0.reason)). What should I do?" }
                      ?? "Coach: what should I train today?")
        case .water: if let value { addWater(ml: value) }
        case .repeatMeal: if let target { repeatMeal(target) }
        case .logMeal: if let a = nutritionArea { sheet = .logMeal(a) } else { handle(.setup(.createNutrition)) }
        case .completeHabit: if let target, let id = UUID(uuidString: target) { completeHabit(id) }
        case .logTime:
            if let target, let f = admin.friends.first(where: { $0.id.uuidString == target }) {
                sheet = .logTime(LogTarget(person: f.id.uuidString.lowercased(), title: f.name))
            }
        case .addExpense: captures.open(prefill: "Spent ")
        case .mood, .energy: if let value { saveCheckin(a, Int(value)) }
        case .addEvent: chat.open(prefill: "Add to my calendar: ")
        case .switchLift: switchLift()
        case .syncHealth: Task { await model.refreshAll() }
        case .doIt: doSuggestion()
        case .dismiss: dismissSuggestion()
        case .askMore:
            if target == "refresh" { Task { await loadAssistant() } }
            else { chat.open(prefill: AssistantWidgetModel.shared.suggestion.map { "About \"\($0.title)\": " } ?? "") }
        }
    }

    // Tasks

    private func task(_ id: String) -> (item: Item?, reminder: Reminder?) {
        if id.hasPrefix("item:"), let u = UUID(uuidString: String(id.dropFirst(5))) { return (store.items.first { $0.id == u }, nil) }
        if id.hasPrefix("reminder:"), let u = UUID(uuidString: String(id.dropFirst(9))) { return (nil, store.reminders.first { $0.id == u }) }
        return (nil, nil)
    }

    private func checkOff(_ id: String) {
        // A second tap on a row already checked off does nothing (a repeating reminder would skip a date).
        guard !doneTasks.contains(id) else { return }
        let (item, reminder) = task(id)
        guard item != nil || reminder != nil else { return }
        DS.Haptics.success()
        withAnimation(DS.Motion.quick) { _ = doneTasks.insert(id) }
        if let item {
            Task { await store.setDone(item, true) }
            undo?.show("Checked off") {
                doneTasks.remove(id)
                await store.setDone(item, false)
            }
        } else if let r = reminder {
            Task { await store.completeReminder(r) }
            undo?.show("Done") {
                doneTasks.remove(id)
                // Same restore as the Reminders screen's Undo.
                await store.updateReminder(r, ["remind_at": .of(r.remindAt), "completed_at": .null])
            }
        }
    }

    private func snooze(_ id: String, choice: Int) {
        let date: Date
        switch choice {
        case 1: date = WidgetDates.tonight(now: now, calendar: cal)
        case 2: date = WidgetDates.tomorrowMorning(now: now, calendar: cal)
        default:
            let (item, reminder) = task(id)
            let source: WidgetTask.Source
            let title: String
            if let item { source = .item(item.id); title = item.title }
            else if let reminder { source = .reminder(reminder.id); title = reminder.title }
            else { return }
            pickedDate = WidgetDates.tomorrowMorning(now: now, calendar: cal)
            sheet = .snooze(WidgetTask(source: source, title: title, due: nil, isOverdue: false))
            return
        }
        snooze(id, to: date)
    }

    private func snooze(_ id: String, to date: Date) {
        let (item, reminder) = task(id)
        DS.Haptics.tap()
        let label = "Moved to " + ReminderDates.label(date)
        if let item {
            let previous = item.dueDate
            Task { await store.update(item, ["due_date": .of(date)]) }
            undo?.show(label) { await store.update(item, ["due_date": .of(previous)]) }
        } else if let r = reminder {
            let previous = r.remindAt
            Task { await store.snooze(r, until: date) }
            undo?.show(label) { await store.updateReminder(r, ["remind_at": .of(previous)]) }
        }
    }

    private func location(for event: NowNextSnapshot.Event?) -> String? {
        guard let event, let loc = calendar.ekEvent(for: event.id)?.location?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty else { return nil }
        return loc
    }

    // Lawn Bros and People (prefilled, never sent)

    private func text(_ id: String) {
        let lb = LawnBrosStore.shared
        if let l = lb.openLeads.first(where: { $0.key == id }) {
            let draft = LawnBrosLogic.draft(for: l, now: now)
            if !l.phone.isEmpty, let url = LawnBrosLogic.smsURL(l.phone, body: draft) { openURL(url); return }
            // Nextdoor lead without a phone: copy the reply and open the post to paste it there.
            UIPasteboard.general.string = draft
            if let url = LawnBrosLogic.postURL(l) { openURL(url) }
        } else if let q = lb.newQuotes.first(where: { $0.id == id }) {
            let draft = LawnBrosSnapshot.build(openLeads: [], newQuotes: [q], jobs: [], now: now, calendar: cal).leads.first?.draft
            if let url = LawnBrosLogic.smsURL(q.phone, body: draft) { openURL(url) }
        } else if let f = admin.people.first(where: { $0.id.uuidString == id }), let phone = f.phone, let url = LawnBrosLogic.smsURL(phone) {
            openURL(url)
        }
    }

    private func call(_ id: String) {
        let lb = LawnBrosStore.shared
        let phone = lb.openLeads.first { $0.key == id }?.phone ?? lb.newQuotes.first { $0.id == id }?.phone
            ?? admin.people.first { $0.id.uuidString == id }?.phone
        if let phone, !phone.isEmpty, let url = LawnBrosLogic.telURL(phone) { openURL(url) }
    }

    private func markContacted(_ id: String) {
        let lb = LawnBrosStore.shared
        DS.Haptics.success()
        if let l = lb.openLeads.first(where: { $0.key == id }) {
            Task { await lb.setLeadStatus(l, "replied") }
            undo?.show("Marked contacted") { await lb.setLeadStatus(l, "") }
        } else if let q = lb.newQuotes.first(where: { $0.id == id }) {
            Task { await lb.updateQuote(q, status: "contacted") }
            undo?.show("Marked contacted") { await lb.updateQuote(q, status: "new") }
        }
    }

    // Gym (Hevy is opened, never written)

    private func startHevy() {
        guard let hevy = URL(string: "hevy://") else { return }
        openURL(hevy) { accepted in
            if !accepted, let appStore = URL(string: "https://apps.apple.com/us/search?term=hevy") { openURL(appStore) }
        }
    }

    private func swapDay() {
        guard let g = gymSnapshot else { return }
        let next = GymSnapshot.swapTarget(after: g.focus)
        var s = spec
        let previous = spec.settings.option("swap")
        s.settings.setOption("swap", LifeCoding.dayString(now) + "|" + next.rawValue)
        HomeLayoutStore.shared.edit(undoable: false) { $0.update(s) }
        undo?.show("\(next.display) day today") {
            var back = s
            back.settings.setOption("swap", previous)
            HomeLayoutStore.shared.edit(undoable: false) { $0.update(back) }
        }
    }

    // Lift progress: the next lift by sessions, saved on this instance.

    private func switchLift() {
        let choices = LiftProgressSnapshot.choices(model.analysis.lifts)
        let current = sources.liftStat(spec)?.title ?? spec.settings.option("lift")
        guard let next = LiftProgressSnapshot.next(after: current, in: choices) else { return }
        DS.Haptics.selection()
        var s = spec
        s.settings.setOption("lift", next)
        HomeLayoutStore.shared.edit(undoable: false) { $0.update(s) }
    }

    // Nutrition

    private func addWater(ml: Double) {
        guard let area = nutritionArea else { handle(.setup(.createNutrition)); return }
        let added = Captured<UUID>()
        let save = Task {
            await store.perform { repo in added.value = try await repo.addMetric(areaId: area.id, name: "water_ml", value: ml, unit: "ml").id }
            await store.reload(["metrics"])
        }
        undo?.show("Added " + WaterAmount.text(ml: ml, imperial: model.useLbs) + " water") {
            await save.value   // an Undo tapped while the save is still running waits for its id
            guard let id = added.value else { return }
            await store.perform { try await $0.delete("metrics", id: id) }
            await store.reload(["metrics"])
        }
    }

    private func repeatMeal(_ id: String) {
        guard let area = nutritionArea, let meal = nutritionSnapshot(area).meals.first(where: { $0.id.uuidString == id }) else { return }
        let plan = RecentMeals.repeatEntries(meal)
        let metricIds = Captured<[UUID]>()
        let logId = Captured<UUID>()
        DS.Haptics.success()
        let save = Task {
            await store.perform { repo in
                var ids: [UUID] = []
                for e in plan.metrics { ids.append(try await repo.addMetric(areaId: area.id, name: e.name, value: e.value, unit: e.unit).id) }
                metricIds.value = ids
                logId.value = try await repo.addLog(areaId: area.id, note: plan.note, data: plan.data).id
            }
            await store.reload(["metrics", "logs"])
        }
        undo?.show("Logged " + meal.note) {
            await save.value
            await store.perform { repo in
                for m in metricIds.value ?? [] { try await repo.delete("metrics", id: m) }
                if let l = logId.value { try await repo.deleteLog(l) }
            }
            await store.reload(["metrics", "logs"])
        }
    }

    // Habits

    private func completeHabit(_ id: UUID) {
        guard !doneHabits.contains(id), let item = store.items.first(where: { $0.id == id }) else { return }
        DS.Haptics.success()
        withAnimation(DS.Motion.quick) { _ = doneHabits.insert(id) }
        // Logs that were already there stay when this tap is undone.
        let before = Set(store.logs.filter { $0.itemId == id }.map(\.id))
        Task { await habits.log(item, store: store) }
        undo?.show("\(item.title) done") {
            doneHabits.remove(id)
            // Remove the completion log this tap added today, then refresh the streaks.
            let today = store.logs.filter { $0.itemId == id && !before.contains($0.id) && Calendar.current.isDateInToday($0.loggedAt) }
            await store.perform { repo in for l in today { try await repo.deleteLog(l.id) } }
            await store.reload(["logs"])
            await habits.reload()
        }
    }

    // Check-in

    private func saveCheckin(_ a: ForgeWidgetAction, _ value: Int) {
        let s = CheckinSnapshot.build(checkins: everyday.checkins, now: now, calendar: cal)
        let mood = a == .mood ? value : s.mood
        let energy = a == .energy ? value : s.energy
        let previous = a == .mood ? s.mood : s.energy
        Task { _ = await everyday.submitCheckin(type: s.type, mood: mood, energy: energy, wins: nil, notes: nil) }
        // Undo puts back the earlier answer (a first answer can be changed with another tap).
        if let previous {
            undo?.show(a == .mood ? "Mood saved" : "Energy saved") {
                _ = await everyday.submitCheckin(type: s.type, mood: a == .mood ? previous : mood, energy: a == .energy ? previous : energy,
                                                 wins: nil, notes: nil)
            }
        }
    }

    // Assistant

    private func loadAssistant() async {
        let context = calendarOn ? Timeline.context(events: calendar.today) : nil
        await AssistantWidgetModel.shared.load(client: cloud.supabase, deviceContext: context)
    }

    private func doSuggestion() {
        let m = AssistantWidgetModel.shared
        guard let s = m.suggestion else { return }
        if let id = s.itemId, let item = store.items.first(where: { $0.id == id }) {
            DS.Haptics.success()
            m.set(nil)
            Task { await store.setDone(item, true) }
            undo?.show("Done: " + s.title) {
                m.set(s)
                await store.setDone(item, false)
            }
        } else if let minutes = s.minutes, let area = s.area.flatMap(store.area(named:)) {
            m.set(nil)
            Task { await focus.start(area: area, minutes: minutes, store: store) }
        } else {
            chat.open(prefill: s.title)
        }
    }

    private func dismissSuggestion() {
        let m = AssistantWidgetModel.shared
        guard let s = m.suggestion else { return }
        m.set(nil)
        undo?.show("Suggestion dismissed") { m.set(s) }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetView(_ s: WidgetSheet) -> some View {
        switch s {
        case .snooze(let t):
            NavigationStack {
                Form {
                    DatePicker("Snooze until", selection: $pickedDate, in: now..., displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.graphical)
                }
                .scrollContentBackground(.hidden)
                .dsScreen()
                .navigationTitle(t.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { sheet = nil } }
                    ToolbarItem(placement: .confirmationAction) { Button("Snooze") { snooze(t.id, to: pickedDate); sheet = nil } }
                }
            }
            .presentationDetents([.large])
        case .addToGap(let at):
            NavigationStack {
                Form {
                    Section {
                        TextField("Task", text: $gapTitle, prompt: Text.dsPrompt("What do you want to get done?"))
                    } footer: { Text("Reminder at " + WidgetFormat.clock(at) + ", the start of your free time.") }
                    .listRowBackground(DS.Palette.surface)
                }
                .scrollContentBackground(.hidden)
                .dsScreen()
                .navigationTitle("Add to this gap")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { sheet = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") {
                            let title = gapTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            sheet = nil
                            Task { if await store.createReminder(title: title, at: ReminderDates.keepTimed(at)) { DS.Haptics.success() } }
                        }
                        .disabled(gapTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
        case .logTime(let target):
            QuickLogSheet(target: target) { Task { await admin.reload() } }
        case .logMeal(let area):
            NutritionLogSheet(area: area)
        }
    }
}
