import ActivityKit
import SwiftUI
import WidgetKit

// Home Screen, Lock Screen and StandBy widgets + the focus timer Live Activity.
// Data comes from the snapshot the app writes into the App Group (`WidgetSnapshot`).

@main
struct ForgeWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        NextEventWidget()
        OverdueWidget()
        WorkoutWidget()
        HabitsWidget()
        NextPaycheckWidget()
        CaptureWidget()
        FocusLiveActivity()
        ConcertsWidget()   // ConcertsWidgets.swift
        Phase3WidgetBundle().body   // Tasks, Now/Next, Lawn Bros, Nutrition, YMCA pay, Gym week, Lock Screen, Live Activities, Controls
    }
}

// MARK: - Timeline

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: .placeholder) }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: Date(), snapshot: context.isPreview ? .placeholder : (WidgetSnapshot.load() ?? .notShared)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshot.load() ?? .notShared
        // A second entry at midnight so yesterday's checked-off habits reset even if the app isn't opened.
        let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) ?? now
        // Also redraw when an event starts or ends (next event moves on) and when the data turns a day old.
        var dates: Set<Date> = [now, midnight, snapshot.updated.addingTimeInterval(24 * 60 * 60)]
        for e in snapshot.events ?? [] { dates.insert(e.start); dates.insert(e.end) }
        // The day after payday the paycheck shown is out of date: redraw so it says so.
        if let p = snapshot.paycheck, let after = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: p.date)) {
            dates.insert(after)
            // Earned pay moves when a shift ends.
            for shift in p.shiftList ?? [] { dates.insert(shift.end) }
        }
        let horizon = now.addingTimeInterval(48 * 60 * 60)
        let entries = dates.filter { $0 >= now && $0 <= horizon }.sorted().map { SnapshotEntry(date: $0, snapshot: snapshot) }
        // The app reloads timelines whenever data changes; this is only a fallback refresh (see Phase3Timeline).
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(Phase3Timeline.fallbackRefresh))))
    }
}

private func accent(_ hex: String) -> Color {
    let rgb = RGB(hex: hex) ?? RGB(red: 0.36, green: 0.55, blue: 1)
    return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1)
}

// MARK: - Today widget (small, medium, Lock Screen, StandBy)

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeToday", provider: SnapshotProvider()) { entry in
            TodayWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://home"))
        }
        .configurationDisplayName("Today")
        .description("What's due and how your areas are doing.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    var now = Date()

    /// A day-old snapshot's counts and briefing aren't today's: say so instead of showing them as current.
    private var stale: Bool { !snapshot.isBlank && snapshot.isDayStale(at: now) }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(snapshot.isBlank ? snapshot.blankStatus : stale ? "Open Forge to refresh" : counts)
        case .accessoryCircular:
            if let r = snapshot.readiness, !stale {
                Gauge(value: Double(r), in: 0...100) { Image(systemName: "heart") } currentValueLabel: { Text("\(r)") }
                    .gaugeStyle(.accessoryCircular)
                    .privacySensitive()   // readiness is a health number: hidden while locked
            } else {
                VStack(spacing: 0) {
                    Text(snapshot.isBlank || stale ? "–" : "\(snapshot.dueToday + snapshot.overdue)").font(.title3.weight(.semibold))
                    Text("due").font(.caption2)
                }
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.isBlank || stale ? "Forge" : counts).font(.headline).widgetAccentable().lineLimit(1)
                Text(stale ? "Open Forge to refresh" : snapshot.line).font(.caption).lineLimit(2)
            }
        case .systemMedium:
            // Briefing line on the left, up to two area tiles side by side, and the bottom strip.
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        WGlyphHeader(title: "Today", symbol: "sun.max.fill", tint: WTint.today)
                        Text(stale ? "Open Forge to refresh" : snapshot.line).font(.subheadline.weight(.medium)).lineLimit(3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(snapshot.areas.prefix(stale ? 0 : 2)) { tile($0).frame(maxWidth: 100, alignment: .leading) }
                    }
                }
                Spacer(minLength: 0)
                // Today's counts, or "Updated 2h ago" once the data is an hour old.
                if !stale { WStrip(text: counts, snapshot: snapshot, now: now) }
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                if let first = snapshot.areas.first, !stale {
                    tile(first)
                } else if !snapshot.isBlank, !stale {
                    // No pinned area: today's open count is the hero number instead of an empty corner.
                    WGlyphHeader(title: "Today", symbol: "sun.max.fill", tint: WTint.today)
                    Text("\(snapshot.dueToday + snapshot.overdue)")
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(snapshot.overdue > 0 ? Color.red : Color.primary)   // red only when something is late
                        .contentTransition(.numericText())
                        .accessibilityLabel("\(snapshot.dueToday + snapshot.overdue) open today")
                } else {
                    WGlyphHeader(title: "Today", symbol: "sun.max.fill", tint: WTint.today)
                }
                Spacer(minLength: 0)
                if snapshot.isBlank {
                    Text(snapshot.line).font(.subheadline).lineLimit(3)
                } else if stale {
                    Text("Open Forge to refresh").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                } else {
                    Text(counts).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
    }

    private var counts: String {
        var parts = ["\(snapshot.dueToday) due"]
        if snapshot.overdue > 0 { parts.append("\(snapshot.overdue) overdue") }
        if snapshot.remindersDue > 0 { parts.append(WidgetPlural.count(snapshot.remindersDue, "reminder")) }
        return parts.joined(separator: " · ")
    }

    private func tile(_ a: WidgetSnapshot.AreaTile) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            WGlyphHeader(title: a.name, symbol: a.symbol, tint: accent(a.accentHex))
            Text(a.value).font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .privacySensitive()   // can be money (Money area) or health numbers
            Text(a.label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

// Snapshot states the new widgets share: nothing written yet / signed out, or older than a day.
private extension WidgetSnapshot {
    /// Signed out / never written (`empty`), or nothing readable at all (`notShared`).
    var isBlank: Bool {
        (line == WidgetSnapshot.empty.line || line == WidgetSnapshot.notShared.line) && areas.isEmpty && habits.isEmpty
    }
    /// Short status for a blank snapshot.
    var blankStatus: String { line == WidgetSnapshot.notShared.line ? "Open Forge once" : "Open Forge to get started" }
}

private func dayWord(_ d: Date, from now: Date, calendar: Calendar = .current) -> String {
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)).day ?? 0
    switch days {
    case ..<1: return "today"
    case 1: return "yesterday"
    default: return "\(days) days ago"
    }
}

// MARK: - Next event (Lock Screen + small)

struct NextEventWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeNextEvent", provider: SnapshotProvider()) { entry in
            NextEventView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://home"))
        }
        .configurationDisplayName("Next event")
        .description("Your next calendar event.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .systemSmall])
    }
}

struct NextEventView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    /// Title and detail lines; nil event = an honest status instead.
    private var lines: (title: String, detail: String, event: WidgetSnapshot.Event?) {
        if snapshot.isBlank { return ("Next event", snapshot.blankStatus, nil) }
        if snapshot.isStale(at: now) { return ("Next event", "Open Forge to refresh", nil) }
        guard snapshot.events != nil else { return ("Next event", "Calendar is off in Forge", nil) }
        guard let e = snapshot.nextEvent(at: now) else { return ("No more events", "Today and tomorrow are clear", nil) }
        return (e.title, when(e), e)
    }

    private func when(_ e: WidgetSnapshot.Event) -> String {
        let cal = Calendar.current
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        let today = cal.isDate(e.start, inSameDayAs: now) || e.start < now
        if e.isAllDay { return today ? "All day" : "Tomorrow · all day" }
        if e.start <= now { return "Now · until \(time(e.end))" }
        return today ? time(e.start) : "Tomorrow \(time(e.start))"
    }

    var body: some View {
        let l = lines
        switch family {
        case .accessoryInline:
            if let e = l.event {
                Text(e.isAllDay ? e.title : "\(when(e)) \(e.title)")
            } else {
                Text(l.title == "Next event" ? l.detail : l.title)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(l.event.map { when($0) } ?? "Calendar", systemImage: "calendar")
                    .font(.caption).widgetAccentable().lineLimit(1)
                Text(l.title).font(.headline).lineLimit(2)
                if l.event == nil { Text(l.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 4) {
                WGlyphHeader(title: "Next up", symbol: "calendar", tint: WTint.calendar)
                Spacer(minLength: 0)
                Text(l.title).font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(3)
                Text(l.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Overdue count (Lock Screen)

struct OverdueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeOverdue", provider: SnapshotProvider()) { entry in
            OverdueView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://home"))
        }
        .configurationDisplayName("Overdue")
        .description("Overdue to-dos and reminders.")
        .supportedFamilies([.accessoryCircular, .accessoryInline])
    }
}

struct OverdueView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    /// No number when there's nothing real to show (signed out, or a day old).
    private var count: Int? { snapshot.isBlank || snapshot.isDayStale(at: now) ? nil : snapshot.overdue }

    var body: some View {
        switch family {
        case .accessoryInline:
            if let count {
                Text(count == 0 ? "Nothing overdue" : "\(count) overdue")
            } else {
                Text("Open Forge to refresh")
            }
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text(count.map { "\($0)" } ?? "–")
                        .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                        .minimumScaleFactor(0.5).lineLimit(1).widgetAccentable()
                    Text("overdue").font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .padding(4)
            }
            .accessibilityLabel(count.map { "\($0) overdue" } ?? "Overdue count not up to date")
        }
    }
}

// MARK: - Today's workout (small + Lock Screen)

struct WorkoutWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeWorkout", provider: SnapshotProvider()) { entry in
            WorkoutView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://gym"))
        }
        .configurationDisplayName("Today's workout")
        .description("Today's planned split and whether it's done.")
        .supportedFamilies([.systemSmall, .accessoryRectangular])
    }
}

struct WorkoutView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    /// Headline, detail and whether today's workout is done (nil = not known for today).
    private var state: (title: String, detail: String, done: Bool?) {
        if snapshot.isBlank { return ("Gym", snapshot.blankStatus, nil) }
        guard let written = snapshot.gym else { return ("No workouts yet", "Connect Hevy in Forge", nil) }
        guard let g = snapshot.gymToday(at: now) else {
            // Written on an earlier day: today's plan isn't known, only the last workout.
            let last = written.lastWorkout.map { "Last workout \(dayWord($0, from: now))" } ?? "No workouts logged"
            return ("Open Forge", last, nil)
        }
        if g.trainedToday { return ("Done", g.doneTitle ?? "Workout logged today", true) }
        let week = g.target.map { "\(g.thisWeek) of \($0) this week" } ?? "\(g.thisWeek) this week"
        if g.isTrainingDay { return (g.focus.map { "\($0) day" } ?? "Gym day", "Not done yet · \(week)", false) }
        let last = g.lastWorkout.map { " · last \(dayWord($0, from: now))" } ?? ""
        return ("Rest day", week + last, nil)
    }

    var body: some View {
        let s = state
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("Gym", systemImage: s.done == true ? "checkmark.circle.fill" : "dumbbell")
                    .font(.caption).widgetAccentable()
                Text(s.title).font(.headline).lineLimit(1)
                Text(s.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 4) {
                WGlyphHeader(title: "Workout", symbol: "dumbbell.fill", tint: WTint.gym)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if s.done == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    Text(s.title).font(.system(.title3, design: .rounded, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                }
                Text(s.detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Next YMCA paycheck (small + Lock Screen)

struct NextPaycheckWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeNextPaycheck", provider: SnapshotProvider()) { entry in
            NextPaycheckView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://pay"))
        }
        .configurationDisplayName("Next paycheck")
        .description("Estimated gross pay from your YMCA shifts in Calendar.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct NextPaycheckView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot
    let now: Date

    /// The paycheck, or nil with an honest status line (no made-up numbers).
    private var state: (paycheck: WidgetSnapshot.Paycheck?, status: String) {
        if snapshot.isBlank { return (nil, snapshot.blankStatus) }
        guard let p = snapshot.paycheck else { return (nil, "Allow Calendar in Forge → YMCA pay") }
        if p.date < Calendar.current.startOfDay(for: now) || snapshot.isStale(at: now) { return (nil, "Open Forge to refresh") }
        return (p, "")
    }

    private func money(_ v: Double) -> String { v.formatted(.currency(code: "USD")) }
    private func day(_ d: Date) -> String {
        Calendar.current.isDate(d, inSameDayAs: now) ? "today" : d.formatted(.dateTime.month(.abbreviated).day())
    }
    private func hours(_ h: Double) -> String {
        let r = (h * 100).rounded() / 100
        return "\(r.formatted(.number.precision(.fractionLength(0...2)))) \(r == 1 ? "hr" : "hrs")"
    }
    private func line(_ p: WidgetSnapshot.Paycheck) -> String {
        // Shifts still ahead: say what's earned so far, so the total reads as a projection.
        if let earned = p.earned(at: now), let left = p.remaining(at: now), left > 0 {
            return "\(money(earned)) earned · \(left) to go"
        }
        return "\(p.shifts) \(p.shifts == 1 ? "shift" : "shifts") · \(hours(p.hours))"
    }
    /// True while some shift in the period hasn't ended (the total is a projection).
    private func isProjected(_ p: WidgetSnapshot.Paycheck) -> Bool { (p.remaining(at: now) ?? 0) > 0 }

    var body: some View {
        let s = state
        switch family {
        case .accessoryCircular:
            PaycheckCircularView(snapshot: snapshot, now: now)   // BudgetWidget.swift
        case .accessoryInline:
            if let p = s.paycheck {
                Text("\(money(p.gross))\(isProjected(p) ? " projected" : "") on \(day(p.date))").privacySensitive()
            } else {
                Text(s.status)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("Next paycheck", systemImage: "dollarsign.circle").font(.caption).widgetAccentable().lineLimit(1)
                if let p = s.paycheck {
                    Text("\(money(p.gross)) on \(day(p.date))").font(.headline).lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
                    Text(line(p)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
                } else {
                    Text(s.status).font(.caption).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 4) {
                WGlyphHeader(title: "Next paycheck", symbol: "dollarsign", tint: WTint.money)
                Spacer(minLength: 0)
                if let p = s.paycheck {
                    Text(money(p.gross))
                        .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6).privacySensitive()
                    Text("\(isProjected(p) ? "projected " : "")on \(day(p.date))").font(.subheadline).lineLimit(1)
                    Text(isProjected(p) ? line(p) : p.earlyDate.map { "May come \($0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))" } ?? line(p))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2).privacySensitive()
                } else {
                    Text(s.status).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Habits widget (one-tap check-off)

struct HabitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeHabits", provider: SnapshotProvider()) { entry in
            HabitsWidgetView(snapshot: entry.snapshot, day: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "forge://home"))
        }
        .configurationDisplayName("Habits")
        .description("Check off today's habits.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct HabitsWidgetView: View {
    let snapshot: WidgetSnapshot
    var day = Date()

    /// "Done today" from a snapshot written on an earlier day is stale: show the habit as open again
    /// (a tap made today still shows as done; see `Habit.isDone`).
    private func isDone(_ h: WidgetSnapshot.Habit) -> Bool { h.isDone(at: day, snapshotUpdated: snapshot.updated) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WGlyphHeader(title: "Habits", symbol: "checkmark.circle.fill", tint: WTint.habits)
            if snapshot.habits.isEmpty {
                Text(snapshot.isBlank ? snapshot.blankStatus : "No habits yet").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(snapshot.habits.prefix(4)) { h in
                let done = isDone(h)
                Button(intent: CompleteHabitIntent(habitId: h.id, actionId: snapshot.dailyActionId("habit", [h.id.lowercased()], now: day))) {
                    HStack(spacing: 6) {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        Text(h.title).lineLimit(1).strikethrough(done)
                        Spacer(minLength: 0)
                    }
                    .font(.subheadline)
                    .foregroundStyle(done ? .secondary : .primary)
                }
                .buttonStyle(.plain)
                .disabled(done)
                .accessibilityValue(done ? "Done today" : "Not done")
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Focus timer Live Activity

struct FocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            let a = context.attributes, s = context.state
            let tint = accent(a.accentHex)
            let now = Date()
            let start = s.endsAt.addingTimeInterval(-Double(max(1, a.minutes)) * 60)
            // "Focus · School", "Focus 18:42" counting down, "Ends **10:25 AM** · 25 min", a self-filling bar,
            // and "Started 10:00 AM · logs to School" in the strip.
            LAHeroCard(glyph: "timer", label: "Focus · " + a.areaName, tint: tint) {
                if !s.paused && now < s.endsAt {
                    LAHeadlineTimer(prefix: "Focus", range: LiveActivityFormat.countdownRange(to: s.endsAt, now: now), tint: tint)
                } else {
                    Text(LiveActivityText.focusHeadline(paused: s.paused, endsAt: s.endsAt, now: now))
                }
            } secondary: {
                LAStyle.line(LiveActivityText.focusSecondary(endsAt: s.endsAt, minutes: a.minutes, now: now))
            } badge: {
                LABadge(symbol: s.paused ? "pause.fill" : (now < s.endsAt ? "brain.head.profile" : "checkmark"), tint: tint)
            } bar: {
                LATimeBar(range: start...max(start.addingTimeInterval(1), s.endsAt), tint: tint)
            } strip: {
                Text(LiveActivityText.focusStrip(areaName: a.areaName, endsAt: s.endsAt, minutes: a.minutes))
            }
            .widgetURL(URL(string: "forge://home"))
        } dynamicIsland: { context in
            let a = context.attributes, s = context.state
            let tint = accent(a.accentHex)
            let now = Date()
            let start = s.endsAt.addingTimeInterval(-Double(max(1, a.minutes)) * 60)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LABadge(symbol: s.paused ? "pause.fill" : "timer", tint: tint, size: 40).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    LAIslandCenter(label: "Focus · " + a.areaName, tint: tint) {
                        Text(LiveActivityText.focusHeadline(paused: s.paused, endsAt: s.endsAt, now: now))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if s.paused {
                        Text("Paused").font(.caption.weight(.semibold)).foregroundStyle(tint)
                    } else {
                        Text(timerInterval: LiveActivityFormat.countdownRange(to: s.endsAt, now: now), countsDown: true)
                            .font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
                            .multilineTextAlignment(.trailing).frame(width: 64).padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        LATimeBar(range: start...max(start.addingTimeInterval(1), s.endsAt), tint: tint)
                        LAStyle.line(LiveActivityText.focusSecondary(endsAt: s.endsAt, minutes: a.minutes, now: now))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(tint)
            } compactTrailing: {
                if s.paused {
                    Image(systemName: "pause.fill").foregroundStyle(tint)
                } else {
                    Text(timerInterval: LiveActivityFormat.countdownRange(to: s.endsAt, now: now), countsDown: true)
                        .monospacedDigit().multilineTextAlignment(.trailing).frame(width: 44)
                }
            } minimal: {
                Image(systemName: s.paused ? "pause.fill" : "timer").foregroundStyle(tint)
            }
            .widgetURL(URL(string: "forge://home"))
        }
    }
}

// MARK: - Capture widget (Lock Screen / Home Screen shortcut)

struct CaptureWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ForgeCapture", provider: SnapshotProvider()) { _ in
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "plus").font(.title2.weight(.medium)).widgetAccentable()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Quick capture")
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(URL(string: "forge://capture"))
        }
        .configurationDisplayName("Quick capture")
        .description("Capture a thought in one tap.")
        .supportedFamilies([.accessoryCircular, .systemSmall])
    }
}
