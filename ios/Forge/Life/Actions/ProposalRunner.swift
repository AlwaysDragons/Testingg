import Foundation

/// Runs a chat proposal after you tap Confirm: Hevy through `HevyWriter` (key from the Keychain), Calendar through
/// `CalendarService` (EventKit), Lawn Bros through `LawnBrosActions` (the Lawn Bros store's own saves).
/// After a Hevy write the existing Hevy sync runs so the change shows in the app.
@MainActor
struct ProposalRunner {
    struct Outcome {
        var message: String
        var undo: UndoToken?
    }

    let calendar: CalendarService
    /// The Hevy API key (Keychain, same one the Hevy sync uses).
    let hevyKey: @MainActor () -> String
    /// Your Hevy exercise library, to match exercise titles to template ids.
    let templates: @MainActor () -> [HevyExerciseTemplate]
    /// The existing Hevy sync (and anything that should refresh after it).
    let afterHevy: @MainActor () async -> Void
    /// Exercise title → template id from your Hevy workouts (covers custom exercises).
    var history: @MainActor () -> [String: String] = { [:] }

    func run(_ p: ProposedAction) async throws -> Outcome {
        if p.kind.isLawnBros { return try await Self.readable { try await LawnBrosActions.run(p) } }
        if p.kind.isGmail { return try await GmailActions.run(p) }
        if p.kind.isAppAction { return try await AppActions.run(p) }
        switch p.kind {
        case .calendarUpsert:
            let r = try await calendar.apply(upsert: p)
            return Outcome(message: r.message, undo: r.undo)
        case .calendarDelete:
            let r = try await calendar.apply(delete: p)
            return Outcome(message: r.message, undo: r.undo)
        case .hevyWorkoutUpdate, .hevyWorkoutCreate, .hevyRoutineUpsert:
            let out = try await runHevy(p)
            await afterHevy()
            return out
        default:
            throw CalendarService.ProposalError.other("This change can't run here.")
        }
    }

    /// Lawn Bros messages are written for people; the chat shows `ProposalError` text as it is.
    private static func readable<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch let e as LawnBrosActions.Failure { throw CalendarService.ProposalError.other(e.message) }
    }

    func undo(_ token: UndoToken) async throws {
        switch token {
        case .deleteEvent, .restoreEvent:
            try await calendar.undo(token)
        case .renameWorkout(let id, let title):
            let w = writer
            let existing = try await w.workout(id: id)
            try await w.updateWorkout(id: id, body: HevyWriter.workoutUpdateBody(existing: existing, title: title))
            await afterHevy()
        case .renameRoutine(let id, let title):
            let w = writer
            let existing = try await w.routine(id)
            try await w.updateRoutine(id: id, body: HevyWriter.routineUpdateBody(existing: existing, title: title))
            await afterHevy()
        case .restoreWorkout(let id, let body):
            guard let b = body.anyValue as? [String: Any], !b.isEmpty else { throw HevyWriter.WriteError.badResponse }
            try await writer.updateWorkout(id: id, body: b)
            await afterHevy()
        case .restoreRoutine(let id, let body):
            guard let b = body.anyValue as? [String: Any], !b.isEmpty else { throw HevyWriter.WriteError.badResponse }
            try await writer.updateRoutine(id: id, body: b)
            await afterHevy()
        case .lawnBros(let u):
            try await Self.readable { try await LawnBrosActions.undo(u) }
        case .gmailDraft(let id):
            try await GmailActions.undo(draftId: id)
        case .app(let u):
            try await AppActions.undo(u)
        }
    }

    private var writer: HevyWriter { HevyWriter(apiKey: hevyKey().trimmingCharacters(in: .whitespacesAndNewlines)) }

    private func exercises(_ p: ProposedAction, routine: Bool) async throws -> [[String: Any]]? {
        guard !p.exercises.isEmpty else { return nil }
        var library = templates()
        // Template ids only need the library when a title was given.
        let needsLibrary = p.exercises.contains { ($0["exercise_template_id"]?.string ?? "").isEmpty }
        let past = history()
        if needsLibrary && library.isEmpty { library = try await HevyClient(apiKey: writer.apiKey).allTemplates() }
        do {
            return try HevyWriter.exercises(from: p.exercises, templates: library, history: past, routine: routine)
        } catch HevyWriter.WriteError.unknownExercise(_) {
            // The cached library can be partial: load the whole library once and try again.
            library = try await HevyClient(apiKey: writer.apiKey).allTemplates()
            return try HevyWriter.exercises(from: p.exercises, templates: library, history: past, routine: routine)
        }
    }

    private func runHevy(_ p: ProposedAction) async throws -> Outcome {
        let w = writer
        guard !w.apiKey.isEmpty else { throw HevyWriter.WriteError.missingKey }
        switch p.kind {
        case .hevyWorkoutUpdate:
            let ref = p.string("workout_id") ?? "last"
            let full: [String: Any]
            if ref == "last" {
                // The list endpoint may leave fields out; read the full workout before replacing it.
                let newest = try await w.latestWorkout()
                guard let newestId = newest["id"] as? String else { throw HevyWriter.WriteError.notFound("a workout") }
                full = try await w.workout(id: newestId)
            } else {
                full = try await w.workout(id: ref)
            }
            guard let id = full["id"] as? String else { throw HevyWriter.WriteError.notFound("that workout") }
            let oldTitle = (full["title"] as? String) ?? ""
            let newExercises = try await exercises(p, routine: false)
            let description: String?? = p.has("description") ? .some(p.string("description")) : nil
            let body = try HevyWriter.workoutUpdateBody(existing: full, title: p.string("title"), description: description,
                                                    startTime: HevyWriter.hevyTime(p.string("start_time")),
                                                    endTime: HevyWriter.hevyTime(p.string("end_time")), exercises: newExercises)
            // Hevy's copy before the change, as a full PUT body, so Undo can put every field back (nil if the copy is partial).
            let snapshot = (try? HevyWriter.workoutUpdateBody(existing: full)).map { JSONValue(any: $0) }
            try await w.updateWorkout(id: id, body: body)
            let renameOnly = p.string("title") != nil && newExercises == nil && description == nil
                && !p.has("start_time") && !p.has("end_time")
            if renameOnly, let title = p.string("title") {
                return Outcome(message: "Renamed to \"\(title)\" in Hevy", undo: oldTitle.isEmpty ? nil : .renameWorkout(id: id, title: oldTitle))
            }
            return Outcome(message: "Updated in Hevy", undo: snapshot.map { UndoToken.restoreWorkout(id: id, body: $0) })

        case .hevyWorkoutCreate:
            guard let title = p.string("title"), let start = HevyWriter.hevyTime(p.string("start_time")),
                  let end = HevyWriter.hevyTime(p.string("end_time")) else { throw HevyWriter.WriteError.badResponse }
            let list = try await exercises(p, routine: false) ?? []
            _ = try await w.createWorkout(body: HevyWriter.workoutCreateBody(
                title: title, description: p.string("description"), startTime: start, endTime: end,
                isPrivate: p.bool("is_private") ?? false, exercises: list))
            // Hevy's API can't delete workouts, so there's no Undo; delete it in Hevy if needed.
            return Outcome(message: "Logged in Hevy", undo: nil)

        case .hevyRoutineUpsert:
            // "Update my push routine from my last workouts": the routine auto-update engine (same rule as
            // Gym → Next workout). Only weights, reps and rest change; Undo puts Hevy's copy back.
            if p.bool("from_history") == true, let ref = p.string("routine") {
                guard let model = RoutineAutoUpdate.shared.model else { throw HevyWriter.WriteError.badResponse }
                let r = try await RoutineAutoUpdate.shared.applyFromChat(ref: ref, model: model)
                return Outcome(message: r.message, undo: r.undoBody.map { UndoToken.restoreRoutine(id: r.routineId, body: JSONValue(any: $0)) })
            }
            if let ref = p.string("routine") {
                let existing = try await w.routine(ref)
                guard let id = existing["id"] as? String else { throw HevyWriter.WriteError.notFound("the routine \"\(ref)\"") }
                let oldTitle = (existing["title"] as? String) ?? ""
                let newExercises = try await exercises(p, routine: true)
                let notes: String?? = p.has("notes") ? .some(p.string("notes")) : nil
                let snapshot = (try? HevyWriter.routineUpdateBody(existing: existing)).map { JSONValue(any: $0) }
                try await w.updateRoutine(id: id, body: HevyWriter.routineUpdateBody(existing: existing, title: p.string("title"),
                                                                                    notes: notes, exercises: newExercises))
                if let title = p.string("title"), newExercises == nil, notes == nil {
                    return Outcome(message: "Renamed to \"\(title)\" in Hevy", undo: oldTitle.isEmpty ? nil : .renameRoutine(id: id, title: oldTitle))
                }
                return Outcome(message: "Routine updated in Hevy", undo: snapshot.map { UndoToken.restoreRoutine(id: id, body: $0) })
            }
            guard let title = p.string("title") else { throw HevyWriter.WriteError.badResponse }
            let list = try await exercises(p, routine: true) ?? []
            _ = try await w.createRoutine(body: HevyWriter.routineCreateBody(title: title, notes: p.string("notes"),
                                                                            folderId: p.payload["folder_id"]?.int, exercises: list))
            return Outcome(message: "Routine saved in Hevy", undo: nil)

        default:
            throw HevyWriter.WriteError.badResponse
        }
    }
}
