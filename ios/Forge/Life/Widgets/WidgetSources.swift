import SwiftUI

/// The data side of every Home widget: builds each snapshot from the stores already loaded and decides
/// whether a widget has something to show. Shared by `WidgetHost` (what it draws) and Home's grid (how
/// much room it gets), so an empty wide or large widget shrinks to one small cell instead of leaving
/// half a row blank. Cheap: reads in-memory store data only, nothing is fetched here.
@MainActor
struct WidgetSources {
    let store: LifeStore
    let model: AppModel
    let cloud: CloudSync
    let calendar: CalendarService
    let habits: HabitsStore
    let money: MoneyStore
    let admin: AdminStore
    let captures: CaptureStore
    let focus: FocusStore
    let areaLock: AreaLock
    var now = Date()
    var cal: Calendar = .current

    var calendarOn: Bool { store.isEnabled(.calendar) && calendar.authorized }

    // MARK: Snapshots

    func nowNext(covered: Set<String>) -> NowNextSnapshot {
        NowNextSnapshot.build(events: calendarOn ? calendar.today : [], now: now, calendar: cal, covered: covered)
    }

    func tasks(_ spec: ForgeWidgetSpec, covered: Set<String>) -> TasksSnapshot {
        let isOpen: (UUID?) -> Bool = { id in id.flatMap { store.area($0) }.map(areaLock.isOpen) ?? true }
        return TasksSnapshot.build(items: store.items.filter { isOpen($0.areaId) }, reminders: store.reminders.filter { isOpen($0.areaId) },
                                   metric: spec.settings.metric(for: spec.kind), areaName: { store.area($0)?.name }, now: now, calendar: cal,
                                   limit: spec.size == .large ? 5 : 3, covered: covered)
    }

    var lawnBrosArea: Area? { store.areas.first(where: LawnBrosView.handles) }

    func lawnBros() -> LawnBrosSnapshot {
        let lb = LawnBrosStore.shared
        return LawnBrosSnapshot.build(openLeads: lb.openLeads, newQuotes: lb.newQuotes, jobs: lb.jobs, now: now, calendar: cal)
    }

    func pay(_ spec: ForgeWidgetSpec, covered: Set<String>) -> PaySnapshot? {
        let pay = PaycheckStore.shared
        return PaySnapshot.build(this: pay.next, next: pay.following, showNext: spec.settings.option("period") == "next",
                                 now: now, calendar: cal, covered: covered)
    }

    func gym(_ spec: ForgeWidgetSpec) -> GymSnapshot? {
        let area = store.areas.first { $0.kind == "gym" }
        return GymSnapshot.build(workouts: model.countedWorkouts.map { (title: $0.title, start: $0.startTime) }, suggestion: model.nextWorkout,
                                 thisWeek: model.analysis.workoutsThisWeek,
                                 target: GymTarget.effective(config: area?.config ?? .emptyObject, trainingDays: model.trainingDays).value,
                                 swap: spec.settings.option("swap"), now: now, calendar: cal)
    }

    var nutritionArea: Area? { store.areas.first { $0.config["targets"] != nil } ?? store.area(named: "Nutrition") }

    func nutrition(_ area: Area) -> NutritionSnapshot {
        NutritionSnapshot(targets: Nutrition.targets(config: area.config, metrics: store.metrics(in: area), now: now, calendar: cal),
                          meals: RecentMeals.recent(logs: store.logs(in: area), metrics: store.metrics(in: area)), imperial: model.useLbs)
    }

    func habitsSnapshot() -> HabitsSnapshot {
        // Habits in an area locked with Face ID stay out, like tasks.
        let items = store.items.filter { i in store.area(i.areaId).map(areaLock.isOpen) ?? true }
        return HabitsSnapshot.build(items: items, logs: store.logs, streaks: habits.streaks, now: now, calendar: cal)
    }

    func people() -> PeopleSnapshot {
        PeopleSnapshot.build(friends: admin.friends, people: admin.people, birthdays: admin.birthdays, now: now, calendar: cal)
    }

    var moneyLocked: Bool {
        guard let a = store.areas.first(where: { $0.kind == "finance" }) else { return false }
        return !areaLock.isOpen(a)
    }

    func moneySnapshot() -> MoneySnapshot {
        let month = MoneyIncome.current(expenses: money.status?.spent, now: now)
        return MoneySnapshot.from(month, ymcaKnown: PaycheckStore.shared.authorized, lawnBrosKnown: LawnBrosStore.shared.isSignedIn,
                                  currency: money.status?.currency ?? "USD")
    }

    var focusMinutesToday: Int { HomeWidget.focusMinutes(store.logs, now: now, calendar: cal) }

    // MARK: Empty or not

    /// Content, a one-tap setup, or a small calm line. The same answer `WidgetHost` draws.
    func choice(_ spec: ForgeWidgetSpec, covered: Set<String>) -> WidgetEmptyChoice {
        switch spec.kind {
        case .nowNext:
            return .choose(setup: calendarOn ? nil : .allowCalendar, hasContent: nowNext(covered: covered).hasContent,
                           calmLine: "Free the rest of today")
        case .tasks:
            return .choose(setup: cloud.isSignedIn ? nil : .signIn, hasContent: tasks(spec, covered: covered).hasContent,
                           calmLine: "Nothing due today")
        case .lawnBros:
            let lb = LawnBrosStore.shared
            if let a = lawnBrosArea, !areaLock.isOpen(a) { return .shrink("Locked with Face ID") }
            if !lb.isSignedIn { return .setup(.signInLawnBros) }
            if !lb.hasData { return .content }   // loading (or couldn't load): drawn by the widget at its own size
            return .choose(setup: nil, hasContent: lawnBros().hasContent, calmLine: "No leads or jobs waiting")
        case .paycheck:
            if moneyLocked { return .shrink("Locked with Face ID") }
            if !PaycheckStore.shared.authorized { return .setup(.allowCalendar) }
            return (pay(spec, covered: covered)?.hasContent ?? false) ? .content : .shrink("No shifts found this period")
        case .gym:
            if let a = store.areas.first(where: { $0.kind == "gym" }), !areaLock.isOpen(a) { return .shrink("Locked with Face ID") }
            if gym(spec) != nil { return .content }
            return model.hasHevy ? .shrink("No push, pull or legs sessions yet") : .setup(.connectHevy)
        case .nutrition:
            if let a = nutritionArea, !areaLock.isOpen(a) { return .shrink("Locked with Face ID") }
            return nutritionArea == nil ? .setup(.createNutrition) : .content
        case .habits:
            return habitsSnapshot().hasContent ? .content : .setup(.addHabit)
        case .people:
            let s = people()
            return .choose(setup: s.total == 0 && s.birthday == nil ? .addPerson : nil, hasContent: s.hasContent,
                           calmLine: "Everyone's up to date")
        case .money:
            if moneyLocked { return .shrink("Locked with Face ID") }
            return .choose(setup: nil, hasContent: moneySnapshot().hasContent, calmLine: "Nothing in or out this month yet")
        case .checkin:
            return store.isEnabled(.checkins) ? .content : .setup(.turnOnCheckins)
        case .quickAdd, .assistant:
            return .content
        case .focus:
            return (focus.active == nil && focusMinutesToday == 0) ? .shrink("No focus time today") : .content
        case .inbox:
            return captures.inbox.isEmpty ? .shrink("Nothing to file") : .content
        case .calendar, .leads, .liftProgress, .health, .custom:
            return moreChoice(spec) ?? .content   // WidgetSourcesMore.swift
        case .packages:
            return packagesChoice()   // Life/Orders/PackagesWidget.swift
        case .concerts:
            return concertsChoice()   // Life/Concerts/ConcertsWidget.swift
        }
    }

    /// The size the widget is actually drawn at (empty widgets take one small cell).
    func renderedSize(_ spec: ForgeWidgetSpec, covered: Set<String>) -> ForgeWidgetSize {
        choice(spec, covered: covered).renderedSize(spec.size)
    }
}

/// Reads the stores from the environment and hands `content` a `WidgetSources` (for views that size or
/// preview widgets: Home's grid, the gallery, the settings sheet).
struct WidgetSourcesReader<Content: View>: View {
    @Environment(LifeStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(CloudSync.self) private var cloud
    @Environment(CalendarService.self) private var calendar
    @Environment(HabitsStore.self) private var habits
    @Environment(MoneyStore.self) private var money
    @Environment(AdminStore.self) private var admin
    @Environment(CaptureStore.self) private var captures
    @Environment(FocusStore.self) private var focus
    @Environment(AreaLock.self) private var areaLock
    @ViewBuilder let content: @MainActor (WidgetSources) -> Content

    var body: some View {
        content(WidgetSources(store: store, model: model, cloud: cloud, calendar: calendar, habits: habits, money: money, admin: admin,
                              captures: captures, focus: focus, areaLock: areaLock))
    }
}

/// One widget at the size it's really drawn (an empty one shrinks to a small cell), with the empty half
/// of the row kept for small ones. For the gallery and settings previews.
struct WidgetPreviewRow: View {
    let spec: ForgeWidgetSpec

    var body: some View {
        WidgetSourcesReader { sources in
            HStack(alignment: .top, spacing: WidgetMetrics.spacing) {
                WidgetHost(spec: spec, isPreview: true)
                if sources.renderedSize(spec, covered: []) == .small { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
