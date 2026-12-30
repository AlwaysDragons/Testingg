import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Tasks (small / medium / large, configurable, one-tap check-off)

enum TaskFilter: String, AppEnum {
    case all, tasks, reminders
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Show"
    static let caseDisplayRepresentations: [TaskFilter: DisplayRepresentation] = [
        .all: "To-dos and reminders", .tasks: "To-dos only", .reminders: "Reminders only",
    ]
}

struct TasksWidgetConfig: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Tasks"
    static let description = IntentDescription("Choose what the Tasks widget lists.")

    @Parameter(title: "Show", default: .all) var show: TaskFilter

    init() {}
}

struct TasksWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "ForgeTasks", intent: TasksWidgetConfig.self, provider: Phase3IntentProvider<TasksWidgetConfig>()) { entry in
            TasksWidgetView(snapshot: entry.snapshot, now: entry.date, filter: entry.config.show)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: entry.config.show == .reminders ? "forge://reminders" : "forge://home"))
        }
        .configurationDisplayName("Tasks")
        .description("Today's to-dos and reminders. Tap the circle to finish one.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct TasksWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date
    var filter: TaskFilter = .all

    private var rows: [WidgetSnapshot.TodoItem] {
        snapshot.openTasks.filter {
            switch filter {
            case .all: return true
            case .tasks: return $0.kind == .item
            case .reminders: return $0.kind == .reminder
            }
        }
    }

    /// Left today for this filter (counts from the app, not just the rows that fit).
    private var left: Int {
        switch filter {
        case .all: return snapshot.dueToday + snapshot.overdue + snapshot.remindersDue
        case .tasks: return snapshot.todosLeft
        case .reminders: return snapshot.remindersLeft
        }
    }

    private var maxRows: Int { family == .systemLarge ? 7 : family == .systemMedium ? 3 : 2 }

    var body: some View {
        if snapshot.isBlank3 {
            BlankState(title: "Tasks", snapshot: snapshot)
        } else if snapshot.isDayStale(at: now) {
            // Yesterday's list isn't today's (after midnight its "due today" rows are overdue): don't show it as current.
            VStack(alignment: .leading, spacing: 4) {
                WGlyphHeader(title: filter == .reminders ? "Reminders" : "Today", symbol: filter == .reminders ? "bell.fill" : "checklist", tint: WTint.tasks)
                Spacer(minLength: 0)
                Text("Open Forge to refresh").font(.subheadline).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: family == .systemSmall ? 4 : 6) {
                WGlyphHeader(title: filter == .reminders ? "Reminders" : "Today", symbol: filter == .reminders ? "bell.fill" : "checklist",
                             tint: WTint.tasks, trailing: "\(left) left")
                if rows.isEmpty {
                    Spacer(minLength: 0)
                    Label("All clear", systemImage: "checkmark.circle").font(.subheadline)
                    Spacer(minLength: 0)
                } else {
                    ForEach(rows.prefix(maxRows)) { row($0) }
                    Spacer(minLength: 0)
                }
                if family == .systemLarge {
                    WStrip(text: rows.count > maxRows ? "\(rows.count - maxRows) more in Forge" : "Tap to open Forge", snapshot: snapshot, now: now)
                } else {
                    UpdatedLine(snapshot: snapshot, now: now)
                }
            }
        }
    }

    private func intentButton(_ t: WidgetSnapshot.TodoItem) -> some View {
        // Reminders: the due time is part of the id, so the next occurrence of a repeating one is a new tap.
        let id = t.kind == .item ? snapshot.actionId("task", t.id)
            : snapshot.actionId("reminder", t.id, String(Int(t.due?.timeIntervalSince1970 ?? 0)))
        return Group {
            if t.kind == .item {
                Button(intent: CompleteTaskIntent(itemId: t.id, actionId: id)) { Image(systemName: "circle") }
            } else {
                Button(intent: CompleteReminderIntent(reminderId: t.id, actionId: id)) { Image(systemName: "circle") }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(t.isOverdue ? Color.red : p3Accent(t.accentHex))
        .accessibilityLabel("Complete \(t.title)")
    }

    @ViewBuilder
    private func row(_ t: WidgetSnapshot.TodoItem) -> some View {
        HStack(spacing: 8) {
            intentButton(t).font(.body)
            Link(destination: URL(string: t.kind == .item ? "forge://task/\(t.id)" : "forge://reminders") ?? URL(string: "forge://home")!) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(t.title).font(family == .systemSmall ? .caption : .subheadline).lineLimit(1)
                    if family != .systemSmall, let detail = detail(t) {
                        Text(detail).font(.caption2).foregroundStyle(t.isOverdue ? Color.red : .secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            // Large only: snooze reminders an hour (a second control per row would crowd smaller sizes).
            if family == .systemLarge, t.kind == .reminder {
                Button(intent: SnoozeReminderIntent(reminderId: t.id, minutes: 60,
                                                    actionId: snapshot.actionId("snooze", t.id, String(Int(t.due?.timeIntervalSince1970 ?? 0))))) {
                    Image(systemName: "clock.arrow.circlepath")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("Snooze \(t.title) one hour")
            }
        }
    }

    private func detail(_ t: WidgetSnapshot.TodoItem) -> String? {
        var parts: [String] = []
        if t.isOverdue { parts.append("Overdue") }
        if let d = t.due {
            let cal = Calendar.current
            let comps = cal.dateComponents([.hour, .minute], from: d)
            let hasTime = (comps.hour ?? 0) != 0 || (comps.minute ?? 0) != 0
            if cal.isDate(d, inSameDayAs: now) {
                if hasTime { parts.append(d.formatted(date: .omitted, time: .shortened)) }
            } else if d < now {
                // Overdue from an earlier day: the day, not a bare time that reads as today's.
                parts.append(cal.isDate(d, inSameDayAs: cal.date(byAdding: .day, value: -1, to: now) ?? now) ? "Yesterday" : d.formatted(.dateTime.month(.abbreviated).day()))
            }
        }
        if let a = t.areaName { parts.append(a) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Now / Next (current and next calendar event)

struct NowNextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeNowNext", provider: Phase3Provider()) { entry in
            NowNextView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://home"))
        }
        .configurationDisplayName("Now and next")
        .description("What's on now and what's coming up.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NowNextView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    private var upcoming: [WidgetSnapshot.Event] {
        let cal = Calendar.current
        let tomorrowEnd = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now)) ?? now
        return (snapshot.events ?? []).filter { $0.end > now && $0.start < tomorrowEnd && !$0.isAllDay }.sorted { $0.start < $1.start }
    }

    var body: some View {
        if snapshot.isBlank3 {
            BlankState(title: "Now", snapshot: snapshot)
        } else if snapshot.isStale(at: now) {
            message("Open Forge to refresh")
        } else if snapshot.events == nil {
            message("Calendar is off in Forge")
        } else {
            let current = upcoming.first { $0.start <= now }
            let next = upcoming.filter { $0.start > now }
            VStack(alignment: .leading, spacing: 8) {
                if let current {
                    block("Now", current.title, "until \(current.end.formatted(date: .omitted, time: .shortened))", ends: current.end)
                }
                let count = family == .systemSmall ? (current == nil ? 1 : 0) : family == .systemLarge ? 5 : (current == nil ? 2 : 1)
                ForEach(Array(next.prefix(count).enumerated()), id: \.offset) { i, e in
                    block(i == 0 ? "Next" : "Later", e.title, when(e), ends: nil)
                }
                if current == nil && next.isEmpty {
                    Text("No more events").font(.headline)
                    Text("Today and tomorrow are clear").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                UpdatedLine(snapshot: snapshot, now: now)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func when(_ e: WidgetSnapshot.Event) -> String {
        let time = e.start.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDate(e.start, inSameDayAs: now) ? time : "Tomorrow \(time)"
    }

    private func block(_ label: String, _ title: String, _ detail: String, ends: Date?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(title).font(.headline).lineLimit(family == .systemSmall ? 2 : 1)
            HStack(spacing: 4) {
                Text(detail)
                if let ends, family != .systemSmall {
                    Text("·")
                    Text(timerInterval: now...max(now, ends), countsDown: true).monospacedDigit()
                }
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func message(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Now").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(text).font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
