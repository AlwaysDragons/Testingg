import Foundation

/// The recommended next workout: which split, why, and the planned weight and reps per exercise.
/// One value for Gym Today, Home, widgets, the briefing and the assistant (`GymPlan.recommended`).
struct RecommendedWorkout: Equatable {
    let title: String
    let reason: String
    let exercises: [Item]

    struct Item: Equatable {
        let title: String
        let templateId: String?
        /// Last session at a glance, display units: "380 × 16" (or "Bodyweight × 12").
        let lastText: String?
        /// Planned working weight in kg (Hevy's unit); nil for bodyweight or no history.
        let plannedWeightKg: Double?
        let plannedReps: Int?
        let sets: Int
    }
}

extension RecommendedWorkout {
    /// "Start legs"
    var startTitle: String { "Start " + title.lowercased() }
}

/// Picks the next workout and its numbers. Which workout: `NextWorkout.suggest` (the split trained least
/// recently in Hevy), falling back to the recovery plan's next training day. Exercises: your most recent
/// session of that split, in order. Numbers: the one shared rule (`ProgressionRule`, via `AutoProgression`),
/// layoff gate first. Only counted workouts (`AppModel.countedWorkouts`) are used.
@MainActor
enum GymPlan {
    static func recommended(model: AppModel) -> RecommendedWorkout? {
        let r = model.resolver
        return build(workouts: model.countedWorkouts, primary: { r.primary($0) }, plan: model.plan, lbs: model.useLbs)
    }

    /// One line for the assistant and the briefing: same workout and numbers as the Gym page.
    static func contextLine(model: AppModel) -> String? {
        recommended(model: model).map { contextLine($0, lbs: model.useLbs) }
    }

    // MARK: Pure (unit-tested)

    /// "leg day" / "push day" / "pull day".
    nonisolated static func dayLabel(_ focus: TrainingCategory) -> String {
        focus == .legs ? "leg day" : focus.display.lowercased() + " day"
    }

    nonisolated static func build(workouts: [HevyWorkout], primary: @escaping (HevyExercise) -> MuscleGroup, plan: [DayPlan], lbs: Bool,
                                  now: Date = Date(), calendar: Calendar = .current) -> RecommendedWorkout? {
        let suggestion = NextWorkout.suggest(workouts: workouts, primary: primary, now: now, calendar: calendar)
        let planned = WorkoutTargets.nextPlannedDay(plan, now: now, calendar: calendar)
        guard let focus = suggestion?.focus ?? planned?.focus else { return nil }

        // The last session that trained this split (the same rule NextWorkout dates it by).
        let trained: (HevyWorkout) -> TrainingCategory = { w in
            NextWorkout.categories(of: w, primary: primary).contains(focus) ? focus : .other
        }
        guard let base = WorkoutTargets.plan(focus: focus, subtitle: nil, workouts: workouts.filter { $0.startTime <= now },
                                             category: trained, primary: primary) else {
            // A split you haven't logged yet: name it, no made-up numbers.
            return RecommendedWorkout(title: focus.display, reason: suggestion?.detail ?? planned.map { "Next training day: \($0.label)" } ?? "",
                                      exercises: [])
        }
        // On a mixed day (upper / full body) keep only this split's exercises, when there are any.
        let ofSplit = base.exercises.filter { $0.group.category == focus }
        let exercises = ofSplit.isEmpty ? base.exercises : ofSplit

        let splitGap = suggestion?.focus == focus ? suggestion?.daysSince : nil
        let splitLayoff = (splitGap ?? 0) >= ProgressionRule.layoffDays
        let label = splitLayoff ? dayLabel(focus) : nil
        var layoffLifts = 0
        let items: [RecommendedWorkout.Item] = exercises.map { (e: NextWorkoutPlan.Exercise) -> RecommendedWorkout.Item in
            let sessions = Progression.sessions(title: e.title, templateId: e.templateId, in: workouts)
            let region = Progression.region(title: e.title, group: e.group)
            guard let s = AutoProgression.suggest(sessions: sessions, lbs: lbs, region: region, now: now,
                                                  calendar: calendar, layoffLabel: label) else {
                return .init(title: e.title, templateId: e.templateId, lastText: nil, plannedWeightKg: nil, plannedReps: nil, sets: 3)
            }
            if s.decision == .layoff { layoffLifts += 1 }
            let last = (s.lastWeight.map(Progression.format) ?? "Bodyweight") + " × " + AutoProgression.repsText(s.lastReps)
            return .init(title: e.title, templateId: e.templateId, lastText: last,
                         plannedWeightKg: s.weight.map { AutoProgression.kg($0, lbs: lbs) }, plannedReps: s.reps, sets: s.sets)
        }

        let reason: String
        if splitLayoff, let gap = splitGap {
            reason = "\(gap) days since your last \(dayLabel(focus)), so this starts about 10% lighter."
        } else if layoffLifts > 0 {
            reason = SiriSpeech.count(layoffLifts, "lift") + " not done in 21+ days start about 10% lighter."
        } else if let s = suggestion, s.focus == focus {
            reason = s.lastTrained == nil ? "Not in your Hevy history yet" : "Trained least recently. " + s.detail + "."
        } else {
            reason = planned.map { "Next training day: \($0.label)" } ?? ""
        }
        return RecommendedWorkout(title: focus.display, reason: reason, exercises: items)
    }

    /// Planned weight in display units ("340"), nil for bodyweight.
    nonisolated static func plannedText(_ item: RecommendedWorkout.Item, lbs: Bool) -> String? {
        guard let reps = item.plannedReps else { return nil }
        guard let kg = item.plannedWeightKg else { return "\(reps) reps" }
        let display = Progression.clean(Progression.display(kg, lbs: lbs), lbs: lbs)
        return "\(Progression.format(display)) × \(reps)"
    }

    /// "Next workout (same as the Gym page): Legs. 37 days since … Squat 340 lb × 16 (3 sets); …"
    nonisolated static func contextLine(_ rec: RecommendedWorkout, lbs: Bool) -> String {
        let unit = lbs ? "lb" : "kg"
        let lifts = rec.exercises.prefix(5).compactMap { i -> String? in
            guard let reps = i.plannedReps else { return nil }
            let w = i.plannedWeightKg.map { Progression.format(Progression.clean(Progression.display($0, lbs: lbs), lbs: lbs)) + " \(unit)" } ?? "bodyweight"
            return "\(i.title) \(w) × \(reps) (\(SiriSpeech.count(i.sets, "set")))"
        }
        var line = "Next workout (same as the Gym page): \(rec.title)"
        if !rec.reason.isEmpty { line += ". " + rec.reason.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        if !lifts.isEmpty { line += ". Targets: " + lifts.joined(separator: "; ") }
        return line
    }
}
