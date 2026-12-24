import SwiftUI

// Now/Next and Tasks widgets. Pure views over snapshots (previewable); `WidgetHost` wires the data
// and carries out the intents. Each size has its own layout.

// MARK: - Now / Next

struct NowNextWidgetBody: View {
    let snapshot: NowNextSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.nowNext.availableActions
    /// The current (or next) event has a location, so Directions can open Maps.
    var hasLocation = false
    var now = Date()
    let send: (WidgetIntent) -> Void

    var body: some View {
        ForgeWidgetShell(kind: .nowNext, accent: accent, size: size, urgency: snapshot.urgency,
                         urgencyText: snapshot.urgency == .normal ? nil : "Starts soon") {
            switch size {
            case .small: small
            case .wide: wide
            case .large: large
            }
        } actions: {
            actionRow
        }
    }

    // Small: what's on now with time left, else what's next.
    @ViewBuilder private var small: some View {
        if let c = snapshot.current {
            currentBlock(c, lines: 2)
        } else if let n = snapshot.next {
            nextBlock(n, lead: true)
        }
    }

    private var wide: some View {
        HStack(alignment: .top, spacing: DS.Space.m) {
            if let c = snapshot.current {
                currentBlock(c, lines: 2).frame(maxWidth: .infinity, alignment: .leading)
                if let n = snapshot.next { nextBlock(n, lead: false).frame(maxWidth: .infinity, alignment: .leading) }
            } else if let n = snapshot.next {
                nextBlock(n, lead: true).frame(maxWidth: .infinity, alignment: .leading)
                freeBlock.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            wide
            if snapshot.current != nil { freeBlock }
            if !snapshot.day.isEmpty, let first = snapshot.day.first?.start, let last = snapshot.day.map(\.end).max(), last > first {
                DSMiniTimeline(segments: snapshot.day.map { .init(start: $0.start, end: $0.end, color: accent, title: $0.title) },
                               range: first...last, now: now)
            }
            ForEach(snapshot.laterToday) { e in
                WidgetRowText(title: e.title, detail: WidgetFormat.clock(e.start) + "–" + WidgetFormat.clock(e.end))
            }
        }
    }

    private func currentBlock(_ c: NowNextSnapshot.Event, lines: Int) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text("Now").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            Text(c.title).font(DS.Typo.bodyEmphasis).dsLineLimit(lines)
            DSProgressBar(progress: snapshot.progress ?? 0, color: accent,
                          accessibilityText: "\(Int(((snapshot.progress ?? 0) * 100).rounded())) percent through")
            if let left = snapshot.minutesLeft {
                DSNumber(value: WidgetFormat.duration(minutes: left), unit: "left", size: .small)
            }
        }
    }

    private func nextBlock(_ n: NowNextSnapshot.Event, lead: Bool) -> some View {
        let mins = WidgetFormat.minutes(now, n.start)
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text("Next").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            Text(n.title).font(lead ? DS.Typo.bodyEmphasis : DS.Typo.secondary).dsLineLimit(2)
            Text(WidgetFormat.clock(n.start) + (mins > 0 ? " · in " + WidgetFormat.duration(minutes: mins) : ""))
                .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
        }
    }

    @ViewBuilder private var freeBlock: some View {
        if let free = snapshot.freeMinutes, free > 0 {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("Free time").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                DSNumber(value: WidgetFormat.duration(minutes: free), size: .medium, color: DS.Palette.positive)
                if let from = snapshot.freeFrom, from > now.addingTimeInterval(60) {
                    Text("From " + WidgetFormat.clock(from)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
            }
        }
    }

    @ViewBuilder private var actionRow: some View {
        let compact = size == .small
        HStack(spacing: DS.Space.s) {
            if actions.contains(.addTaskToGap), (snapshot.freeMinutes ?? 0) >= 15 || snapshot.next == nil {
                WidgetActionButton(title: compact ? "Add task" : "Add task to this gap", symbol: ForgeWidgetAction.addTaskToGap.symbol,
                                   accent: accent, compact: compact) { send(.action(.addTaskToGap)) }
            }
            if actions.contains(.directions), hasLocation {
                WidgetActionButton(title: "Directions", symbol: ForgeWidgetAction.directions.symbol, accent: accent, compact: compact) {
                    send(.action(.directions))
                }
            }
        }
    }
}

// MARK: - Tasks

struct TasksWidgetBody: View {
    let snapshot: TasksSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.tasks.availableActions
    /// Rows checked off in place (shown done until the store catches up).
    var done: Set<String> = []
    let send: (WidgetIntent) -> Void

    private var urgencyText: String? { snapshot.overdue > 0 ? "\(snapshot.overdue) overdue" : nil }
    private var canCheck: Bool { actions.contains(.checkOff) }
    private var canSnooze: Bool { actions.contains(.snooze) }

    var body: some View {
        ForgeWidgetShell(kind: .tasks, accent: accent, size: size, urgency: snapshot.urgency, urgencyText: urgencyText) {
            switch size {
            case .small: small
            case .wide: list(limit: 3)
            case .large: list(limit: 5)
            }
        } actions: {
            if actions.contains(.add) {
                WidgetActionButton(title: "Add task", symbol: "plus", accent: accent, compact: size == .small) { send(.action(.add)) }
            }
        }
    }

    // Small: the count that matters (overdue, else due today) and the top task with its check.
    private var small: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            if snapshot.overdue > 0 {
                DSNumber(value: "\(snapshot.overdue)", unit: "overdue", size: .large, color: DS.Palette.critical)
            } else {
                DSNumber(value: "\(snapshot.dueToday)", unit: "today", size: .large)
            }
            if let top = snapshot.rows.first { row(top, compact: true) }
        }
    }

    private func list(limit: Int) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.m) {
                if snapshot.overdue > 0 { WidgetStat(value: "\(snapshot.overdue)", label: "overdue", color: DS.Palette.critical) }
                WidgetStat(value: "\(snapshot.dueToday)", label: "due today")
            }
            ForEach(snapshot.rows.prefix(limit)) { row($0, compact: false) }
        }
    }

    private func row(_ t: WidgetTask, compact: Bool) -> some View {
        let isDone = done.contains(t.id)
        return HStack(spacing: DS.Space.s) {
            if canCheck {
                WidgetCheckButton(isDone: isDone, accent: t.isOverdue ? DS.Palette.critical : accent, label: "Check off \(t.title)") {
                    send(.action(.checkOff, target: t.id))
                }
            }
            WidgetRowText(title: t.title, detail: compact ? nil : detail(t), detailColor: t.isOverdue ? DS.Palette.critical : DS.Palette.secondary)
                .strikethrough(isDone)
                .opacity(isDone ? 0.5 : 1)
            if canSnooze, !compact, !isDone {
                Menu {
                    Button("Tonight", systemImage: "moon") { send(.action(.snooze, target: t.id, value: 1)) }
                    Button("Tomorrow", systemImage: "sunrise") { send(.action(.snooze, target: t.id, value: 2)) }
                    Button("Pick a time", systemImage: "calendar") { send(.action(.snooze, target: t.id, value: 0)) }
                } label: {
                    Image(systemName: "moon.zzz")
                        .font(DS.Typo.secondary)
                        .foregroundStyle(DS.Palette.secondary)
                        .frame(width: DS.Layout.minTouch, height: DS.Layout.minTouch)
                        .contentShape(Rectangle())
                }
                .padding(.vertical, -DS.Space.s)
                .accessibilityLabel("Snooze \(t.title)")
            }
        }
        .animation(DS.Motion.quick, value: isDone)
    }

    private func detail(_ t: WidgetTask) -> String? {
        let when = t.due.map { t.isOverdue ? "Overdue · " + ReminderDates.label($0) : ReminderDates.label($0) }
        return [when, t.area].compactMap { $0 }.joined(separator: " · ").nilIfBlank
    }
}

// MARK: - Previews

enum WidgetPreviewData {
    static let now = Date()
    static func at(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }

    static let nowNext = NowNextSnapshot(
        current: .init(id: "1", title: "Lifeguard shift", start: at(-90), end: at(30)), progress: 0.75, minutesLeft: 30,
        next: .init(id: "2", title: "Learn and Play", start: at(75), end: at(135)), freeFrom: at(30), freeMinutes: 45,
        laterToday: [.init(id: "3", title: "Dinner with Mia", start: at(240), end: at(330))],
        day: [.init(id: "1", title: "Lifeguard shift", start: at(-90), end: at(30)),
              .init(id: "2", title: "Learn and Play", start: at(75), end: at(135)),
              .init(id: "3", title: "Dinner with Mia", start: at(240), end: at(330))])

    static let tasks = TasksSnapshot(overdue: 2, dueToday: 3, rows: [
        .init(source: .item(UUID()), title: "Test booking on 3 sites", due: at(-1500), isOverdue: true, area: "Lawn Bros"),
        .init(source: .reminder(UUID()), title: "IONOS sign-in", due: at(-200), isOverdue: true, area: nil),
        .init(source: .reminder(UUID()), title: "Call mom", due: at(120), isOverdue: false, area: nil),
        .init(source: .item(UUID()), title: "Poo Crew offer", due: at(240), isOverdue: false, area: "Lawn Bros"),
        .init(source: .item(UUID()), title: "Scholarship essay draft", due: at(400), isOverdue: false, area: "School"),
    ])
}

/// All three sizes of one widget, for previews.
struct WidgetSizesPreview<W: View>: View {
    let make: (ForgeWidgetSize) -> W
    var body: some View {
        ScrollView {
            VStack(spacing: WidgetMetrics.spacing) {
                HStack(alignment: .top, spacing: WidgetMetrics.spacing) {
                    make(.small)
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
                make(.wide)
                make(.large)
            }
            .padding(DS.Space.m)
        }
        .dsScreen()
    }
}

#Preview("Now/Next light") {
    WidgetSizesPreview { NowNextWidgetBody(snapshot: WidgetPreviewData.nowNext, size: $0, accent: DSArea.calendar.color, hasLocation: true) { _ in } }
        .preferredColorScheme(.light)
}

#Preview("Now/Next dark") {
    WidgetSizesPreview { NowNextWidgetBody(snapshot: WidgetPreviewData.nowNext, size: $0, accent: DSArea.calendar.color) { _ in } }
        .preferredColorScheme(.dark)
}

#Preview("Tasks light") {
    WidgetSizesPreview { TasksWidgetBody(snapshot: WidgetPreviewData.tasks, size: $0, accent: DSArea.tasks.color) { _ in } }
        .preferredColorScheme(.light)
}

#Preview("Tasks dark") {
    WidgetSizesPreview { TasksWidgetBody(snapshot: WidgetPreviewData.tasks, size: $0, accent: DSArea.tasks.color) { _ in } }
        .preferredColorScheme(.dark)
}

#Preview("Empty and states") {
    VStack(spacing: WidgetMetrics.spacing) {
        HStack(spacing: WidgetMetrics.spacing) {
            WidgetEmptyCard(kind: .lawnBros, accent: DSArea.lawnBros.color, choice: .setup(.signInLawnBros)) { _ in }
            WidgetEmptyCard(kind: .tasks, accent: DSArea.tasks.color, choice: .shrink("Nothing due today")) { _ in }
        }
        HStack(spacing: WidgetMetrics.spacing) {
            ForgeWidgetShell(kind: .gym, accent: DSArea.gym.color, size: .small, phase: .loading) { EmptyView() }
            ForgeWidgetShell(kind: .paycheck, accent: DSArea.money.color, size: .small, phase: .error("Couldn't read Calendar")) { EmptyView() }
        }
    }
    .padding().dsScreen()
}
