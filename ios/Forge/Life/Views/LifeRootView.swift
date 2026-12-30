import SwiftUI

/// The app's root: the life dashboard. Three tabs max (Home, Today, Settings).
/// The existing Forge screens live inside the Gym area (see `LegacyForgeView`).
struct LifeRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var store = LifeStore()
    @State private var chat = ChatStore()
    @State private var reminderSync = ReminderSync()
    @State private var briefing = BriefingService()
    @State private var captures = CaptureStore()
    @State private var everyday = EverydayStore()
    @State private var calendar = CalendarService()
    @State private var habits = HabitsStore()
    @State private var focus = FocusStore()
    @State private var celebrations = Celebrations()
    @State private var measurements = MeasurementStore()
    @State private var money = MoneyStore()
    @State private var smart = SmartStore()
    @State private var admin = AdminStore()
    @State private var areaLock = AreaLock()

    init() {
        // The delegate must be set at launch, or a notification action that launched the app is lost.
        NotificationScheduler.shared.install()
    }

    var body: some View {
        LifeTabs()
            .environment(store)
            .environment(chat)
            .environment(reminderSync)
            .environment(briefing)
            .environment(captures)
            .environment(everyday)
            .environment(calendar)
            .environment(habits)
            .environment(focus)
            .environment(celebrations)
            .environment(measurements)
            .environment(money)
            .environment(smart)
            .environment(admin)
            .environment(areaLock)
            // Same launch / foreground refresh the existing RootView does.
            .task { if model.hasHevy { await model.refreshAll() } }
            .onChange(of: phase) { _, new in
                if new == .active, model.hasHevy { Task { await model.refreshAll() } }
            }
            .cloudSync()
            .healthAutoRefresh()   // Apple Health on foreground (15-min throttle) + sleep time-in-bed fallback
            .appLock()
            .dsAppearance()   // Settings → Appearance → Mode: Automatic / Light / Dark
    }
}

struct LifeTabs: View {   // internal: BriefingFreshness reuses deviceContext
    @Environment(CloudSync.self) private var cloud
    @Environment(LifeStore.self) private var store
    @Environment(ChatStore.self) private var chat
    @Environment(ReminderSync.self) private var reminderSync
    @Environment(BriefingService.self) private var briefing
    @Environment(AppModel.self) private var model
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
    @Environment(\.scenePhase) private var phase

    @State private var tab: AppTab = .home
    /// Re-taps of the selected tab: each tab pops to its first screen or scrolls to the top.
    @State private var reselects = TabReselects()

    var body: some View {
        @Bindable var chat = chat
        @Bindable var captures = captures
        @Bindable var everyday = everyday
        @Bindable var focus = focus
        // The tab bar writes the selection on every tap, also on the tab that's already selected.
        let selection = Binding<AppTab>(get: { tab }, set: { new in
            var selected = tab
            var counts = reselects
            let changed = TabReselects.tap(new, selected: &selected, reselects: &counts)
            if changed { DS.Haptics.selection() }
            tab = selected
            reselects = counts
        })
        TabView(selection: selection) {
            HomeView().tabItem { Label("Home", systemImage: "square.grid.2x2") }.tag(AppTab.home)
            TodayView().tabItem { Label("Today", systemImage: "sun.max") }.tag(AppTab.today)
            LifeSettingsView().tabItem { Label("Settings", systemImage: "gearshape") }.tag(AppTab.settings)
        }
        .environment(\.selectTab) { t in withAnimation(DS.Motion.quick) { tab = t } }
        .environment(\.tabReselects, reselects)
        .dsMinimizingTabBar()
        .dsAccentTint()   // buttons and links read as tappable, in the accent from Settings → Appearance
        .lawnBrosRefresh()   // Lawn Bros data + lead alerts (only when signed in)
        .widgetDeepLinks()   // forge:// links from widgets, Live Activities, Controls, Shortcuts (WidgetHub)
        .workoutLoggerHost()   // live workout screen + minimized bar (WorkoutLogger)
        .ordersRefresh()   // Gmail order scan + USPS tracking on open (Orders)
        // Connect (or disconnect) the dashboard whenever sign-in changes.
        .task(id: cloud.isSignedIn) {
            // Independent stores load side by side (they used to wait for each other, so chat history,
            // check-ins and money waited for the whole dashboard). Steps below need the dashboard loaded.
            let client = cloud.supabase
            let store = store, chat = chat, captures = captures, everyday = everyday, habits = habits,
                measurements = measurements, money = money, smart = smart, admin = admin
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await store.connect(client) }
                group.addTask { await chat.connect(client) }
                group.addTask { await captures.connect(client) }
                group.addTask { await everyday.connect(client) }
                group.addTask { await habits.connect(client) }
                group.addTask { await measurements.connect(client) }
                group.addTask { await money.connect(client) }
                group.addTask { await smart.connect(client) }
                group.addTask { await admin.connect(client) }
            }
            await focus.connect(cloud.supabase, store: store)
            await SocialNudgeStore.shared.reload(client: cloud.supabase, people: admin.people, settings: store.settings, scheduleNotification: true)
            await LBSocialStore.shared.reload(repo: cloud.supabase == nil ? nil : store.repo)   // Lawn Bros → Social (assistant context too)
            await LBJobPhotoStore.shared.reload(repo: cloud.supabase == nil ? nil : store.repo)   // Lawn Bros job / quote photos (and their upload queue)
            if store.isEnabled(.insights) { await smart.refreshIfNeeded() }
            await smart.scheduleNudge(settings: store.settings, enabled: store.isEnabled(.nudges))
            await Self.scheduleEveryday(store)
            await Self.remindersChanged(store, reminderSync)
            await briefing.refreshIfNeeded(cloud.supabase, deviceContext: deviceContext)
            await BriefingService.schedule(settings: store.settings)
            await NightlyJournal.foregroundCheck(everyday: everyday, settings: store.settings)   // nightly journal catch-up
        }
        .onChange(of: phase) { _, new in
            if new == .active {
                calendar.reload()   // the day may have changed while the app was closed
                // Payday may have passed, or Calendar access was just turned on in iOS Settings: the pay screen,
                // Home's "Payday Fri" and the paycheck widgets used to keep the old estimate until reopened.
                PaycheckStore.shared.reload()
                Task {
                    await store.refreshIfStale()   // away 2+ min: fresh dashboard + widgets now, not after realtime reconnects
                    await store.syncTimezone()   // travel: keeps the assistant's "today" right
                    await Self.remindersChanged(store, reminderSync)
                    await habits.reload()        // "done today" resets at midnight
                    await focus.restore(store: store)
                    if store.isEnabled(.insights) { await smart.refreshIfNeeded() }
                    await briefing.refreshIfNeeded(cloud.supabase, deviceContext: deviceContext)
                    await NightlyJournal.foregroundCheck(everyday: everyday, settings: store.settings)
                }
            }
            if new == .background {
                areaLock.lockAll()
                Task {
                    await BriefingService.schedule(settings: store.settings)
                    await smart.scheduleNudge(settings: store.settings, enabled: store.isEnabled(.nudges))
                }
            }
        }
        .sheet(isPresented: $chat.isPresented, onDismiss: { chat.didClose() }) { ChatSheet().environment(chat).environment(store).environment(model).environment(reminderSync).environment(areaLock).environment(admin) }
        .sheet(isPresented: $captures.isPresented) { CaptureSheet().environment(captures).environment(store).environment(money).environment(measurements).environment(model) }
        .sheet(isPresented: $everyday.showCheckin) { CheckinSheet().environment(everyday) }
        .sheet(isPresented: $focus.showSheet) { FocusSheet().environment(focus).environment(store) }
        .sheet(isPresented: $focus.showNextAction) {
            NextActionSheet().environment(focus).environment(store).environment(calendar).environment(cloud)
        }
        .sheet(isPresented: $everyday.showJournal) {
            NavigationStack { JournalView() }.environment(everyday).environment(store)   // from the nightly notification
        }
        .sheet(isPresented: $everyday.showReview) {
            NavigationStack { WeeklyReviewView() }.environment(everyday).environment(store)
        }
        // forge://capture (widgets, Action Button), forge://home
        .onOpenURL { url in
            guard url.scheme == "forge" else { return }
            if url.host == "capture" { captures.open() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name(IntentEvents.Event.openCapture.rawValue))) { _ in
            IntentEvents.pendingCapture = false
            captures.open()
        }
        // After each Hevy / Health refresh: celebrate new PRs, save today's readiness for the assistant.
        .onChange(of: model.isSyncing) { _, syncing in
            guard !syncing else { return }
            celebrations.check(model)
            Task { await Self.pushReadiness(model, store, cloud.supabase) }
        }
        // Back online: refresh what was shown from the saved copy (reloads that overlap join the running one).
        .onChange(of: NetworkStatus.shared.isOnline) { was, now in
            if NetworkStatus.shouldReload(wasOnline: was, isOnline: now), store.isConnected {
                Task {
                    // Expenses and widget taps saved without signal go up first, so the reload already has them.
                    await WidgetActionSync.shared.drain()
                    await store.reloadAll()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: FocusAreas.changed)) { _ in store.focusVisible = FocusAreas.visible() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name(IntentEvents.Event.dashboardChanged.rawValue))) { _ in
            Task { await store.reloadAll(); await admin.reload() }
        }
        .onAppear {
            if IntentEvents.pendingCapture { IntentEvents.pendingCapture = false; captures.open() }
            let store = store, reminderSync = reminderSync, chat = chat, model = model, briefing = briefing, everyday = everyday, habits = habits, focus = focus, money = money
            NotificationScheduler.shared.tapHandlers = [
                "checkin.": { id in everyday.openCheckin(fromNotification: id) },
                "review.": { _ in everyday.showReview = true },
                "journal.": { id in everyday.openJournal(notificationId: id) },   // nightly journal → today's entry
                "focus.": { _ in focus.showSheet = true },
                "lawnbros.": { id in LawnBrosStore.shared.handleNotificationTap(id) },   // lead alerts open that lead
            ]
            // Widgets read a snapshot the app writes after every reload.
            store.focusVisible = FocusAreas.visible()
            store.onReloaded = [{
                WidgetBridge.scheduleUpdate(store: store, model: model, briefing: { briefing.today?.text },
                                            after: { WatchBridge.shared.send(WidgetSnapshot.load()) })
                FocusAreas.saveCatalog(store.areas)
                Task { await NotificationScheduler.shared.flushPending() }
                // Every full reload (pull to refresh, back after a while, back online, a Siri expense) refreshes
                // the budget too: it only reloaded on realtime changes, so Money, Home's "$27/day left" and the
                // Budget widget kept last hour's (or last month's) numbers. The newest reload wins (MoneyReloadOrder).
                Task { await money.reload() }
            }]
            NotificationScheduler.shared.install()
            NetworkStatus.shared.start()   // Home's offline line + reload when back online
            UncountedWorkouts.shared.attach(store: store, model: model)   // "Not counted" workouts: cloud sync + recount
            WatchBridge.shared.activate()
            NotificationScheduler.shared.store = store
            reminderSync.store = store
            // The agent's changes arrive by realtime; also refresh right after a reply and push
            // any new reminders to Apple Reminders (EventKit writes happen on-device only).
            // Chat sees today's calendar too (computed on-device per message, only when Calendar is on).
            // Chat also gets the next 3 weeks (events, reminders, shifts, jobs; Life/Chat/ChatAhead.swift).
            chat.deviceContext = { [store, calendar, model, admin, areaLock] in Self.chatContext(store: store, calendar: calendar, model: model, admin: admin, areaLock: areaLock) }
            AppActions.store = store   // confirmed concert / package cards from the chat
            chat.messageContext = { text in await GmailInbox.shared.context(for: text) }
            chat.onDeviceActions = [{ actions in
                await store.reloadAll()
                // Hevy and Calendar proposals wait for Confirm on their card; only reminder actions sync now.
                if actions.contains(where: { $0.needsConfirmation != true }) { await Self.remindersChanged(store, reminderSync) }
            }]
            // Confirmed Hevy / Calendar changes run on this phone: Hevy key from the Keychain, EventKit via CalendarService.
            chat.proposalRunner = ProposalRunner(calendar: calendar, hevyKey: { model.hevyKey },
                                                 templates: { Array(model.templates.values) },
                                                 afterHevy: { await model.refreshAll(); await store.reloadAll() },
                                                 history: {
                                                     var map: [String: String] = [:]
                                                     for w in model.workouts { for e in w.exercises { if let id = e.exerciseTemplateId { map[e.title] = id } } }
                                                     return map
                                                 })
            store.onTableChange = [{ tables in
                WidgetBridge.scheduleUpdate(store: store, model: model, briefing: { briefing.today?.text })
                if tables.contains("ai_messages") { Task { await chat.reload() } }
                if tables.contains("captures") { Task { await captures.reload() } }
                if tables.contains("reminders") || tables.contains("user_settings") { Task { await Self.remindersChanged(store, reminderSync) } }
                if tables.contains("user_settings") {
                    Task {
                        await BriefingService.schedule(settings: store.settings)
                        await Self.scheduleEveryday(store)
                    }
                }
                if tables.contains("checkins") || tables.contains("journal_entries") { Task { await everyday.reload() } }
                if tables.contains("logs") || tables.contains("items") { Task { await habits.reload() } }
                if tables.contains("metrics") || tables.contains("areas") { Task { await money.reload() } }
                if tables.contains("people") || tables.contains("interactions") { Task { await admin.reload() } }
                if tables.contains(LBSocialStore.table) || tables.isSuperset(of: LifeStore.allTables) { Task { await LBSocialStore.shared.reload(repo: store.repo) } }   // Lawn Bros → Social
                if tables.contains(LBJobPhotoLogic.table) { Task { await LBJobPhotoStore.shared.reload(repo: store.repo) } }   // Lawn Bros job photos
            }]
            ConcertsStore.shared.attach(store: store)   // Claude Duet's concerts: reload with the app + realtime (after the hooks above)
        }
    }
}

extension LifeTabs {
    /// Stores today's readiness as a metric in the Health area (upsert per day), so the assistant and charts see it.
    @MainActor
    static func pushReadiness(_ model: AppModel, _ store: LifeStore, _ client: SupabaseClient?) async {
        guard let client, !model.demoMode, let r = model.trustedReadiness, let health = store.area(named: "Health") else { return }
        let row: Row = ["area_id": .of(health.id), "name": .string("readiness"), "value": .int(r.score), "unit": .null,
                        "recorded_at": .of(Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)),
                        "source": .string("forge"), "external_id": .string("readiness:" + LifeCoding.dayString(Date()))]
        try? await CloudRepository(client: client).upsertMetrics([row])
    }

    /// Calendar summary for the assistant, only when Calendar is on (events otherwise stay on the device).
    var deviceContext: String? { Self.deviceContext(store: store, calendar: calendar, model: model, admin: admin, areaLock: areaLock) }

    @MainActor
    static func deviceContext(store: LifeStore, calendar: CalendarService, model: AppModel, admin: AdminStore? = nil, areaLock: AreaLock? = nil) -> String? {
        var parts: [String] = []
        if store.isEnabled(.calendar) && calendar.authorized {
            // Event ids (ev-…) let the assistant propose a change to a specific event; upcoming days for "move Friday's …".
            parts.append(Timeline.context(events: calendar.today, ids: true))
            if let admin, let f = Timeline.friendsLine(events: calendar.today, people: admin.people.map(\.name)) { parts.append(f) }
        }
        if let gym = model.overviewGym(area: store.areas.first { $0.kind == "gym" }) { parts.append(Overview.gymContext(gym)) }
        if let next = GymPlan.contextLine(model: model) { parts.append(next) }   // same workout and numbers as Gym Today
        if let gymArea = store.areas.first(where: { $0.kind == "gym" }) {
            let t = GymTarget.effective(config: gymArea.config, trainingDays: model.trainingDays)
            parts.append("Gym weekly target: \(t.value) workouts, \(model.analysis.workoutsThisWeek) done this week (\(t.source)); Home shows the same")
        }
        if let r = model.restDayReadiness { parts.append(r.contextLine) }
        if let g = GmailContext.line(connected: GmailAuth.shared.isConnected, email: GmailAuth.shared.email, style: GmailStyleStore.load()) { parts.append(g) }
        if let p = OrdersStore.contextLine(store: store, areaLock: areaLock) { parts.append(p) }
        if let s = LBSocialStore.shared.contextLine(), LawnBrosToday.area(store.areas).map({ areaLock?.isOpen($0) ?? !AreaLock.isLocked($0) }) ?? true { parts.append(s) }   // Lawn Bros social, unless that area is locked
        if let c = ConcertsStore.shared.contextLine() { parts.append(c) }   // "Concerts (from Claude Duet): 3 pending (next: …)"
        parts.append(model.useLbs ? "Units: lb, inches, 12-hour time (Hevy stores kg; show lb only)" : "Units: kg, cm, 12-hour time")
        // Lawn Bros leads, jobs, customers and money (signed in only; left out while the Lawn Bros area is Face ID-locked).
        // It gets what's left of the 4,000-character cap after the parts above and the reminder counts (600-1,800).
        let reminderLine = ReminderContext.line(store.reminders)
        let used = parts.reduce(0) { $0 + $1.count + 2 } + (reminderLine?.count ?? 0) + 2
        if let lb = LawnBrosContext.line(areas: store.areas, isOpen: { areaLock?.isOpen($0) ?? !AreaLock.isLocked($0) },
                                         limit: min(1800, max(600, 3900 - used))) { parts.append(lb) }
        if let r = reminderLine { parts.append(r) }
        // Last, so the 4,000-character cap trims upcoming events before the reminder counts.
        if store.isEnabled(.calendar) && calendar.authorized {
            let days = (1...7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: Date()) }
            if let up = Timeline.upcomingLine(events: days.flatMap { calendar.events(on: $0) }) { parts.append(up) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: ". ")
    }

    @MainActor
    static func scheduleEveryday(_ store: LifeStore) async {
        await EverydayStore.scheduleNotifications(settings: store.settings, checkins: store.isEnabled(.checkins), review: store.isEnabled(.weeklyReview))
    }

    /// Sync Apple Reminders and reschedule local notifications.
    @MainActor
    static func remindersChanged(_ store: LifeStore, _ reminderSync: ReminderSync) async {
        guard store.isConnected else { return }
        await reminderSync.sync()
        await NotificationScheduler.shared.reschedule(store.reminders, settings: store.settings)
    }
}

/// The original five Forge tabs, unchanged, opened from the Gym area. Swipe down to close.
struct LegacyForgeView: View {
    @Environment(AppModel.self) private var model
    @Environment(CloudSync.self) private var cloud

    var body: some View {
        TabView {
            DashboardView().tabItem { Label("Today", systemImage: "bolt.heart.fill") }
            TrainingView().tabItem { Label("Training", systemImage: "dumbbell.fill") }
            RecoveryView().tabItem { Label("Recovery", systemImage: "drop.fill") }
            CoachView().tabItem { Label("Coach", systemImage: "sparkles") }
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
        .environment(model)
        .environment(cloud)
        .tint(Theme.accent)
        .environment(\.colorScheme, .dark)   // the existing screens are designed for dark mode
    }
}
