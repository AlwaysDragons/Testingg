import SwiftUI

/// The next workout and the exercises to do in it. Input to `NextWorkoutSection`, so any day suggester
/// (e.g. a "next push/pull/legs day" picker) can feed it: give it a focus or an explicit exercise list.
struct NextWorkoutPlan: Equatable {
    struct Exercise: Equatable {
        let title: String
        let templateId: String?
        let group: MuscleGroup
    }
    /// "Push day"
    let title: String
    /// "Today" / "Tue" / a one-line reason from a suggester.
    let subtitle: String?
    let exercises: [Exercise]
    /// The session the exercise list was taken from, if any.
    let basedOn: HevyWorkout?
}

/// Builds `NextWorkoutPlan`s from Hevy history. Pure.
enum WorkoutTargets {
    /// Exercises of your most recent session of `focus` (the split's routine as you last ran it), in order.
    static func plan(focus: TrainingCategory, subtitle: String?, workouts: [HevyWorkout],
                     category: (HevyWorkout) -> TrainingCategory, primary: (HevyExercise) -> MuscleGroup) -> NextWorkoutPlan? {
        guard let last = workouts.filter({ category($0) == focus }).max(by: { $0.startTime < $1.startTime }) else { return nil }
        var seen = Set<String>()
        let exercises = last.exercises
            .sorted { ($0.index ?? 0) < ($1.index ?? 0) }
            .filter { !$0.workingSets.isEmpty && seen.insert($0.exerciseTemplateId ?? $0.title.lowercased()).inserted }
            .map { NextWorkoutPlan.Exercise(title: $0.title, templateId: $0.exerciseTemplateId, group: primary($0)) }
        guard !exercises.isEmpty else { return nil }
        return NextWorkoutPlan(title: "\(focus.display) day", subtitle: subtitle, exercises: exercises, basedOn: last)
    }

    /// The next planned training day from the existing recovery plan: today if it's a training day not yet
    /// done, else the first upcoming training day. Used until a dedicated day suggester feeds the section.
    static func nextPlannedDay(_ plan: [DayPlan], now: Date = Date(), calendar: Calendar = .current) -> (focus: TrainingCategory, label: String)? {
        let today = calendar.startOfDay(for: now)
        let next = plan
            .filter { calendar.startOfDay(for: $0.date) >= today && $0.isTraining && $0.focus != nil && $0.completedTitle == nil }
            .min { $0.date < $1.date }
        guard let day = next, let focus = day.focus else { return nil }
        let label = calendar.isDate(day.date, inSameDayAs: now) ? "Today"
            : calendar.isDateInTomorrow(day.date) ? "Tomorrow" : day.date.formatted(.dateTime.weekday(.wide))
        return (focus, label)
    }

    /// Progression target for one planned exercise.
    /// Same rule as everywhere else (`ProgressionRule`), layoff gate included.
    static func target(for e: NextWorkoutPlan.Exercise, workouts: [HevyWorkout], lbs: Bool, now: Date = Date(),
                       layoffLabel: String? = nil) -> Progression.Target? {
        Progression.target(sessions: Progression.sessions(title: e.title, templateId: e.templateId, in: workouts),
                           region: Progression.region(title: e.title, group: e.group), lbs: lbs, now: now, layoffLabel: layoffLabel)
    }
}

/// "Next workout" with a target weight per exercise. Shown first on the Gym Today tab.
struct NextWorkoutSection: View {
    @Environment(AppModel.self) private var model
    let plan: NextWorkoutPlan
    let accent: Color

    var body: some View {
        let lbs = model.useLbs
        Section {
            // The one-line reason gets its own row instead of stretching the header to three lines.
            if let why = plan.subtitle {
                Text(why).font(DS.Typo.caption).foregroundStyle(DS.Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(plan.exercises.enumerated()), id: \.offset) { _, e in
                let t = WorkoutTargets.target(for: e, workouts: model.countedWorkouts, lbs: lbs)
                if let lift = model.analysis.lifts.first(where: { $0.title == e.title }) {
                    NavigationLink { GymLiftDetailView(lift: lift, accent: accent) } label: { row(e, t) }
                } else {
                    row(e, t)
                }
            }
        } header: {
            SectionHeader(title: "Next workout · \(plan.title)")
        } footer: {
            Text(ProgressionRule.summary(lbs: model.useLbs))
        }
        .listRowBackground(DS.Palette.surface)
    }

    private func row(_ e: NextWorkoutPlan.Exercise, _ t: Progression.Target?) -> some View {
        ListRow(title: e.title, subtitle: t.map(detail) ?? "No weighted sets logged yet") {
            if let t {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: symbol(t.decision)).font(DS.Typo.caption)
                    RowValue(text: "\(Progression.format(t.weight)) \(t.unit) × \(t.reps)", color: color(t.decision))
                }
                .foregroundStyle(color(t.decision))
            }
        }
        .accessibilityHint(t.map(reason) ?? "")
    }

    /// "Last 135 × 8, 8, 8 · Dec 17" (one line: the arrow and colour on the right say up / hold / down,
    /// and VoiceOver reads the reason).
    private func detail(_ t: Progression.Target) -> String {
        let reps = t.lastReps.map(String.init).joined(separator: ", ")
        let when = t.lastDate.formatted(.dateTime.month(.abbreviated).day())
        return "Last \(Progression.format(t.lastWeight)) × \(reps) · \(when)"
    }

    private func reason(_ t: Progression.Target) -> String {
        switch t.decision {
        case .increase: return "all reps"
        case .hold: return "missed reps, hold"
        case .deload: return "missed twice, drop 10%"
        case .layoff: return t.reason
        }
    }

    private func symbol(_ d: Progression.Decision) -> String {
        switch d {
        case .increase: return "arrow.up"
        case .hold: return "equal"
        case .deload, .layoff: return "arrow.down"
        }
    }

    private func color(_ d: Progression.Decision) -> Color {
        switch d {
        case .increase: return DS.Palette.positive
        case .hold: return DS.Palette.secondary
        case .deload, .layoff: return DS.Palette.warning
        }
    }
}

/// Wires the section to the existing "today's workout" source (the recovery plan's training days).
/// Swap `NextWorkout.nextPlannedDay` for a dedicated day suggester when one exists.
struct NextWorkoutFromPlan: View {
    @Environment(AppModel.self) private var model
    let accent: Color

    var body: some View {
        // The history-based pick (least recently trained split) wins; the planned day is the fallback.
        if let s = model.nextWorkout,
           let plan = WorkoutTargets.plan(focus: s.focus, subtitle: s.reason, workouts: model.countedWorkouts,
                                          category: model.resolver.category(of:), primary: model.resolver.primary) {
            NextWorkoutSection(plan: plan, accent: accent)
        } else if let day = WorkoutTargets.nextPlannedDay(model.plan),
           let plan = WorkoutTargets.plan(focus: day.focus, subtitle: day.label, workouts: model.countedWorkouts,
                                       category: model.resolver.category(of:), primary: model.resolver.primary) {
            NextWorkoutSection(plan: plan, accent: accent)
        }
    }
}
