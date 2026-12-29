import SwiftUI

// Gym → Today, redesigned: one "Next workout" card (GymPlan), Start / Resume, Other routine and Empty
// workout, a one-tap soreness question when today's is missing, and the weekly goal with day chips.
// Everything that used to sit here is still reachable (see ios/PROGRESS.md, "Gym Today redesign").

// MARK: - Week (pure, unit-tested)

/// This week's days for the goal card, in the calendar's week (same week as `Analyzer.workoutsThisWeek`).
enum GymWeek {
    struct Day: Identifiable, Equatable {
        var id: Int { index }
        let index: Int
        /// "S", "M", ...
        let letter: String
        let date: Date
        let trained: Bool
        let isToday: Bool
    }

    static func days(workouts: [HevyWorkout], now: Date = Date(), calendar: Calendar = .current) -> [Day] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return [] }
        let trained = Set(workouts.filter { week.contains($0.startTime) }.map { calendar.startOfDay(for: $0.startTime) })
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return (0..<7).compactMap { i in
            guard let d = calendar.date(byAdding: .day, value: i, to: week.start) else { return nil }
            let weekday = calendar.component(.weekday, from: d)
            return Day(index: i, letter: symbols[(weekday - 1) % 7], date: d,
                       trained: trained.contains(calendar.startOfDay(for: d)), isToday: calendar.isDate(d, inSameDayAs: now))
        }
    }

    /// Days left in the week, today included.
    static func daysLeft(now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return 0 }
        let passed = calendar.dateComponents([.day], from: week.start, to: calendar.startOfDay(for: now)).day ?? 0
        return max(0, 7 - passed)
    }

    /// "0 of 4 this week · 2 days left"
    static func line(done: Int, goal: Int, daysLeft: Int) -> String {
        "\(done) of \(goal) this week · " + (daysLeft == 1 ? "last day" : "\(daysLeft) days left")
    }

    /// "legs" / "chest and shoulders" / "back and arms", for the soreness question.
    static func soreWord(_ focus: TrainingCategory?) -> String {
        switch focus {
        case .legs: return "legs"
        case .push: return "chest and shoulders"
        case .pull: return "back and arms"
        default: return "muscles"
        }
    }
}

// MARK: - Next workout card

struct GymNextWorkoutCard: View {
    @Environment(AppModel.self) private var model
    let accent: Color
    @State private var showRoutines = false

    var body: some View {
        let rec = GymPlan.recommended(model: model)
        let lbs = model.useLbs
        Section {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("Next workout").font(DS.Typo.caption.weight(.semibold)).foregroundStyle(accent)
                    Text(rec?.title ?? "Start a workout").font(DS.Typo.title)
                    if let reason = rec?.reason, !reason.isEmpty {
                        Text(reason).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if rec == nil {
                        Text(model.hasHevy ? "Log a workout and the next one is planned from it." : "Connect Hevy to plan from your history.")
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    }
                    if let r = model.restDayReadiness, r.verdict != .trainHard {
                        // Low energy or poor recovery: say so here; the full readiness card is under Progress.
                        Text("\(r.verdict.rawValue): " + (r.topReasons.first?.reason ?? "readiness \(r.score)"))
                            .font(DS.Typo.caption).foregroundStyle(DS.Palette.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let rec, !rec.exercises.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(rec.exercises.enumerated()), id: \.offset) { i, item in
                            if i > 0 { Divider().overlay(DS.Palette.hairline) }
                            liftRow(item, lbs: lbs)
                        }
                    }
                }
                GymStartButtons(rec: rec, lbs: lbs, accent: accent, showRoutines: $showRoutines)
            }
            .padding(.vertical, DS.Space.s)
        }
        .listRowBackground(DS.Palette.surface)
        .navigationDestination(isPresented: $showRoutines) { RoutinePickerView(accent: accent) }
    }

    private func liftRow(_ item: RecommendedWorkout.Item, lbs: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(DS.Typo.body).dsLineLimit(2)
                Text(item.lastText.map { "Last " + $0 } ?? "No sets logged yet")
                    .font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
            }
            Spacer(minLength: DS.Space.s)
            if let planned = GymPlan.plannedText(item, lbs: lbs) {
                Text(planned).font(DS.Typo.bodyEmphasis).monospacedDigit()
            }
        }
        .padding(.vertical, DS.Space.s)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.title + ". " + (GymPlan.plannedText(item, lbs: lbs).map { "Planned \($0). " } ?? "")
                            + (item.lastText.map { "Last time \($0)" } ?? ""))
    }
}

/// Start / Resume. Its own view so only these buttons follow the running workout: the card above (and its
/// plan, which walks the whole history) no longer recomputes on every set you log.
struct GymStartButtons: View {
    @Environment(AppModel.self) private var model
    let rec: RecommendedWorkout?
    let lbs: Bool
    let accent: Color
    @Binding var showRoutines: Bool

    var body: some View {
        let session = WorkoutSession.shared
        if let w = session.workout {
            Button { session.isPresented = true } label: {
                Label("Resume \(WorkoutLogMath.defaultTitle(startedAt: w.startedAt, routine: w.routineTitle))", systemImage: "play.fill")
            }
            .buttonStyle(.dsPrimary(accent))
        } else {
            Button {
                if let rec { session.start(from: rec) } else { session.startEmpty(lbs: lbs) }
            } label: {
                Label(rec?.startTitle ?? "Start workout", systemImage: "play.fill")
            }
            .buttonStyle(.dsPrimary(accent))
            HStack(spacing: DS.Space.s) {
                Button("Other routine") { showRoutines = true }
                    .buttonStyle(DSButtonStyle(kind: .secondary, color: accent, fullWidth: true))
                    .disabled(!model.hasHevy)
                Button("Empty workout") { session.startEmpty(lbs: lbs) }
                    .buttonStyle(DSButtonStyle(kind: .secondary, color: accent, fullWidth: true))
            }
        }
    }
}

// MARK: - Soreness (one tap, only when missing today)

struct GymSorenessCard: View {
    @Environment(AppModel.self) private var model
    let accent: Color
    @State private var local: RestDayReadiness.CheckIn? = RestDayReadiness.loadCheckIn()

    var body: some View {
        if local?.soreness == nil {
            Section {
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    Text("How sore are your \(GymWeek.soreWord(model.nextWorkout?.focus))?").font(DS.Typo.bodyEmphasis)
                    HStack(spacing: DS.Space.s) {
                        option("None", 1)
                        option("A little", 3)
                        option("Very", 5)
                    }
                }
                .padding(.vertical, DS.Space.xs)
            }
            .listRowBackground(DS.Palette.surface)
        }
    }

    private func option(_ title: String, _ value: Int) -> some View {
        Button(title) {
            // Soreness has no column in the morning check-in, so it stays on this phone (energy is kept as is).
            let saved = RestDayReadiness.CheckIn(soreness: value, energy: local?.energy)
            RestDayReadiness.saveCheckIn(saved)
            withAnimation(DS.Motion.standard) { local = saved }
            DS.Haptics.tap()
        }
        .buttonStyle(DSButtonStyle(kind: .secondary, color: accent, size: .small, fullWidth: true))
        .accessibilityLabel("Soreness: \(title)")
    }
}

// MARK: - Weekly goal

struct GymWeeklyGoalCard: View {
    @Environment(AppModel.self) private var model
    let area: Area
    let accent: Color

    var body: some View {
        let goal = GymTarget.effective(config: area.config, trainingDays: model.trainingDays).value
        let days = GymWeek.days(workouts: model.countedWorkouts)
        Section {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                Text(GymWeek.line(done: model.analysis.workoutsThisWeek, goal: goal, daysLeft: GymWeek.daysLeft()))
                    .font(DS.Typo.bodyEmphasis).monospacedDigit()
                HStack(spacing: 0) {
                    ForEach(days) { d in chip(d).frame(maxWidth: .infinity) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Trained on " + (days.filter(\.trained).map { $0.date.formatted(.dateTime.weekday(.wide)) }.joined(separator: ", ").nonEmpty ?? "no days yet"))
            }
            .padding(.vertical, DS.Space.xs)
        }
        .listRowBackground(DS.Palette.surface)
    }

    private func chip(_ d: GymWeek.Day) -> some View {
        Text(d.letter)
            .font(DS.Typo.micro)
            .foregroundStyle(d.trained ? Color.white : d.isToday ? accent : DS.Palette.secondary)
            .frame(width: 30, height: 30)
            .background(Circle().fill(d.trained ? accent : DS.Palette.raised))
            .overlay(Circle().strokeBorder(d.isToday && !d.trained ? accent : .clear, lineWidth: 1.5))
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Finished workouts Hevy didn't take yet (below the fold on Today)

struct GymPendingUploadsSection: View {
    @Environment(AppModel.self) private var model
    let accent: Color

    var body: some View {
        let session = WorkoutSession.shared
        if !session.pending.isEmpty {
            Section {
                ForEach(session.pending) { p in
                    ListRow(title: "\(p.title) isn't in Hevy yet", subtitle: p.lastError, symbol: "exclamationmark.icloud", accent: DS.Palette.warning) {
                        Button("Retry") { Task { await session.retry(p, model: model) } }
                            .buttonStyle(.dsSecondary(accent, size: .small))
                            .disabled(session.isSaving)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Delete", role: .destructive) { session.dropPending(p) }
                    }
                }
            } header: { SectionHeader(title: "Not uploaded") }
            .listRowBackground(DS.Palette.surface)
        }
    }
}

// MARK: - History row with "Not counted"

/// A workout in History: opens its sets; swipe to leave it out of counts (or count it again).
struct GymWorkoutRow: View {
    @Environment(AppModel.self) private var model
    let workout: HevyWorkout
    var dateStyle: Date.FormatStyle = .dateTime.weekday(.abbreviated).month(.abbreviated).day()

    var body: some View {
        let uncounted = UncountedWorkouts.shared.contains(workout.id)
        NavigationLink { GymWorkoutDetailView(workout: workout) } label: {
            ListRow(title: workout.title,
                    subtitle: workout.startTime.formatted(dateStyle) + " · \(Int(workout.durationMinutes.rounded())) min",
                    symbol: "figure.strengthtraining.traditional") {
                if uncounted {
                    DSChip("Not counted")
                } else {
                    RowValue(text: SiriSpeech.count(workout.workingSetCount, "set"))
                }
            }
        }
        .swipeActions(edge: .trailing) {
            Button(uncounted ? "Count" : "Don't count", systemImage: uncounted ? "checkmark.circle" : "minus.circle") {
                UncountedWorkouts.shared.toggle(hevyId: workout.id)
                model.recompute()
                DS.Haptics.tap()
            }
            .tint(uncounted ? DS.Palette.positive : DS.Palette.secondary)
        }
        .accessibilityHint(uncounted ? "Not counted in weekly goal or progress. Swipe to count it." : "Swipe to leave it out of counts.")
    }
}

/// Readiness detail, reachable from Progress → More.
struct GymReadinessPage: View {
    let accent: Color

    var body: some View {
        List { RestDayReadinessCard(accent: accent) }
            .scrollContentBackground(.hidden)
            .dsScreen()
            .navigationTitle("Readiness")
            .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Progress: what moved off Today

/// Under the Progress charts: last workout, lifts (stalls), muscle balance, next-session targets and
/// history; gaps; then "More": physique goal, recovery plan, readiness, the coach and the classic view.
struct GymProgressMoreSections: View {
    @Environment(AppModel.self) private var model
    @Environment(ChatStore.self) private var chat
    let accent: Color
    var openClassic: () -> Void

    var body: some View {
        let a = model.analysis
        Section {
            if let last = model.countedWorkouts.max(by: { $0.startTime < $1.startTime }) {
                NavigationLink { GymWorkoutDetailView(workout: last) } label: {
                    ListRow(title: "Last: \(last.title)",
                            subtitle: last.startTime.formatted(.dateTime.month(.abbreviated).day()) + " · " + SiriSpeech.count(last.workingSetCount, "set"),
                            symbol: "dumbbell", accent: accent)
                }
            }
            NavigationLink { LiftsView(accent: accent) } label: {
                ListRow(title: "Lifts", subtitle: a.stalled.isEmpty ? SiriSpeech.count(a.lifts.count, "exercise") : "\(a.stalled.count) stalled",
                        symbol: "chart.line.uptrend.xyaxis", accent: accent)
            }
            NavigationLink { MuscleBalanceView(accent: accent) } label: {
                ListRow(title: "Muscle balance", subtitle: "Hard sets per muscle this week", symbol: "figure.strengthtraining.traditional", accent: accent)
            }
            NavigationLink { NextSessionView(accent: accent) } label: {
                ListRow(title: "Next session targets", subtitle: "Adjust and save as a Hevy routine", symbol: "arrow.up.right", accent: accent)
            }
            NavigationLink { WorkoutHistoryView(accent: accent) } label: {
                ListRow(title: "History", subtitle: SiriSpeech.count(model.workouts.count, "workout"), symbol: "clock.arrow.circlepath", accent: accent)
            }
        } header: { SectionHeader(title: "Training") }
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

        Section {
            PhysiqueLinkRow(accent: accent)
            if !model.plan.isEmpty {
                NavigationLink { RecoveryPlanView(accent: accent) } label: {
                    ListRow(title: "Recovery plan", subtitle: model.plan.first?.headline, symbol: "drop", accent: accent)
                }
            }
            NavigationLink { GymReadinessPage(accent: accent) } label: {
                ListRow(title: "Readiness", subtitle: model.restDayReadiness.map { "\($0.score) · \($0.verdict.rawValue)" } ?? "Train hard, light or rest",
                        symbol: "gauge.with.needle", accent: accent)
            }
            Button { chat.open(prefill: "Analyze my training and tell me what to change this week.") } label: {
                ListRow(title: "Ask the coach", subtitle: "Plateaus, volume, today's session", symbol: "sparkle", accent: accent)
            }
            .buttonStyle(.plain)
        } header: { SectionHeader(title: "More") } footer: {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text(ProgressionRule.summary(lbs: model.useLbs))
                Button("Classic training view", action: openClassic).font(DS.Typo.caption)
            }
        }
        .listRowBackground(DS.Palette.surface)
    }
}
