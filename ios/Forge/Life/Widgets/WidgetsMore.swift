import SwiftUI

// Calendar, Leads, Lift progress, Health and Custom widgets (added from the gallery, never by default).
// Pure views over snapshots (previewable); `WidgetHost` wires the data and carries out the intents.
// Texts and calls open prefilled; nothing is ever sent automatically.

// MARK: - Calendar

struct CalendarWidgetBody: View {
    let snapshot: CalendarDaySnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.calendar.availableActions
    var now = Date()
    let send: (WidgetIntent) -> Void

    var body: some View {
        ForgeWidgetShell(kind: .calendar, accent: accent, size: size) {
            switch size {
            case .small: small
            case .wide: wide
            case .large: large
            }
        } actions: {
            if actions.contains(.addEvent), size != .small {
                WidgetActionButton(title: "Add event", symbol: ForgeWidgetAction.addEvent.symbol, accent: accent) { send(.action(.addEvent)) }
            }
        }
    }

    private var next: CalendarDaySnapshot.Event? { snapshot.current ?? snapshot.upcoming.first }

    private func when(_ e: CalendarDaySnapshot.Event) -> String {
        if e.start <= now && e.end > now { return "Now · \(WidgetFormat.duration(minutes: WidgetFormat.minutes(now, e.end))) left" }
        return WidgetFormat.clock(e.start) + "–" + WidgetFormat.clock(e.end)
    }

    private func color(_ e: CalendarDaySnapshot.Event) -> Color { RGB(hex: e.colorHex).map(Color.init(rgb:)) ?? accent }

    @ViewBuilder private var small: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            DSNumber(value: "\(snapshot.leftToday)", unit: snapshot.leftToday == 1 ? "event left" : "events left", size: .large, color: accent)
            if let e = next {
                Text(e.title).font(DS.Typo.secondary).dsLineLimit(1)
                Text(when(e)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
            } else if let a = snapshot.allDay.first {
                Text(a.title).font(DS.Typo.secondary).dsLineLimit(1)
                Text("All day").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            } else {
                Text("Done for today").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        }
    }

    private var timeline: some View {
        DSMiniTimeline(segments: snapshot.timed.map { e in
            DSMiniTimeline.Segment(start: e.start, end: e.end, color: color(e), title: e.title, isTentative: e.end <= now)
        }, range: snapshot.range, now: now)
    }

    private func row(_ e: CalendarDaySnapshot.Event) -> some View {
        HStack(spacing: DS.Space.s) {
            Capsule().fill(color(e)).frame(width: 3, height: 28).accessibilityHidden(true)
            WidgetRowText(title: e.title, detail: when(e))
        }
    }

    private var allDayLine: some View {
        Text("All day: " + snapshot.allDay.map(\.title).joined(separator: ", "))
            .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
    }

    private var wide: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if !snapshot.timed.isEmpty { timeline }
            let rows = Array(([snapshot.current].compactMap { $0 } + snapshot.upcoming).prefix(2))
            if rows.isEmpty {
                Text(snapshot.timed.isEmpty ? "No timed events today" : "Nothing else today")
                    .font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary)
            }
            ForEach(rows) { row($0) }
            if !snapshot.allDay.isEmpty, rows.count < 2 { allDayLine }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if !snapshot.timed.isEmpty { timeline }
            let rows = Array(([snapshot.current].compactMap { $0 } + snapshot.upcoming).prefix(3))
            if rows.isEmpty {
                Text(snapshot.timed.isEmpty ? "No timed events today" : "Nothing else today")
                    .font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary)
            }
            ForEach(rows) { row($0) }
            if !snapshot.allDay.isEmpty { allDayLine }
            if !snapshot.week.isEmpty { WidgetWeekStrip(days: snapshot.week, accent: accent) }
        }
    }
}

/// Seven days with a count under each. A day with nothing shows a faint dot, never a 0.
struct WidgetWeekStrip: View {
    let days: [CalendarDaySnapshot.Day]
    let accent: Color

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days) { d in
                VStack(spacing: DS.Space.xxs) {
                    Text(d.date.formatted(.dateTime.weekday(.narrow)))
                        .font(DS.Typo.micro).foregroundStyle(d.isToday ? DS.Palette.primary : DS.Palette.secondary)
                    if d.count > 0 {
                        Text("\(d.count)")
                            .font(DS.Typo.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(d.isToday ? DS.Palette.primary : accent)
                            .frame(minWidth: 24, minHeight: 24)
                            .background(accent.opacity(d.isToday ? 0.28 : 0.12), in: Circle())
                    } else {
                        Circle().fill(DS.Palette.secondary.opacity(0.4)).frame(width: 4, height: 4).frame(height: 24)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(days.map { d in
            d.date.formatted(.dateTime.weekday(.wide)) + ": " + (d.count == 0 ? "nothing" : d.count == 1 ? "1 event" : "\(d.count) events")
        }.joined(separator: ", "))
    }
}

// MARK: - Leads

struct LeadsWidgetBody: View {
    let snapshot: LeadsSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.leads.availableActions
    let send: (WidgetIntent) -> Void
    /// Which lead wide and large show (swipe or Next to move; wraps around).
    @State private var index = 0

    private var urgencyText: String? { LeadsSnapshot.wait(snapshot.oldestWaitHours).map { "Oldest " + $0 } }

    var body: some View {
        ForgeWidgetShell(kind: .leads, accent: accent, size: size, urgency: snapshot.urgency, urgencyText: urgencyText) {
            switch size {
            case .small: small
            case .wide: wide
            case .large: large
            }
        }
    }

    private var count: Int { snapshot.leads.count }

    private var small: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            DSNumber(value: "\(count)", unit: "to reply", size: .large,
                     color: snapshot.urgency == .normal ? accent : snapshot.urgency.color)
            if let l = snapshot.leads.first {
                Text(l.name).font(DS.Typo.secondary).dsLineLimit(1)
                if let w = LeadsSnapshot.wait(l.hoursWaiting) {
                    Text("Waiting " + w).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
            }
        }
    }

    private func detail(_ l: LeadsSnapshot.Lead) -> String? {
        [l.service.nilIfBlank, l.area.nilIfBlank, LeadsSnapshot.wait(l.hoursWaiting).map { "waiting " + $0 }]
            .compactMap { $0 }.joined(separator: " · ").nilIfBlank
    }

    @ViewBuilder private func card(_ l: LeadsSnapshot.Lead, showsDraft: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .top, spacing: DS.Space.s) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(l.name).font(DS.Typo.bodyEmphasis).dsLineLimit(1)
                    if let d = detail(l) { Text(d).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1) }
                }
                Spacer(minLength: 0)
                if count > 1 { pager }
            }
            if showsDraft, !l.draft.isEmpty {
                Text(l.draft).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(3)
            }
            HStack(spacing: DS.Space.s) {
                // Nextdoor leads without a phone still get Text (copies the reply, opens the post); a quote needs a number.
                if actions.contains(.text), !l.isQuote || !l.phone.isEmpty {
                    WidgetActionButton(title: "Text", symbol: ForgeWidgetAction.text.symbol, accent: accent, prominent: true) {
                        send(.action(.text, target: l.id))
                    }
                }
                if actions.contains(.call), !l.phone.isEmpty {
                    WidgetActionButton(title: "Call", symbol: ForgeWidgetAction.call.symbol, accent: accent) { send(.action(.call, target: l.id)) }
                }
                if actions.contains(.markContacted) {
                    WidgetActionButton(title: "Replied", symbol: ForgeWidgetAction.markContacted.symbol, accent: accent, compact: true) {
                        send(.action(.markContacted, target: l.id))
                    }
                    .accessibilityLabel("Mark \(l.name) contacted")
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 24).onEnded { v in
            guard count > 1, abs(v.translation.width) > abs(v.translation.height) else { return }
            step(v.translation.width < 0 ? 1 : -1)
        })
        .accessibilityAction(named: "Next lead") { step(1) }
        .accessibilityAction(named: "Previous lead") { step(-1) }
    }

    private func step(_ delta: Int) {
        DS.Haptics.selection()
        withAnimation(DS.Motion.quick) { index = LeadsSnapshot.wrap(index + delta, count: count) }
    }

    private var pager: some View {
        Button { step(1) } label: {
            HStack(spacing: DS.Space.xxs) {
                Text("\(LeadsSnapshot.wrap(index, count: count) + 1) of \(count)").font(DS.Typo.caption.monospacedDigit())
                Image(systemName: "chevron.right").font(DS.Typo.caption.weight(.semibold))
            }
            .foregroundStyle(DS.Palette.secondary)
            .frame(minHeight: DS.Layout.minTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .padding(.vertical, -DS.Space.s)
        .accessibilityLabel("Next lead")
    }

    @ViewBuilder private var wide: some View {
        if let l = snapshot.lead(at: index) { card(l, showsDraft: false).id(l.id) }
    }

    @ViewBuilder private var large: some View {
        if let l = snapshot.lead(at: index) {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                card(l, showsDraft: true).id(l.id)
                let rest = (1..<min(count, 4)).compactMap { snapshot.lead(at: index + $0) }
                if !rest.isEmpty {
                    Text("Up next").font(DS.Typo.caption.weight(.semibold)).foregroundStyle(DS.Palette.secondary)
                    ForEach(rest) { WidgetRowText(title: $0.name, detail: detail($0)) }
                }
            }
        }
    }
}

// MARK: - Lift progress

struct LiftProgressWidgetBody: View {
    let snapshot: LiftProgressSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.liftProgress.availableActions
    var now = Date()
    let send: (WidgetIntent) -> Void

    var body: some View {
        ForgeWidgetShell(kind: .liftProgress, title: snapshot.title, accent: accent, size: size,
                         urgency: snapshot.isStalled ? .attention : .normal, urgencyText: snapshot.isStalled ? "Stalled" : nil) {
            switch size {
            case .small: small
            case .wide: wide
            case .large: large
            }
        } actions: {
            if actions.contains(.switchLift), size != .small {
                WidgetActionButton(title: "Switch lift", symbol: ForgeWidgetAction.switchLift.symbol, accent: accent) { send(.action(.switchLift)) }
            }
        }
    }

    private var hero: some View {
        DSNumber(value: Progression.format(snapshot.latestWeight), unit: snapshot.unit + (snapshot.latestReps.map { " × \($0)" } ?? ""),
                 size: .large, color: snapshot.latestIsPR ? DS.Palette.positive : DS.Palette.primary)
    }

    @ViewBuilder private var trend: some View {
        if let t = snapshot.trendPct {
            Text(String(format: "%+.0f%% vs 4 weeks before", t)).font(DS.Typo.caption.monospacedDigit()).foregroundStyle(GymTrend.color(t))
        }
    }

    private var dateLine: String {
        (snapshot.latestIsPR ? "PR · " : "") + Summaries.relative(snapshot.latestDate, now: now).capitalizedFirst
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            hero
            Text(dateLine).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
            if snapshot.recent.count > 1 { DSSparkline(values: snapshot.recent, color: accent, height: 24) }
        }
    }

    private var wide: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    hero
                    Text(dateLine).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
                }
                Spacer(minLength: DS.Space.s)
                WidgetStat(value: Progression.format(snapshot.bestWeight), unit: snapshot.unit, label: "best top set")
            }
            if snapshot.recent.count > 1 {
                DSSparkline(values: snapshot.recent, color: accent, height: 32,
                            accessibilityText: "Top set over the last " + SiriSpeech.count(snapshot.recent.count, "session"))
            }
            trend
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .top) {
                hero
                Spacer(minLength: DS.Space.s)
                WidgetStat(value: Progression.format(snapshot.bestWeight), unit: snapshot.unit, label: "best top set")
            }
            HStack(spacing: DS.Space.s) {
                trend
                Spacer(minLength: 0)
                Text("\(snapshot.sessions) session\(snapshot.sessions == 1 ? "" : "s")").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
            if snapshot.points.count > 1 {
                LiftWeightChart(points: snapshot.points, unit: snapshot.unit, accent: accent)
            } else {
                Text("One session so far. The chart starts after the next one.").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        }
    }
}

// MARK: - Health

struct HealthWidgetBody: View {
    let snapshot: HealthWidgetSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var actions: [ForgeWidgetAction] = ForgeWidgetKind.health.availableActions
    /// "steps" | "readiness" | "sleep": what the small size leads with.
    var metric: String? = nil
    var isSyncing = false
    let send: (WidgetIntent) -> Void

    var body: some View {
        ForgeWidgetShell(kind: .health, accent: accent, size: size) {
            switch size {
            case .small: small
            case .wide: stats
            case .large: large
            }
        } actions: {
            if actions.contains(.syncHealth), size == .large {
                WidgetActionButton(title: isSyncing ? "Syncing" : "Sync now", symbol: ForgeWidgetAction.syncHealth.symbol, accent: accent) {
                    send(.action(.syncHealth))
                }
                .disabled(isSyncing)
            }
        }
    }

    private func steps(_ v: Double) -> String { Int(v.rounded()).formatted() }
    private func sleep(_ v: Double) -> String { String(format: "%.1f", v) }

    @ViewBuilder private var small: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            switch metric ?? "steps" {
            case "readiness" where snapshot.readiness != nil:
                DSNumber(value: "\(snapshot.readiness ?? 0)", unit: "readiness", size: .large, color: accent)
                if let l = snapshot.readinessLabel { Text(l).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary) }
            case "sleep" where snapshot.sleepHours != nil:
                DSNumber(value: sleep(snapshot.sleepHours ?? 0), unit: "h sleep", size: .large, color: accent)
                if let d = snapshot.sleepDate {
                    Text(Summaries.relative(d, now: Date()).capitalizedFirst).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
            default:
                if let s = snapshot.stepsToday {
                    DSNumber(value: steps(s), unit: "steps", size: .large, color: accent)
                } else if let r = snapshot.readiness {
                    DSNumber(value: "\(r)", unit: "readiness", size: .large, color: accent)
                } else if let h = snapshot.sleepHours {
                    DSNumber(value: sleep(h), unit: "h sleep", size: .large, color: accent)
                } else if let hr = snapshot.restingHR {
                    DSNumber(value: "\(Int(hr.rounded()))", unit: "bpm resting", size: .large, color: accent)
                } else {
                    Text("No steps yet today").font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary)
                }
                if let avg = snapshot.steps.average, snapshot.stepsToday != nil {
                    Text("7-day avg " + steps(avg)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                }
            }
        }
    }

    /// Up to three stats, only the ones with a current reading.
    private var stats: some View {
        HStack(alignment: .top, spacing: DS.Space.m) {
            if let s = snapshot.stepsToday { WidgetStat(value: steps(s), label: "steps today", color: accent) }
            if let h = snapshot.sleepHours { WidgetStat(value: sleep(h), unit: "h", label: "sleep") }
            if let r = snapshot.readiness {
                WidgetStat(value: "\(r)", label: (snapshot.readinessLabel ?? "readiness").lowercased())
            } else if let hr = snapshot.restingHR {
                WidgetStat(value: "\(Int(hr.rounded()))", unit: "bpm", label: "resting HR")
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            stats
            if snapshot.readiness != nil, let hr = snapshot.restingHR {
                WidgetRowText(title: "Resting heart rate", detail: "\(Int(hr.rounded())) bpm")
            }
            if snapshot.steps.hasData { StepsWeekBars(week: snapshot.steps, accent: accent) }
            if !snapshot.missing.isEmpty {
                Text("No recent " + snapshot.missing.joined(separator: ", ") + " from Apple Health")
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(2)
            }
            if let d = snapshot.lastSynced {
                Text("Synced " + d.formatted(.relative(presentation: .named))).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
        }
    }
}

// MARK: - Custom

struct CustomMetricWidgetBody: View {
    let snapshot: CustomMetricSnapshot
    let size: ForgeWidgetSize
    let accent: Color
    var now = Date()
    let send: (WidgetIntent) -> Void

    var body: some View {
        ForgeWidgetShell(kind: .custom, title: snapshot.title, accent: accent, size: size) {
            switch size {
            case .small: small
            case .wide: wide
            case .large: large
            }
        }
    }

    private var hero: some View {
        DSNumber(value: snapshot.valueText, unit: snapshot.unit, size: .large, color: accent)
    }

    private var when: String { snapshot.areaName + " · " + Summaries.relative(snapshot.recordedAt, now: now) }

    @ViewBuilder private var change: some View {
        if let c = snapshot.change {
            DSDelta(value: c, isPercent: false, unit: snapshot.unit.map { " " + $0 } ?? "")
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            hero
            Text(when).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
            if snapshot.series.count > 1 { DSSparkline(values: snapshot.series, color: accent, height: 24) }
        }
    }

    private var wide: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(alignment: .firstTextBaseline) {
                hero
                Spacer(minLength: DS.Space.s)
                change
            }
            Text(when).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary).dsLineLimit(1)
            if snapshot.series.count > 1 {
                DSSparkline(values: snapshot.series, color: accent, height: 36,
                            accessibilityText: "\(snapshot.title), last " + SiriSpeech.count(snapshot.series.count, "reading"))
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            wide
            if snapshot.series.count > 1, let lo = snapshot.series.min(), let hi = snapshot.series.max() {
                HStack(spacing: DS.Space.m) {
                    WidgetStat(value: Summaries.number(lo), unit: snapshot.unit, label: "low")
                    WidgetStat(value: Summaries.number(hi), unit: snapshot.unit, label: "high")
                    WidgetStat(value: "\(snapshot.series.count)", label: "readings")
                }
            }
        }
    }
}

// MARK: - Previews

extension WidgetPreviewData {
    static let calendar: CalendarDaySnapshot = {
        let cal = Calendar.current
        let events = [
            CalEvent(id: "1", title: "Lifeguard shift", start: WidgetPreviewData.at(-90), end: WidgetPreviewData.at(30), isAllDay: false, calendarTitle: "Work", colorHex: "#4FB3D9"),
            CalEvent(id: "2", title: "Learn and Play", start: WidgetPreviewData.at(75), end: WidgetPreviewData.at(135), isAllDay: false, calendarTitle: "Work", colorHex: "#4FB3D9"),
            CalEvent(id: "3", title: "Dinner with Mia", start: WidgetPreviewData.at(240), end: WidgetPreviewData.at(330), isAllDay: false, calendarTitle: "Home", colorHex: "#A47CF3"),
            CalEvent(id: "4", title: "Mom's birthday", start: cal.startOfDay(for: WidgetPreviewData.now), end: cal.startOfDay(for: WidgetPreviewData.now).addingTimeInterval(86_400),
                     isAllDay: true, calendarTitle: "Home", colorHex: nil),
        ]
        return CalendarDaySnapshot.build(today: events, week: [4, 2, 0, 3, 1, 0, 5], now: WidgetPreviewData.now, calendar: cal)
    }()

    static let leads = LeadsSnapshot(leads: WidgetPreviewData.lawnBros.leads)

    static let lift: LiftProgressSnapshot = {
        let weights: [Double] = [155, 160, 160, 165, 170, 170, 175, 180, 180, 185]
        let pts: [LiftWeightSeries.Point] = weights.enumerated().map { i, w in
            LiftWeightSeries.Point(date: WidgetPreviewData.at(Double(i - weights.count) * 60 * 24 * 4), weight: w, reps: 5,
                                   isPR: i > 0 && w > (weights.prefix(i).max() ?? 0))
        }
        return LiftProgressSnapshot(title: "Bench Press (Barbell)", unit: "lb", latestWeight: 185, latestReps: 5, latestDate: WidgetPreviewData.at(-60 * 24 * 2),
                                    latestIsPR: true, bestWeight: 185, trendPct: 4.2, isStalled: false, sessions: pts.count, points: pts)
    }()

    static let health: HealthWidgetSnapshot = {
        let values: [Double] = [8_412, 10_230, 6_120, 12_004, 7_310, 9_880, 5_200]
        let steps = values.enumerated().map { i, v in DailyMetric(date: WidgetPreviewData.at(Double(-i) * 60 * 24), value: v) }
        return HealthWidgetSnapshot(steps: HealthPage.stepsWeek(steps, now: WidgetPreviewData.now), sleepHours: 7.4, sleepDate: WidgetPreviewData.at(-60 * 8), restingHR: 54,
                                    readiness: 78, readinessLabel: "Ready", lastSynced: WidgetPreviewData.at(-12), missing: ["HRV"])
    }()

    static let custom = CustomMetricSnapshot(areaName: "School", metric: "deep_work_minutes", title: "Deep work minutes", latest: 95,
                                             unit: "min", recordedAt: WidgetPreviewData.at(-180), previous: 70,
                                             series: [40, 55, 30, 80, 60, 70, 95])
}

#Preview("Calendar light") {
    WidgetSizesPreview { CalendarWidgetBody(snapshot: WidgetPreviewData.calendar, size: $0, accent: DSArea.calendar.color) { _ in } }
        .preferredColorScheme(.light)
}

#Preview("Calendar dark") {
    WidgetSizesPreview { CalendarWidgetBody(snapshot: WidgetPreviewData.calendar, size: $0, accent: DSArea.calendar.color) { _ in } }
        .preferredColorScheme(.dark)
}

#Preview("Leads light") {
    WidgetSizesPreview { LeadsWidgetBody(snapshot: WidgetPreviewData.leads, size: $0, accent: DSArea.lawnBros.color) { _ in } }
        .preferredColorScheme(.light)
}

#Preview("Leads dark") {
    WidgetSizesPreview { LeadsWidgetBody(snapshot: WidgetPreviewData.leads, size: $0, accent: DSArea.lawnBros.color) { _ in } }
        .preferredColorScheme(.dark)
}

#Preview("Lift progress light") {
    WidgetSizesPreview { LiftProgressWidgetBody(snapshot: WidgetPreviewData.lift, size: $0, accent: DSArea.gym.color) { _ in } }
        .preferredColorScheme(.light)
}

#Preview("Lift progress dark") {
    WidgetSizesPreview { LiftProgressWidgetBody(snapshot: WidgetPreviewData.lift, size: $0, accent: DSArea.gym.color) { _ in } }
        .preferredColorScheme(.dark)
}

#Preview("Health light") {
    WidgetSizesPreview { HealthWidgetBody(snapshot: WidgetPreviewData.health, size: $0, accent: DSArea.health.color) { _ in } }
        .preferredColorScheme(.light)
}

#Preview("Health dark") {
    WidgetSizesPreview { HealthWidgetBody(snapshot: WidgetPreviewData.health, size: $0, accent: DSArea.health.color) { _ in } }
        .preferredColorScheme(.dark)
}

#Preview("Custom light") {
    WidgetSizesPreview { CustomMetricWidgetBody(snapshot: WidgetPreviewData.custom, size: $0, accent: DSArea.custom.color) { _ in } }
        .preferredColorScheme(.light)
}

#Preview("Custom dark") {
    WidgetSizesPreview { CustomMetricWidgetBody(snapshot: WidgetPreviewData.custom, size: $0, accent: DSArea.custom.color) { _ in } }
        .preferredColorScheme(.dark)
}

#Preview("New widgets, empty") {
    VStack(spacing: WidgetMetrics.spacing) {
        HStack(spacing: WidgetMetrics.spacing) {
            WidgetEmptyCard(kind: .calendar, accent: DSArea.calendar.color, choice: .setup(.allowCalendar)) { _ in }
            WidgetEmptyCard(kind: .leads, accent: DSArea.lawnBros.color, choice: .shrink("No leads waiting for a reply")) { _ in }
        }
        HStack(spacing: WidgetMetrics.spacing) {
            WidgetEmptyCard(kind: .health, accent: DSArea.health.color, choice: .setup(.connectHealth)) { _ in }
            WidgetEmptyCard(kind: .custom, accent: DSArea.custom.color, choice: .setup(.chooseMetric)) { _ in }
        }
        HStack(spacing: WidgetMetrics.spacing) {
            WidgetEmptyCard(kind: .liftProgress, accent: DSArea.gym.color, choice: .shrink("Locked with Face ID")) { _ in }
            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
        }
    }
    .padding().dsScreen()
}
