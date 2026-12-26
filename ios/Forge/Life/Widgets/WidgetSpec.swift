import Foundation

// Home widgets, the model: what kinds exist, their sizes, per-instance settings and the saved layout
// (version 2 of the `home.layout` JSON, migrated from the old one). Pure and unit-tested.
// Views live next to this file (Life/Widgets); data snapshots in WidgetData.swift.

/// Every kind of Home widget. Several instances of one kind can sit on Home with different settings.
enum ForgeWidgetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case nowNext = "now_next", tasks, lawnBros = "lawn_bros", paycheck, gym, nutrition, habits, people, money
    case checkin, quickAdd = "quick_add", assistant
    /// Kept from the first Home cards so nothing saved disappears.
    case focus, inbox
    /// Added from the gallery only (never in the default layout).
    case calendar, leads, liftProgress = "lift_progress", health, custom
    /// Orders and packages (Life/Orders).
    case packages
    /// Shows Claude Duet found (Life/Concerts). Added to Home once the first show arrives.
    case concerts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nowNext: return "Now and next"
        case .tasks: return "Tasks"
        case .lawnBros: return "Lawn Bros"
        case .paycheck: return "YMCA pay"
        case .gym: return "Gym"
        case .nutrition: return "Nutrition"
        case .habits: return "Habits"
        case .people: return "People"
        case .money: return "Money"
        case .checkin: return "Check-in"
        case .quickAdd: return "Quick add"
        case .assistant: return "Assistant"
        case .focus: return "Focus"
        case .inbox: return "Inbox"
        case .calendar: return "Calendar"
        case .leads: return "Leads"
        case .liftProgress: return "Lift progress"
        case .health: return "Health"
        case .custom: return "Custom"
        case .packages: return "Packages"
        case .concerts: return "Concerts"
        }
    }

    var blurb: String {
        switch self {
        case .nowNext: return "What's on now, what's next and the free time between"
        case .tasks: return "Overdue and due today, check off or snooze in place"
        case .lawnBros: return "Leads waiting, next job, rebooks and this month's earnings"
        case .paycheck: return "Next paycheck, earned vs scheduled and your next shift"
        case .gym: return "Next workout and why, this week, days since each split"
        case .nutrition: return "Water, protein and calories against your goals"
        case .habits: return "Today's habits, streaks and the last 7 days"
        case .people: return "Who to reach out to, with text and call"
        case .money: return "Month to date income, expenses and net"
        case .checkin: return "Morning or evening mood and energy, one tap each"
        case .quickAdd: return "Type or say anything; Forge files it"
        case .assistant: return "One suggestion from your real data, with the reason"
        case .focus: return "Minutes focused today"
        case .inbox: return "Captures waiting to be filed"
        case .calendar: return "Today's timeline from your chosen calendars"
        case .leads: return "Lawn Bros leads waiting for a reply, with text and call"
        case .liftProgress: return "One lift's latest top set and its trend"
        case .health: return "Steps, sleep, resting heart rate and readiness"
        case .custom: return "Any number you track, with its trend"
        case .packages: return "Packages arriving today and on the way, from Gmail and USPS"
        case .concerts: return "Shows near you from Claude Duet, waiting for a yes or no"
        }
    }

    /// The signature area (color + symbol) of the widget.
    var area: DSArea {
        switch self {
        case .nowNext, .calendar: return .calendar
        case .tasks, .inbox: return .tasks
        case .lawnBros, .leads: return .lawnBros
        case .paycheck, .money: return .money
        case .gym, .liftProgress: return .gym
        case .health: return .health
        case .nutrition: return .nutrition
        case .habits: return .habits
        case .people: return .people
        case .checkin: return .health
        case .quickAdd, .assistant, .focus, .custom, .packages, .concerts: return .custom
        }
    }

    var symbol: String {
        switch self {
        case .nowNext: return "calendar"
        case .tasks: return "checklist"
        case .paycheck: return "dollarsign.circle"
        case .money: return "creditcard"
        case .checkin: return "sun.horizon"
        case .quickAdd: return "plus"
        case .assistant: return "sparkles"
        case .focus: return "timer"
        case .inbox: return "tray"
        case .calendar: return "calendar.day.timeline.left"
        case .leads: return "bubble.left.and.bubble.right"
        case .liftProgress: return "chart.line.uptrend.xyaxis"
        case .custom: return "chart.xyaxis.line"
        case .packages: return "shippingbox"
        case .concerts: return "music.mic"
        default: return area.symbol
        }
    }

    /// Sizes that make sense for the kind (Quick add has no large layout).
    var sizes: [ForgeWidgetSize] {
        switch self {
        case .quickAdd, .focus, .inbox: return [.small, .wide]
        case .checkin: return [.small, .wide]
        default: return ForgeWidgetSize.allCases
        }
    }

    var defaultSize: ForgeWidgetSize {
        switch self {
        case .nowNext, .tasks, .lawnBros, .paycheck, .gym, .nutrition, .calendar, .leads: return .wide
        default: return .small
        }
    }

    /// In-place actions the widget can show (`settings.actions` picks from these, in this order).
    var availableActions: [ForgeWidgetAction] {
        switch self {
        case .nowNext: return [.addTaskToGap, .directions]
        case .tasks: return [.checkOff, .snooze, .add]
        case .lawnBros: return [.text, .call, .markContacted, .newQuote]
        case .paycheck: return [.switchPeriod]
        case .gym: return [.startWorkout, .swapDay, .askCoach]
        case .nutrition: return [.water, .repeatMeal, .logMeal]
        case .habits: return [.completeHabit]
        case .people: return [.logTime, .text, .call]
        case .money: return [.addExpense]
        case .checkin: return [.mood, .energy]
        case .quickAdd: return [.add]
        case .assistant: return [.doIt, .dismiss, .askMore]
        case .focus, .inbox: return []
        case .calendar: return [.addEvent]
        case .leads: return [.text, .call, .markContacted]
        case .liftProgress: return [.switchLift]
        case .health: return [.syncHealth]
        case .custom, .packages, .concerts: return []
        }
    }

    /// What the widget can lead with (`settings.metric`). Empty when there's no choice.
    var metricOptions: [(id: String, title: String)] {
        switch self {
        case .tasks: return [("all", "Tasks and reminders"), ("reminders", "Reminders only"), ("items", "Tasks only")]
        case .nutrition: return [("water", "Water"), ("protein", "Protein"), ("calories", "Calories")]
        case .lawnBros: return [("leads", "Leads waiting"), ("jobs", "Next job"), ("earned", "Earned this month")]
        case .money: return [("net", "Net"), ("income", "Income"), ("expenses", "Expenses")]
        case .gym: return [("next", "Next workout"), ("week", "This week")]
        case .health: return [("steps", "Steps"), ("readiness", "Readiness"), ("sleep", "Sleep")]
        default: return []
        }
    }
}

/// Small = one grid cell (1×1), wide = a full row (2×1), large = a full row, twice as tall (2×2).
enum ForgeWidgetSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case small, wide, large

    var id: String { rawValue }
    var title: String {
        switch self {
        case .small: return "Small"
        case .wide: return "Wide"
        case .large: return "Large"
        }
    }
    /// Columns (of 2) and rows the widget spans.
    var columns: Int { self == .small ? 1 : 2 }
    var rows: Int { self == .large ? 2 : 1 }

    /// The next size in the kind's list (for the one-tap resize in edit mode).
    func next(in sizes: [ForgeWidgetSize]) -> ForgeWidgetSize {
        guard let i = sizes.firstIndex(of: self), !sizes.isEmpty else { return sizes.first ?? self }
        return sizes[(i + 1) % sizes.count]
    }
}

/// Buttons a widget can show in its action row.
enum ForgeWidgetAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case addTaskToGap = "add_task_to_gap", directions
    case checkOff = "check_off", snooze, add
    case text, call, markContacted = "mark_contacted", newQuote = "new_quote"
    case switchPeriod = "switch_period"
    case startWorkout = "start_workout", swapDay = "swap_day", askCoach = "ask_coach"
    case water, repeatMeal = "repeat_meal", logMeal = "log_meal"
    case completeHabit = "complete_habit"
    case logTime = "log_time"
    case addExpense = "add_expense"
    case mood, energy
    case doIt = "do_it", dismiss, askMore = "ask_more"
    case addEvent = "add_event", switchLift = "switch_lift", syncHealth = "sync_health"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .addTaskToGap: return "Add task to this gap"
        case .directions: return "Directions"
        case .checkOff: return "Check off"
        case .snooze: return "Snooze"
        case .add: return "Add"
        case .text: return "Text"
        case .call: return "Call"
        case .markContacted: return "Mark contacted"
        case .newQuote: return "New quote"
        case .switchPeriod: return "This / next period"
        case .startWorkout: return "Start in Hevy"
        case .swapDay: return "Swap day"
        case .askCoach: return "Ask coach"
        case .water: return "Add water"
        case .repeatMeal: return "Repeat a meal"
        case .logMeal: return "Log a meal"
        case .completeHabit: return "Complete habit"
        case .logTime: return "Log time together"
        case .addExpense: return "Add expense"
        case .mood: return "Mood"
        case .energy: return "Energy"
        case .doIt: return "Do it"
        case .dismiss: return "Dismiss"
        case .askMore: return "Ask more"
        case .addEvent: return "Add event"
        case .switchLift: return "Switch lift"
        case .syncHealth: return "Sync now"
        }
    }

    var symbol: String {
        switch self {
        case .addTaskToGap: return "plus.circle"
        case .directions: return "car"
        case .checkOff: return "checkmark.circle"
        case .snooze: return "moon"
        case .add: return "plus"
        case .text: return "message"
        case .call: return "phone"
        case .markContacted: return "checkmark.bubble"
        case .newQuote: return "doc.text"
        case .switchPeriod: return "arrow.left.arrow.right"
        case .startWorkout: return "play.fill"
        case .swapDay: return "arrow.triangle.2.circlepath"
        case .askCoach: return "sparkles"
        case .water: return "drop"
        case .repeatMeal: return "arrow.counterclockwise"
        case .logMeal: return "fork.knife"
        case .completeHabit: return "checkmark"
        case .logTime: return "person.2"
        case .addExpense: return "minus.circle"
        case .mood: return "face.smiling"
        case .energy: return "bolt"
        case .doIt: return "checkmark"
        case .dismiss: return "xmark"
        case .askMore: return "bubble.left"
        case .addEvent: return "calendar.badge.plus"
        case .switchLift: return "arrow.left.arrow.right"
        case .syncHealth: return "arrow.clockwise"
        }
    }
}

/// Per-instance settings. Every field is optional so older saves keep decoding.
struct ForgeWidgetSettings: Codable, Equatable, Hashable, Sendable {
    /// One of the kind's `metricOptions` ids; nil = the kind's default (first option).
    var metric: String? = nil
    /// Which action buttons show; nil = all of the kind's `availableActions`.
    var actions: [ForgeWidgetAction]? = nil
    /// A `DSArea` raw value to recolor the widget; nil = the kind's own color.
    var accent: String? = nil
    /// Small extra choices (e.g. "period": "next" for YMCA pay). Strings only, so it stays easy to sync.
    var options: [String: String]? = nil

    func option(_ key: String) -> String? { options?[key] }

    mutating func setOption(_ key: String, _ value: String?) {
        var o = options ?? [:]
        o[key] = value
        options = o.isEmpty ? nil : o
    }

    /// The actions to show for a kind, in the kind's order, limited to what it supports.
    func shownActions(for kind: ForgeWidgetKind) -> [ForgeWidgetAction] {
        let all = kind.availableActions
        guard let chosen = actions else { return all }
        return all.filter(chosen.contains)
    }

    func metric(for kind: ForgeWidgetKind) -> String? {
        let ids = kind.metricOptions.map(\.id)
        if let metric, ids.contains(metric) { return metric }
        return ids.first
    }
}

/// One widget on Home: an instance of a kind with its own size and settings.
struct ForgeWidgetSpec: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// Stable instance id; the order token is "w:" + id. Migrated widgets keep their old raw value
    /// ("lawn_bros", "paycheck"...) so saved order tokens still match.
    var id: String
    var kind: ForgeWidgetKind
    var size: ForgeWidgetSize
    var settings = ForgeWidgetSettings()
    /// Pinned widgets never move when Smart order is on.
    var pinned = false

    init(id: String = ForgeWidgetSpec.newId(), kind: ForgeWidgetKind, size: ForgeWidgetSize? = nil,
         settings: ForgeWidgetSettings = ForgeWidgetSettings(), pinned: Bool = false) {
        self.id = id
        self.kind = kind
        self.size = size.flatMap { kind.sizes.contains($0) ? $0 : nil } ?? kind.defaultSize
        self.settings = settings
        self.pinned = pinned
    }

    var token: String { "w:" + id }

    static func newId() -> String { String(UUID().uuidString.lowercased().prefix(8)) }

    // Tolerant decoding: an unknown kind (from a newer build) fails this one widget, not the layout.
    enum CodingKeys: String, CodingKey { case id, kind, size, settings, pinned }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(ForgeWidgetKind.self, forKey: .kind)
        let s = (try? c.decode(ForgeWidgetSize.self, forKey: .size)) ?? kind.defaultSize
        size = kind.sizes.contains(s) ? s : kind.defaultSize
        settings = (try? c.decode(ForgeWidgetSettings.self, forKey: .settings)) ?? ForgeWidgetSettings()
        pinned = (try? c.decode(Bool.self, forKey: .pinned)) ?? false
    }
}

// MARK: - Layout (home.layout, version 2)

/// Everything Home saves: widget instances, the order of widgets and area cards, Smart order.
/// Stored on the phone (`home.layout`) and in the cloud (`user_settings.features.home_layout`).
struct HomeWidgetLayout: Codable, Equatable, Sendable {
    static let currentVersion = 2

    var version = HomeWidgetLayout.currentVersion
    /// Order tokens: "a:<area uuid>" for area cards, "w:<instance id>" for widgets.
    var order: [String] = []
    var widgets: [ForgeWidgetSpec] = []
    /// Move what matters now to the top (pinned widgets stay put).
    var smartOrder = false
    /// Last change, so the newer of the phone and cloud copies wins.
    var updatedAt: Date = .distantPast

    init(order: [String] = [], widgets: [ForgeWidgetSpec] = [], smartOrder: Bool = false, updatedAt: Date = .distantPast) {
        self.order = order
        self.widgets = widgets
        self.smartOrder = smartOrder
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey { case version, order, widgets, smartOrder = "smart_order", updatedAt = "updated_at" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decode(Int.self, forKey: .version)) ?? HomeWidgetLayout.currentVersion
        order = (try? c.decode([String].self, forKey: .order)) ?? []
        // One widget that can't be read (a kind from a newer build) is skipped, not the whole layout.
        let raw = (try? c.decode([LossyWidget].self, forKey: .widgets)) ?? []
        widgets = raw.compactMap(\.spec)
        smartOrder = (try? c.decode(Bool.self, forKey: .smartOrder)) ?? false
        let seconds = (try? c.decode(Double.self, forKey: .updatedAt)) ?? 0
        updatedAt = seconds > 0 ? Date(timeIntervalSince1970: seconds) : .distantPast
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(order, forKey: .order)
        try c.encode(widgets, forKey: .widgets)
        try c.encode(smartOrder, forKey: .smartOrder)
        try c.encode(updatedAt == .distantPast ? 0 : updatedAt.timeIntervalSince1970, forKey: .updatedAt)
    }

    private struct LossyWidget: Decodable {
        let spec: ForgeWidgetSpec?
        init(from decoder: Decoder) throws { spec = try? ForgeWidgetSpec(from: decoder) }
    }

    // MARK: Encode / decode with migration

    var encoded: String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// Reads a saved layout: version 2 as is, the first Home layout (`order`, `widgets` as raw values,
    /// `wide`) migrated, anything else (empty, unreadable) as nil.
    static func decode(_ s: String) -> HomeWidgetLayout? {
        guard let data = s.data(using: .utf8), !data.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if (obj["version"] as? Int ?? 0) >= 2 {
            return try? JSONDecoder().decode(HomeWidgetLayout.self, from: data)
        }
        guard let old = try? JSONDecoder().decode(HomeLayout.Saved.self, from: data) else { return nil }
        return migrate(old)
    }

    /// The first Home layout → version 2. Keeps every widget, its wide/small size and the whole order
    /// (area tokens included). Old widgets keep their raw value as instance id so tokens still match.
    /// Today → Now/Next, Reminders → Tasks (reminders only).
    static func migrate(_ old: HomeLayout.Saved) -> HomeWidgetLayout {
        var specs: [ForgeWidgetSpec] = []
        for w in old.widgets where !specs.contains(where: { $0.id == w.rawValue }) {
            let wide = old.wide.contains(w)
            var settings = ForgeWidgetSettings()
            let kind: ForgeWidgetKind
            switch w {
            case .today: kind = .nowNext
            case .reminders: kind = .tasks; settings.metric = "reminders"
            case .people: kind = .people
            case .money: kind = .money
            case .habits: kind = .habits
            case .focus: kind = .focus
            case .lawnBros: kind = .lawnBros
            case .inbox: kind = .inbox
            case .paycheck: kind = .paycheck
            }
            specs.append(ForgeWidgetSpec(id: w.rawValue, kind: kind, size: wide ? .wide : .small, settings: settings))
        }
        return HomeWidgetLayout(order: old.order, widgets: specs)
    }

    /// What a fresh Home starts with: the widgets that answer "what now" first.
    static func defaultLayout() -> HomeWidgetLayout {
        let kinds: [(ForgeWidgetKind, ForgeWidgetSize)] = [
            (.nowNext, .wide), (.tasks, .wide), (.paycheck, .small), (.lawnBros, .small),
            (.gym, .wide), (.nutrition, .small), (.habits, .small),
        ]
        let specs = kinds.map { ForgeWidgetSpec(id: $0.0.rawValue, kind: $0.0, size: $0.1) }
        return HomeWidgetLayout(order: specs.map(\.token), widgets: specs)
    }

    /// The starting widgets this layout doesn't have yet, added after everything already there (used
    /// once, when the first Home layout is migrated, so the new widgets show up without moving anything).
    func addingMissingDefaults() -> HomeWidgetLayout {
        var out = self
        for d in HomeWidgetLayout.defaultLayout().widgets where !out.widgets.contains(where: { $0.kind == d.kind }) {
            out.add(d.kind, size: d.size, atTop: false)
        }
        return out
    }

    // MARK: Editing

    func widget(_ id: String) -> ForgeWidgetSpec? { widgets.first { $0.id == id } }

    /// Adds an instance at the top (or after `after`), returns its id.
    @discardableResult
    mutating func add(_ kind: ForgeWidgetKind, size: ForgeWidgetSize? = nil, settings: ForgeWidgetSettings = ForgeWidgetSettings(),
                      atTop: Bool = true) -> String {
        // The first instance of a kind uses the kind's raw value (readable, matches older saves).
        let id = widgets.contains(where: { $0.id == kind.rawValue }) ? ForgeWidgetSpec.newId() : kind.rawValue
        let spec = ForgeWidgetSpec(id: id, kind: kind, size: size, settings: settings)
        widgets.append(spec)
        order.removeAll { $0 == spec.token }
        if atTop { order.insert(spec.token, at: 0) } else { order.append(spec.token) }
        return id
    }

    /// A copy of an instance right after it, with the same settings.
    @discardableResult
    mutating func duplicate(_ id: String) -> String? {
        guard let w = widget(id) else { return nil }
        let copy = ForgeWidgetSpec(id: ForgeWidgetSpec.newId(), kind: w.kind, size: w.size, settings: w.settings)
        widgets.append(copy)
        if let i = order.firstIndex(of: w.token) { order.insert(copy.token, at: i + 1) } else { order.append(copy.token) }
        return copy.id
    }

    mutating func remove(_ id: String) {
        widgets.removeAll { $0.id == id }
        order.removeAll { $0 == "w:" + id }
    }

    mutating func update(_ spec: ForgeWidgetSpec) {
        guard let i = widgets.firstIndex(where: { $0.id == spec.id }) else { return }
        widgets[i] = spec
    }

    mutating func setSize(_ id: String, _ size: ForgeWidgetSize) {
        guard var w = widget(id), w.kind.sizes.contains(size) else { return }
        w.size = size
        update(w)
    }

    /// Moves `token` to just before `target` (or to the end when target is nil). Tokens not in the
    /// saved order yet (new areas) are added where they're dropped.
    mutating func move(_ token: String, before target: String?) {
        guard token != target else { return }
        order.removeAll { $0 == token }
        if let target, let i = order.firstIndex(of: target) { order.insert(token, at: i) } else { order.append(token) }
    }
}

// MARK: - Entries on Home (areas + widgets, merged)

enum HomeEntry: Hashable, Identifiable, Sendable {
    case area(UUID)
    case widget(ForgeWidgetSpec)

    var id: String {
        switch self {
        case .area(let id): return "a:" + id.uuidString.lowercased()
        case .widget(let w): return w.token
        }
    }

    var size: ForgeWidgetSize {
        if case .widget(let w) = self { return w.size }
        return .small
    }

    var isPinned: Bool {
        if case .widget(let w) = self { return w.pinned }
        return false
    }
}

extension HomeWidgetLayout {
    /// Widgets keep their saved slots; area slots are filled in the areas' own order (sort_order, which
    /// syncs), same rule as the first Home. New areas and widgets go at the end.
    func entries(areas: [UUID]) -> [HomeEntry] {
        let byId = Dictionary(widgets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var queue = areas[...]
        var placed = Set<String>()
        var out: [HomeEntry] = []
        for token in order {
            if token.hasPrefix("w:") {
                let id = String(token.dropFirst(2))
                if let w = byId[id], !placed.contains(id) { out.append(.widget(w)); placed.insert(id) }
            } else if token.hasPrefix("a:"), let next = queue.popFirst() {
                out.append(.area(next))
            }
        }
        out += queue.map { .area($0) }
        out += widgets.filter { !placed.contains($0.id) }.map { .widget($0) }
        return out
    }
}

// MARK: - Grid packing

/// Packs Home's entries into rows of a 2-column grid: two smalls share a row, wide and large take a
/// row each (large is twice as tall). A small with no small after it gets a half row. Order is kept.
enum HomeGrid {
    struct Row: Equatable, Sendable {
        var indexes: [Int]
        var size: ForgeWidgetSize
    }

    static func rows(_ sizes: [ForgeWidgetSize]) -> [Row] {
        var rows: [Row] = []
        var pending: Int?
        for (i, s) in sizes.enumerated() {
            if s == .small {
                if let p = pending { rows.append(Row(indexes: [p, i], size: .small)); pending = nil } else { pending = i }
            } else {
                if let p = pending { rows.append(Row(indexes: [p], size: .small)); pending = nil }
                rows.append(Row(indexes: [i], size: s))
            }
        }
        if let p = pending { rows.append(Row(indexes: [p], size: .small)) }
        return rows
    }
}
