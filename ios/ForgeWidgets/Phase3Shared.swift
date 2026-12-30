import AppIntents
import SwiftUI
import WidgetKit

// Shared pieces for the Phase 3 widgets: timelines that redraw at event boundaries, the "Updated 2h ago"
// line, blank states, and stable ids for interactive buttons.

/// When a widget should redraw without the app: midnight, when data turns an hour / a day old, when an
/// event starts or ends, when a task turns overdue, and every 15 minutes during a YMCA shift.
enum Phase3Timeline {
    static func dates(for s: WidgetSnapshot, now: Date, calendar: Calendar = .current) -> [Date] {
        var dates: Set<Date> = [now, s.updated.addingTimeInterval(WidgetSnapshot.agingInterval), s.updated.addingTimeInterval(24 * 60 * 60)]
        if let midnight = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) { dates.insert(midnight) }
        for e in s.events ?? [] { dates.insert(e.start); dates.insert(e.end) }
        for t in s.openTasks { if let d = t.due, !t.isOverdue { dates.insert(d) } }
        for sh in s.shifts ?? [] { ShiftEarnings.checkpoints(start: sh.start, end: sh.end, from: now).forEach { dates.insert($0) } }
        let horizon = now.addingTimeInterval(24 * 60 * 60)
        return Array(dates.filter { $0 >= now && $0 <= horizon }.sorted().prefix(80))
    }

    static func timeline(now: Date = Date()) -> Timeline<SnapshotEntry> {
        let snapshot = WidgetSnapshot.load() ?? .notShared
        let entries = dates(for: snapshot, now: now).map { SnapshotEntry(date: $0, snapshot: snapshot) }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(fallbackRefresh)))
    }

    /// The app reloads timelines after every change and the entries above cover every boundary, so this is
    /// only a fallback. Every 30 minutes (48 a day per widget) ran past WidgetKit's daily budget, after which
    /// iOS also drops the reloads the app asks for from the background.
    static let fallbackRefresh: TimeInterval = 2 * 60 * 60

    static func current(_ isPreview: Bool) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: isPreview ? .placeholder3 : (WidgetSnapshot.load() ?? .notShared))
    }
}

struct Phase3Provider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: .placeholder3) }
    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) { completion(Phase3Timeline.current(context.isPreview)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) { completion(Phase3Timeline.timeline()) }
}

/// Entry for widgets with a configuration intent.
struct ConfiguredEntry<Config: WidgetConfigurationIntent>: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let config: Config
}

struct Phase3IntentProvider<Config: WidgetConfigurationIntent>: AppIntentTimelineProvider {
    typealias Entry = ConfiguredEntry<Config>
    typealias Intent = Config

    func placeholder(in context: Context) -> Entry { Entry(date: Date(), snapshot: .placeholder3, config: Config()) }
    func snapshot(for configuration: Config, in context: Context) async -> Entry {
        let e = Phase3Timeline.current(context.isPreview)
        return Entry(date: e.date, snapshot: e.snapshot, config: configuration)
    }
    func timeline(for configuration: Config, in context: Context) async -> Timeline<Entry> {
        let t = Phase3Timeline.timeline()
        return Timeline(entries: t.entries.map { Entry(date: $0.date, snapshot: $0.snapshot, config: configuration) },
                        policy: t.policy)
    }
}

// MARK: - Helpers

func p3Accent(_ hex: String?) -> Color {
    let rgb = hex.flatMap { RGB(hex: $0) } ?? RGB(red: 0.36, green: 0.55, blue: 1)
    return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1)
}

extension WidgetSnapshot {
    /// Signed out, never written, or not readable (sideload without App Group / keychain group).
    var isBlank3: Bool {
        (line == WidgetSnapshot.empty.line || line == WidgetSnapshot.notShared.line) && areas.isEmpty && habits.isEmpty
    }
    var blankStatus3: String { line == WidgetSnapshot.notShared.line ? "Open Forge once" : "Open Forge to get started" }

    /// Stable id for a button in this rendering, so a double tap is queued once.
    func actionId(_ kind: String, _ parts: String...) -> String {
        ([kind] + parts + [String(Int(updated.timeIntervalSince1970))]).joined(separator: ":")
    }

    /// Preview data for the gallery (never shown as real data).
    static var placeholder3: WidgetSnapshot {
        var s = WidgetSnapshot.placeholder
        let now = Date()
        s.tasks = [TodoItem(id: UUID().uuidString, kind: .item, title: "Send invoice", due: now.addingTimeInterval(-3600), isOverdue: true, areaName: "Work"),
                   TodoItem(id: UUID().uuidString, kind: .reminder, title: "Call the dentist", due: now.addingTimeInterval(2 * 3600), isOverdue: false),
                   TodoItem(id: UUID().uuidString, kind: .item, title: "Buy groceries", due: now, isOverdue: false, areaName: "Home")]
        s.nutrition = NutritionToday(day: Calendar.current.startOfDay(for: now), waterMl: 1250, waterGoalMl: 2500,
                                     proteinG: 90, proteinGoalG: 150, calories: 1400, caloriesGoal: 2400)
        s.lawnBros = LawnBrosGlance(openLeads: 3, newQuotes: 1,
                                    leads: [.init(id: "a", isQuote: false, name: "Sam", detail: "Lawn mowing"), .init(id: "b", isQuote: true, name: "Jo", detail: "Mulch")],
                                    jobsToday: [.init(id: "j", time: "9 AM", customer: "Alex", service: "Lawn Mowing", done: false)])
        s.shifts = [ShiftWindow(id: "s", jobName: "Lifeguard", start: now.addingTimeInterval(-3600), end: now.addingTimeInterval(3 * 3600), pay: 60, paidHours: 4)]
        s.money = WidgetSnapshot.Money(month: WidgetSnapshot.Money.monthKey(now), currency: "USD", spent: 1088, budget: 1500)
        return s
    }
}

/// "Updated 2h ago", only once the data is an hour old.
struct UpdatedLine: View {
    let snapshot: WidgetSnapshot
    let now: Date
    var body: some View {
        if !snapshot.isBlank3 && snapshot.isAging(at: now) {
            Text("Updated \(snapshot.updated.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// Blank / not shared state, same wording as the existing widgets.
struct BlankState: View {
    let title: String
    let snapshot: WidgetSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(snapshot.blankStatus3).font(.subheadline).lineLimit(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

func money3(_ v: Double) -> String { v.formatted(.currency(code: "USD")) }
