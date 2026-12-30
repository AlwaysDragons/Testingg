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
                    // Not done yet: the split trained least recently in Hevy (NextWorkout), not the weekday pattern.
                    let next = today.completedTitle == nil && today.isTraining ? model.nextWorkout : nil
                    let todayFocus = next?.focus ?? today.focus
                    let title = today.isTraining ? "Today: \(todayFocus?.display ?? "Training") day" : "Today: rest day"
                    if today.completedTitle == nil, today.isTraining, let focus = todayFocus,
                       let prev = GymToday.lastSession(of: focus, in: model.countedWorkouts, category: model.resolver.category(of:)) {
                        // Today's split opens your last session of it (what you lifted last time).
                        NavigationLink { GymWorkoutDetailView(workout: prev) } label: {
                            ListRow(title: title, subtitle: next?.detail ?? ("Last \(focus.display.lowercased()) day: " + lastLine(prev)), symbol: "calendar", accent: accent)
                        }
                    } else if let next {
                        ListRow(title: title, subtitle: next.detail, symbol: "calendar", accent: accent)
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
                ListRow(title: "Lifts", subtitle: a.stalled.isEmpty ? SiriSpeech.count(a.lifts.count, "exercise") : "\(a.stalled.count) stalled", symbol: "chart.line.uptrend.xyaxis", accent: accent)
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
        return [w.startTime.formatted(.dateTime.month(.abbreviated).day()), SiriSpeech.count(w.workingSetCount, "set"),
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
                if query.isEmpty {
                    EmptyState(symbol: "chart.line.uptrend.xyaxis", title: "No lifts yet", message: "Sync Hevy to see each exercise's progress.")
                        .listRowBackground(DS.Palette.surface)
                } else {
                    EmptyState(symbol: "magnifyingglass", title: "No lifts match \"\(query)\"")
                        .listRowBackground(DS.Palette.surface)
                }
            }
            ForEach(lifts) { lift in
                NavigationLink { GymLiftDetailView(lift: lift, accent: accent) } label: {
                    ListRow(title: lift.title, subtitle: "\(lift.group.display) · " + SiriSpeech.count(lift.points.count, "session")) {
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
    @AppStorage("gym.liftRange") private var range: LiftChartRange = .all
    @State private var showAll = false

    var body: some View {
        let lbs = model.useLbs
        let series = LiftWeightSeries.points(lift.points, lbs: lbs)
        let prDates = Set(series.filter(\.isPR).map(\.date))
        // PR marks come from the full history; the range only narrows what the chart shows.
        let visible = range.filter(series, date: { $0.date })
        let bests = GymRecords.liftBests(title: lift.title, in: model.countedWorkouts)
        let sessions = Array(lift.points.reversed())
        List {
            Section {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    StatView(value: Fmt.weight(lift.bestE1RM, lbs: lbs), label: "Best estimated 1RM")
                    // Same colour as the Lifts list: an improvement is green everywhere.
                    if let t = lift.trendPct {
                        Text(String(format: "%+.0f%% vs the 4 weeks before", t))
                            .font(DS.Typo.caption).monospacedDigit()
                            .foregroundStyle(GymTrend.color(t))
                    }
                    // Top set weight per session; PR sessions in green. Tap to inspect.
                    if series.count > 1 {
                        Picker("Range", selection: $range) {
                            ForEach(LiftChartRange.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if visible.isEmpty {
                            Text("No sessions in this range.").font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                                .frame(minHeight: 60)
                        } else {
                            LiftWeightChart(points: visible, unit: lbs ? "lb" : "kg", accent: accent)
                                .id(range)
                        }
                    }
                }
                .padding(.vertical, DS.Space.s)
            }
            .listRowBackground(DS.Palette.surface)
            if bests.sessions > 0 {
                Section {
                    if let h = bests.heaviest {
                        recordRow("Heaviest weight", Fmt.weight(h.weightKg, lbs: lbs) + " × \(h.reps)", h.date)
                    }
                    if let e = bests.bestE1rm, bests.e1rmKg > 0 {
                        recordRow("Best est. 1RM", Fmt.weight(bests.e1rmKg, lbs: lbs), e.date)
                    }
                    if let r = bests.mostReps {
                        recordRow("Most reps", r.weightKg > 0 ? "\(r.reps) at " + Fmt.weight(r.weightKg, lbs: lbs) : "\(r.reps) reps", r.date)
                    }
                    if let d = bests.bestVolumeDate, bests.bestVolumeKg > 0 {
                        recordRow("Best session volume", Fmt.compact(Fmt.weightValue(bests.bestVolumeKg, lbs: lbs)) + (lbs ? " lb" : " kg"), d)
                    }
                } header: { SectionHeader(title: "Personal records") } footer: {
                    Text(SiriSpeech.count(bests.sessions, "session") + " logged")
                }
                .listRowBackground(DS.Palette.surface)
            }
            Section {
                ForEach(showAll ? sessions : Array(sessions.prefix(20))) { p in
                    ListRow(title: Fmt.set(p.topSet, lbs: lbs), subtitle: p.date.formatted(date: .abbreviated, time: .omitted)) {
                        if prDates.contains(p.date) {
                            RowValue(text: "PR · " + Fmt.weight(p.e1rm, lbs: lbs), color: DS.Palette.positive)
                        } else {
                            RowValue(text: Fmt.weight(p.e1rm, lbs: lbs))
                        }
                    }
                }
                if sessions.count > 20 && !showAll {
                    Button("Show all \(sessions.count) sessions") { withAnimation(DS.Motion.quick) { showAll = true } }
                        .font(DS.Typo.secondary)
                }
            } header: { SectionHeader(title: "Top set per session") } footer: { Text("Right: estimated 1RM. PR: heaviest top set so far.") }
            .listRowBackground(DS.Palette.surface)
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(lift.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func recordRow(_ title: String, _ value: String, _ date: Date) -> some View {
        ListRow(title: title, subtitle: date.formatted(date: .abbreviated, time: .omitted)) {
            RowValue(text: value, color: DS.Palette.primary)
        }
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
                        // Swipe: "Not counted" (kept here with a badge, left out of goal and progress).
                        GymWorkoutRow(workout: w, dateStyle: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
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
        // Records and "vs last time" against earlier counted workouts (same rules as the Finish screen).
        let history = model.countedWorkouts
        let records = GymRecords.records(in: workout, history: history)
        List {
            Section {
                HStack(spacing: DS.Space.l) {
                    StatView(value: "\(Int(workout.durationMinutes.rounded()))", label: "minutes")
                    StatView(value: "\(workout.workingSetCount)", label: "sets")
                    StatView(value: Fmt.compact(Fmt.weightValue(workout.tonnageKg, lbs: lbs)), label: lbs ? "lb lifted" : "kg lifted")
                }
                .padding(.vertical, DS.Space.s)
                if let d = workout.description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
                    Text(d).font(DS.Typo.secondary).foregroundStyle(DS.Palette.secondary)
                }
            } footer: {
                Text(workout.startTime.formatted(date: .complete, time: .omitted) + " at " + ReminderDates.clock(workout.startTime)
                     + (records.isEmpty ? "" : " · " + SiriSpeech.count(records.count, "record")))
            }
            .listRowBackground(DS.Palette.surface)
            ForEach(Array(workout.exercises.enumerated()), id: \.offset) { i, e in
                exerciseSection(e, kinds: records[i] ?? [], history: history, lbs: lbs)
            }
        }
        .scrollContentBackground(.hidden)
        .dsScreen()
        .navigationTitle(workout.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func exerciseSection(_ e: HevyExercise, kinds: [WorkoutLogMath.PRKind], history: [HevyWorkout], lbs: Bool) -> some View {
        let labels = GymRecords.setLabels(e.sets)
        let change = GymRecords.e1rmChangePct(e, before: workout.startTime, in: history, excluding: workout.id)
        let lift = model.analysis.lifts.first { $0.title.caseInsensitiveCompare(e.title) == .orderedSame }
        let top = e.topSet
        return Section {
            ForEach(Array(e.sets.enumerated()), id: \.offset) { j, s in
                ListRow(title: Fmt.set(s, lbs: lbs), subtitle: nil) {
                    // The heaviest-1RM set carries the record mark when the exercise set one.
                    if !kinds.isEmpty, s.type != "warmup", let top, s == top {
                        RowValue(text: "PR · " + labels[j], color: DS.Palette.positive)
                    } else {
                        RowValue(text: labels[j])
                    }
                }
            }
            if let notes = e.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                Text(notes).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
            if let lift {
                NavigationLink { GymLiftDetailView(lift: lift, accent: DS.Palette.accent) } label: {
                    Text("Exercise history").font(DS.Typo.secondary)
                }
            }
        } header: { SectionHeader(title: e.title) } footer: {
            if let line = GymRecords.exerciseFooter(kinds: kinds, change: change) { Text(line) }
        }
        .listRowBackground(DS.Palette.surface)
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
        guard !model.countedWorkouts.isEmpty else { return [] }
        var out: [String] = []
        if let last = model.countedWorkouts.map(\.startTime).max() {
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
