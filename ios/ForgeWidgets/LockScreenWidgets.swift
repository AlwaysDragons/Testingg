import SwiftUI
import WidgetKit

// Lock Screen accessories: tasks left, water ring, workouts this week (next event already exists in
// NextEventWidget). Health numbers are privacySensitive: hidden while the phone is locked.

struct TasksLeftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeTasksLeft", provider: Phase3Provider()) { entry in
            TasksLeftView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://home"))
        }
        .configurationDisplayName("Tasks left")
        .description("To-dos and reminders left today.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct TasksLeftView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    /// Nil when there's nothing current to show (blank, or a day old).
    private var left: Int? {
        snapshot.isBlank3 || snapshot.isDayStale(at: now) ? nil : snapshot.dueToday + snapshot.overdue + snapshot.remindersDue
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(left.map { $0 == 0 ? "Nothing left today" : "\($0) left today" } ?? "Open Forge to refresh")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(left.map { "\($0) left today" } ?? "Tasks", systemImage: "checklist").font(.headline).widgetAccentable()
                if let first = snapshot.openTasks.first, left != nil {
                    Text(first.title).font(.caption).lineLimit(1)
                    if snapshot.openTasks.count > 1 { Text(snapshot.openTasks[1].title).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                } else {
                    Text(left == nil ? "Open Forge to refresh" : "All clear").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text(left.map { "\($0)" } ?? "–").font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                        .widgetAccentable().minimumScaleFactor(0.5)
                    Text("left").font(.system(size: 9))
                }
            }
            .accessibilityLabel(left.map { WidgetPlural.count($0, "task") + " left today" } ?? "Tasks not up to date")
        }
    }
}

struct WaterRingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeWaterRing", provider: Phase3Provider()) { entry in
            WaterRingView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://nutrition"))
        }
        .configurationDisplayName("Water")
        .description("Today's water against your goal.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct WaterRingView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        let imperial = snapshot.nutrition?.imperial ?? false
        let ml = snapshot.isBlank3 ? nil : snapshot.waterToday(at: now)
        let goal = snapshot.nutrition?.waterGoalMl
        switch family {
        case .accessoryInline:
            if let ml {
                Text(goal.map { "Water \(WaterText.amount(ml, imperial: imperial)) of \(WaterText.amount($0, imperial: imperial))" }
                     ?? "Water \(WaterText.amount(ml, imperial: imperial))").privacySensitive()
            } else {
                Text("Water: open Forge")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label("Water", systemImage: "drop.fill").font(.headline).widgetAccentable().lineLimit(1)
                if let ml {
                    Text(goal.map { "\(WaterText.amount(ml, imperial: imperial)) of \(WaterText.amount($0, imperial: imperial))" }
                         ?? WaterText.amount(ml, imperial: imperial))
                        .font(.caption).lineLimit(1).minimumScaleFactor(0.8).privacySensitive()
                    if let goal, goal > 0 {
                        ProgressView(value: min(1, ml / goal)).privacySensitive()
                    }
                } else {
                    Text("Open Forge to set up").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            if let ml, let goal, goal > 0 {
                Gauge(value: min(ml, goal), in: 0...goal) {
                    Image(systemName: "drop.fill")
                } currentValueLabel: {
                    Text("\(Int((ml / goal * 100).rounded()))").monospacedDigit().privacySensitive()
                }
                .gaugeStyle(.accessoryCircular)
                .privacySensitive()   // the ring's fill shows the amount too
                .accessibilityLabel("Water \(Int((ml / goal * 100).rounded())) percent of goal")
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "drop").font(.title3).widgetAccentable()
                }
                .accessibilityLabel(ml == nil ? "Water not set up" : "Water, no goal set")
            }
        }
    }
}

struct WorkoutsWeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeWorkoutsWeek", provider: Phase3Provider()) { entry in
            WorkoutsWeekView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://gym"))
        }
        .configurationDisplayName("Workouts this week")
        .description("Workouts done this week against your target.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct WorkoutsWeekView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        let w = snapshot.isBlank3 ? nil : snapshot.workoutsThisWeek(at: now)
        switch family {
        case .accessoryInline:
            if let w {
                Text(w.target.map { "\(w.done) of \($0) workouts" } ?? WidgetPlural.count(w.done, "workout") + " this week")
            } else {
                Text("Workouts: open Forge")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label("Gym", systemImage: "dumbbell").font(.headline).widgetAccentable().lineLimit(1)
                if let w {
                    Text(w.target.map { "\(w.done) of \($0) this week" } ?? WidgetPlural.count(w.done, "workout") + " this week")
                        .font(.caption).lineLimit(1)
                    if let target = w.target, target > 0 {
                        ProgressView(value: min(1, Double(w.done) / Double(target)))
                    }
                } else {
                    Text(snapshot.isBlank3 ? snapshot.blankStatus3 : snapshot.gym == nil ? "Connect Hevy in Forge" : "Open Forge to refresh")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            if let w, let target = w.target, target > 0 {
                Gauge(value: Double(min(w.done, target)), in: 0...Double(target)) {
                    Image(systemName: "dumbbell")
                } currentValueLabel: { Text("\(w.done)").monospacedDigit() }
                    .gaugeStyle(.accessoryCircular)
                    .accessibilityLabel("\(w.done) of \(target) workouts this week")
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Text(w.map { "\($0.done)" } ?? "–").font(.system(.title3, design: .rounded, weight: .semibold)).widgetAccentable()
                        Image(systemName: "dumbbell").font(.system(size: 9))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(w.map { WidgetPlural.count($0.done, "workout") + " this week" } ?? "Workouts not up to date")
            }
        }
    }
}
