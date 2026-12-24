import SwiftUI
import Charts

// Native gym screens in the dashboard's own design system. They read the same AppModel data
// (Hevy workouts, Analyzer, RecoveryPlanner) as the original training screens, which stay unchanged.

/// Links from the gym area into lifts, history, muscle balance, recovery and the coach.
struct GymLinksSection: View {
    @Environment(AppModel.self) private var model
    @Environment(ChatStore.self) private var chat
    let accent: Color
    var openClassic: () -> Void

    var body: some View {
        let a = model.analysis
        let today = model.plan.first { Calendar.current.isDateInToday($0.date) }
        let last = model.workouts.max { $0.startTime < $1.startTime }
        if today != nil || last != nil {
            Section {
                if let today {
                    let title = today.isTraining ? "Today: \(today.focus?.display ?? "Training") day" : "Today: rest day"
                    if today.completedTitle == nil, today.isTraining, let focus = today.focus,
                       let prev = GymToday.lastSession(of: focus, in: model.workouts, category: model.resolver.category(of:)) {
                        // Today's split opens your last session of it (what you lifted last time).
                        NavigationLink { GymWorkoutDetailView(workout: prev) } label: {
                            ListRow(title: title, subtitle: "Last \(focus.display.lowercased()) day: " + lastLine(prev), symbol: "calendar", accent: accent)
                        }
                    } else {
                        ListRow(title: title, subtitle: today.completedTitle != nil ? today.headline : today.notes.first, symbol: "calendar", accent: accent)
                    }
                }
                if let last {
                    NavigationLink { GymWorkoutDetailView(workout: last) } label: {
                        ListRow(title: "Last: \(last.title)", subtitle: lastLine(last), symbol: "dumbbell", accent: accent)
                    }
                }
            } header: { SectionHeader(title: "Today") }
            .listRowBackground(DS.Palette.surface)
        }
        Section {
            NavigationLink { LiftsView(accent: accent) } label: {
                ListRow(title: "Lifts", subtitle: a.stalled.isEmpty ? "\(a.lifts.count) exercises" : "\(a.stalled.count) stalled", symbol: "chart.line.uptrend.xyaxis", accent: accent)
            }
            NavigationLink { WorkoutHistoryView(accent: accent) } label: {
                ListRow(title: "History", subtitle: historySubtitle, symbol: "clock.arrow.circlepath", accent: accent)
            }
            NavigationLink { MuscleBalanceView(accent: accent) } label: {
                ListRow(title: "Muscle balance", subtitle: "Hard sets per muscle this week", symbol: "figure.strengthtraining.traditional", accent: accent)
            }
            if !model.plan.isEmpty {
                NavigationLink { RecoveryPlanView(accent: accent) } label: {
                    ListRow(title: "Recovery plan", subtitle: model.plan.first?.headline, symbol: "drop", accent: accent)
                }
            }
            Button { chat.open(prefill: "Analyze my training and tell me what to change this week.") } label: {
                ListRow(title: "Ask the coach", subtitle: "Plateaus, volume, today's session", symbol: "sparkle", accent: accent)
            }
            .buttonStyle(.plain)
        } header: { SectionHeader(title: "Training") } footer: {
            Button("Classic training view", action: openClassic).font(DS.Typo.caption)
        }
        .listRowBackground(DS.Palette.surface)
        let gaps = GymGaps.find(model)
        if !gaps.isEmpty {
            Section {
                ForEach(gaps, id: \.self) { g in
                    ListRow(title: g, symbol: "exclamationmark.circle", accent: DS.Palette.warning)
                }
            } header: { SectionHeader(title: "Gaps") }
            .listRowBackground(DS.Palette.surface)
        }
    }

    /// "Dec 17 · 18 sets · 52 min · 9,400 lb"
    private func lastLine(_ w: HevyWorkout) -> String {
        let vol = model.useLbs ? w.tonnageKg * 2.20462 : w.tonnageKg
        let unit = model.useLbs ? "lb" : "kg"
        return [w.startTime.formatted(.dateTime.month(.abbreviated).day()), "\(w.workingSetCount) sets",
                "\(Int(w.durationMinutes.rounded())) min", "\(Int(vol.rounded()).formatted()) \(unit)"].joined(separator: " · ")
    }

    private var historySubtitle: String {
        guard let last = model.workouts.max(by: { $0.startTime < $1.startTime }) else { return "No workouts yet" }
        return "Last: \(last.title), \(last.startTime.formatted(.relative(presentation: .named)))"
    }
}

// MARK: - Lifts

struct LiftsView: View {
    @Environment(AppModel.self) private var model
    let accent: Color
    @State private var query = ""

    var body: some View {
        let lifts = model.analysis.lifts
            .filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
            .sorted { $0.lastDate > $1.lastDate }
        List {
            if lifts.isEmpty {
                EmptyState(symbol: "chart.line.uptrend.xyaxis", title: "No lifts yet", message: "Sync Hevy to see each exercise's progress.")
                    .listRowBackground(DS.Palette.surface)
            }
            ForEach(lifts) { lift in
                NavigationLink { GymLiftDetailView(lift: lift, accent: accent) } label: {
                    ListRow(title: lift.title, subtitle: "\(lift.group.display) · \(lift.points.count) sessions") {
                        VStack(alignment: .trailing, spacing: 2) {
                            RowValue(text: Fmt.weight(lift.bestE1RM, lbs: model.useLbs))
                            if lift.isStalled {
                                Text("Stalled").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            } else if let t = lift.trendPct, abs(t) >= 0.5 {
                                Text(String(format: "%+.0f%%", t)).font(DS.Typo.caption).monospacedDigit()
                                    .foregroundStyle(GymTrend.color(t))
                            }
                        }
                    }
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .searchable(text: $query, prompt: "Search lifts")
        .navigationTitle("Lifts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct GymLiftDetailView: View {
    @Environment(AppModel.self) private var model
    let lift: LiftStat
    let accent: Color
    @State private var selected: LiftPoint?

    var body: some View {
        let lbs = model.useLbs
        List {
            Section {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    StatView(value: Fmt.weight(selected?.e1rm ?? lift.bestE1RM, lbs: lbs),
                             label: selected == nil ? "Best estimated 1RM" : "Estimated 1RM",
                             secondary: selected.map { $0.date.formatted(date: .abbreviated, time: .omitted) })
                    // Same colour as the Lifts list: an improvement is green everywhere.
                    if selected == nil, let t = lift.trendPct {
                        Text(String(format: "%+.0f%% vs the 4 weeks before", t))
                            .font(DS.Typo.caption).monospacedDigit()
                            .foregroundStyle(GymTrend.color(t))
                    }
                    if lift.points.count > 1 {
                        Chart(lift.points) { p in
                            LineMark(x: .value("Date", p.date), y: .value("1RM", Fmt.weightValue(p.e1rm, lbs: lbs)))
                                .foregroundStyle(accent)
                                .interpolationMethod(.monotone)
                            if p == selected {
                                PointMark(x: .value("Date", p.date), y: .value("1RM", Fmt.weightValue(p.e1rm, lbs: lbs)))
                                    .foregroundStyle(accent)
                            }
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .chartXAxis(.hidden)
                        .frame(height: 160)
                        .chartOverlay { proxy in
                            GeometryReader { _ in
                                Rectangle().fill(.clear).contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 0)
                                        .onChanged { v in
                                            if let d: Date = proxy.value(atX: v.location.x) {
                                                selected = lift.points.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) }
                                            }
                                        }
                                        .onEnded { _ in selected = nil })
                            }
                        }
                    }
                }
                .padding(.vertical, DS.Space.s)
            }
            .listRowBackground(DS.Palette.surface)
            Section {
                ForEach(lift.points.reversed().prefix(20)) { p in
                    ListRow(title: Fmt.set(p.topSet, lbs: lbs), subtitle: p.date.formatted(date: .abbreviated, time: .omitted)) {
                        RowValue(text: Fmt.weight(p.e1rm, lbs: lbs))
                    }
                }
            } header: { SectionHeader(title: "Top set per session") }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(lift.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - History

struct WorkoutHistoryView: View {
    @Environment(AppModel.self) private var model
    let accent: Color

    var body: some View {
        let workouts = model.workouts.sorted { $0.startTime > $1.startTime }
        let months = Dictionary(grouping: workouts) { Calendar.current.dateInterval(of: .month, for: $0.startTime)?.start ?? $0.startTime }
        List {
            if workouts.isEmpty {
                EmptyState(symbol: "clock.arrow.circlepath", title: "No workouts yet", message: "Sync Hevy to see your history.")
                    .listRowBackground(DS.Palette.surface)
            }
            ForEach(months.keys.sorted(by: >), id: \.self) { month in
                Section {
                    ForEach(months[month] ?? []) { w in
                        NavigationLink { GymWorkoutDetailView(workout: w) } label: {
                            ListRow(title: w.title, subtitle: "\(w.startTime.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · \(Int(w.durationMinutes.rounded())) min") {
                                RowValue(text: "\(w.workingSetCount) sets")
                            }
                        }
                    }
                } header: { SectionHeader(title: month.formatted(.dateTime.month(.wide).year())) }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct GymWorkoutDetailView: View {
    @Environment(AppModel.self) private var model
    let workout: HevyWorkout

    var body: some View {
        let lbs = model.useLbs
        List {
            Section {
                HStack(spacing: DS.Space.l) {
                    StatView(value: "\(Int(workout.durationMinutes.rounded()))", label: "minutes")
                    StatView(value: "\(workout.workingSetCount)", label: "sets")
                    StatView(value: Fmt.compact(Fmt.weightValue(workout.tonnageKg, lbs: lbs)), label: lbs ? "lb lifted" : "kg lifted")
                }
                .padding(.vertical, DS.Space.s)
            } footer: { Text(workout.startTime.formatted(date: .complete, time: .omitted) + " at " + ReminderDates.clock(workout.startTime)) }
            .listRowBackground(DS.Palette.surface)
            ForEach(Array(workout.exercises.enumerated()), id: \.offset) { _, e in
                Section {
                    ForEach(Array(e.workingSets.enumerated()), id: \.offset) { i, s in
                        ListRow(title: Fmt.set(s, lbs: lbs), subtitle: nil) {
                            RowValue(text: "Set \(i + 1)")
                        }
                    }
                } header: { SectionHeader(title: e.title) }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(workout.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Muscle balance

struct MuscleBalanceView: View {
    @Environment(AppModel.self) private var model
    let accent: Color

    var body: some View {
        let volume = model.analysis.volume.filter { $0.last7 > 0 || $0.avg4w > 0 }.sorted { $0.last7 > $1.last7 }
        List {
            Section {
                if volume.isEmpty {
                    EmptyState(symbol: "figure.strengthtraining.traditional", title: "No sets yet", message: "Sync Hevy to see sets per muscle.")
                } else {
                    Chart(volume) { v in
                        BarMark(x: .value("Sets", v.last7), y: .value("Muscle", v.group.display))
                            .foregroundStyle(v.last7 >= 10 ? accent : accent.opacity(0.45))
                            .cornerRadius(4)
                            .annotation(position: .trailing) {
                                Text(String(format: "%.0f", v.last7)).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            }
                        RuleMark(x: .value("Target", 10)).foregroundStyle(DS.Palette.secondary.opacity(0.4))
                    }
                    .chartXAxis(.hidden)
                    .frame(height: CGFloat(volume.count) * 28 + 20)
                }
            } header: { SectionHeader(title: "Last 7 days") } footer: {
                Text("Hard sets per muscle. The line is 10 sets, a common weekly minimum for growth; bars past it are solid.")
            }
            .listRowBackground(DS.Palette.surface)
            let low = volume.filter { $0.avg4w < 6 }.map(\.group.display)
            if !low.isEmpty {
                Section {
                    Text("Under 6 sets a week on average: \(low.joined(separator: ", ")).").font(DS.Typo.body)
                } header: { SectionHeader(title: "Gaps") }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Muscle balance")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Recovery plan

struct RecoveryPlanView: View {
    @Environment(AppModel.self) private var model
    let accent: Color

    var body: some View {
        List {
            ForEach(model.plan) { day in
                Section {
                    if day.items.isEmpty && day.notes.isEmpty {
                        Text("Nothing planned").font(DS.Typo.body).foregroundStyle(DS.Palette.secondary)
                    }
                    ForEach(day.items) { item in
                        ListRow(title: item.modality.name, subtitle: "\(item.dose) · \(item.timing)", symbol: item.modality.icon, accent: accent) {
                            RowValue(text: "\(item.minutes) min")
                        }
                    }
                    ForEach(day.notes, id: \.self) { n in
                        Text(n).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                } header: {
                    SectionHeader(title: "\(Calendar.current.isDateInToday(day.date) ? "Today" : day.date.formatted(.dateTime.weekday(.wide))) · \(day.headline)")
                }
                .listRowBackground(DS.Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle("Recovery plan")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Plain-language gaps in recent training, from the same Hevy analysis the coach reads.
enum GymGaps {
    @MainActor static func find(_ model: AppModel, now: Date = Date(), calendar: Calendar = .current) -> [String] {
        guard !model.workouts.isEmpty else { return [] }
        var out: [String] = []
        if let last = model.workouts.map(\.startTime).max() {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: now)).day ?? 0
            if days >= 5 { out.append("No workout logged since \(last.formatted(.dateTime.month(.abbreviated).day())) (\(days) days)") }
        }
        let legs = model.analysis.lastTrained[.legs]
        if legs.map({ (calendar.dateComponents([.day], from: $0, to: now).day ?? 0) > 21 }) ?? true {
            out.append(legs.map { "No leg session since \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? "No leg sessions logged")
        }
        let low = model.analysis.volume.filter { [.shoulders, .quadriceps, .hamstrings, .glutes].contains($0.group) && $0.avg4w < 4 }
        if !low.isEmpty {
            out.append("Low volume: " + low.map(\.group.display).joined(separator: ", ") + " (under 4 sets a week)")
        }
        return out
    }
}

/// Today's planned split and your last session of that same split, so the gym page can show
/// "Today: Push day" with last push day's numbers one tap away. Pure.
enum GymToday {
    /// The most recent workout before today whose dominant split is `focus`.
    static func lastSession(of focus: TrainingCategory, in workouts: [HevyWorkout], category: (HevyWorkout) -> TrainingCategory,
                            now: Date = Date(), calendar: Calendar = .current) -> HevyWorkout? {
        let startOfToday = calendar.startOfDay(for: now)
        return workouts.filter { $0.startTime < startOfToday && category($0) == focus }.max { $0.startTime < $1.startTime }
    }
}

/// One colour rule for lift changes and PRs: improvements green, everything else neutral gray.
/// Red stays for real problems only.
enum GymTrend {
    static func isImprovement(_ pct: Double) -> Bool { pct >= 0.5 }
    static func color(_ pct: Double) -> Color { isImprovement(pct) ? DS.Palette.positive : DS.Palette.secondary }
}
