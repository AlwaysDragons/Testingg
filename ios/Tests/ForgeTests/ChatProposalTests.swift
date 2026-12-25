import XCTest
@testable import Forge

/// Chat proposals: decoding the agent's Hevy / Calendar device actions, and HevyWriter's request bodies
/// (a rename must send every exercise and set back, because Hevy's PUT replaces the whole workout).
final class ChatProposalTests: XCTestCase {
    /// Same settings as SupabaseClient's decoder (snake_case keys become camelCase).
    private let snakeDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private let replyJSON = """
    {"reply": "Proposed. Tap Confirm to apply.", "tool_calls": [{"name": "hevy_update_workout", "ok": true}],
     "device_actions": [
       {"type": "reminder.upsert", "reminder": null},
       {"type": "hevy.workout.update", "id": "a1", "needs_confirmation": true,
        "summary": "Rename your last Hevy workout to \\"Onelife day 31\\"",
        "payload": {"workout_id": "last", "title": "Onelife day 31",
                    "exercises": [{"exercise_template_id": "79D0BB3A", "superset_id": null, "sets": [{"type": "normal", "weight_kg": 80, "reps": 8}]}]}},
       {"type": "calendar.event.delete", "id": "c1", "needs_confirmation": true, "summary": "Delete \\"Standup\\" from your calendar",
        "payload": {"event_id": "ev-3fa9c1", "current_title": "Standup"}},
       {"type": "hevy.unknown.thing", "id": "z9", "needs_confirmation": true, "summary": "x", "payload": {}}
     ]}
    """

    func testDeviceActionsDecodeWithTheAppDecoder() throws {
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(replyJSON.utf8))
        XCTAssertEqual(reply.deviceActions.count, 4)
        let proposals = ProposedAction.from(reply.deviceActions)
        XCTAssertEqual(proposals.map(\.id), ["a1", "c1"])   // reminder and unknown types are left out
        let rename = proposals[0]
        XCTAssertEqual(rename.kind, .hevyWorkoutUpdate)
        XCTAssertEqual(rename.state, .pending)
        XCTAssertEqual(rename.summary, "Rename your last Hevy workout to \"Onelife day 31\"")
        XCTAssertEqual(rename.string("workout_id"), "last")
        XCTAssertEqual(rename.string("title"), "Onelife day 31")
        // Keys read back as snake_case whatever the decoder did to dictionary keys.
        XCTAssertEqual(rename.exercises.first?["exercise_template_id"]?.string, "79D0BB3A")
        XCTAssertEqual(rename.exercises.first?["sets"]?.array.first?["weight_kg"]?.double, 80)
        XCTAssertEqual(proposals[1].kind, .calendarDelete)
        XCTAssertEqual(proposals[1].string("event_id"), "ev-3fa9c1")
        // A repeated action id shows one card.
        XCTAssertEqual(ProposedAction.from(reply.deviceActions + reply.deviceActions).count, 2)
    }

    func testOldServerActionsAreNotProposals() throws {
        let json = #"{"reply": "Done.", "tool_calls": [], "device_actions": [{"type": "reminder.delete", "reminder": null}]}"#
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(json.utf8))
        XCTAssertTrue(ProposedAction.from(reply.deviceActions).isEmpty)
        XCTAssertNil(reply.deviceActions[0].needsConfirmation)
    }

    func testSnakeKeysNormalization() {
        XCTAssertEqual(ProposedAction.snake("exerciseTemplateId"), "exercise_template_id")
        XCTAssertEqual(ProposedAction.snake("exercise_template_id"), "exercise_template_id")
        XCTAssertEqual(ProposedAction.snake("rpe"), "rpe")
        let v = ProposedAction.snakeKeys(.object(["weightKg": .int(80), "sets": .array([.object(["durationSeconds": .null])])]))
        XCTAssertEqual(v["weight_kg"], .int(80))
        XCTAssertEqual(v["sets"]?.array.first?["duration_seconds"], .null)
    }

    // MARK: HevyWriter

    /// A workout as Hevy's GET /v1/workouts/{id} returns it (read-only fields included).
    private var hevyWorkout: [String: Any] {
        let json = """
        {"id": "b459cba5-cd6d-463c-abd6-54f8eafcadcb", "title": "Push", "description": "Felt strong",
         "start_time": "2026-12-23T23:00:00+00:00", "end_time": "2026-12-24T00:10:00+00:00",
         "updated_at": "2026-12-24T00:12:00+00:00", "created_at": "2026-12-24T00:12:00+00:00",
         "exercises": [
           {"index": 0, "title": "Bench Press (Barbell)", "notes": "", "exercise_template_id": "79D0BB3A", "superset_id": null,
            "sets": [{"index": 0, "type": "warmup", "weight_kg": 40, "reps": 10, "distance_meters": null, "duration_seconds": null, "rpe": null},
                     {"index": 1, "type": "normal", "weight_kg": 80, "reps": 8, "distance_meters": null, "duration_seconds": null, "rpe": 8.5}]},
           {"index": 1, "title": "Treadmill", "notes": null, "exercise_template_id": "243710DE", "supersets_id": 2,
            "sets": [{"index": 0, "type": "normal", "weight_kg": null, "reps": null, "distance_meters": 1600, "duration_seconds": 600, "rpe": null,
                      "custom_metric": 3}]}
         ]}
        """
        return try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
    }

    func testRenameKeepsEveryExerciseAndSet() throws {
        let body = try HevyWriter.workoutUpdateBody(existing: hevyWorkout, title: "Onelife day 31")
        let w = try XCTUnwrap(body["workout"] as? [String: Any])
        XCTAssertEqual(w["title"] as? String, "Onelife day 31")
        XCTAssertEqual(w["description"] as? String, "Felt strong")
        XCTAssertEqual(w["start_time"] as? String, "2026-12-23T23:00:00+00:00")
        XCTAssertEqual(w["end_time"] as? String, "2026-12-24T00:10:00+00:00")
        XCTAssertEqual(w["is_private"] as? Bool, false)
        XCTAssertNil(w["updated_at"]); XCTAssertNil(w["id"])
        let ex = try XCTUnwrap(w["exercises"] as? [[String: Any]])
        XCTAssertEqual(ex.count, 2)
        XCTAssertEqual(ex[0]["exercise_template_id"] as? String, "79D0BB3A")
        XCTAssertNil(ex[0]["title"]); XCTAssertNil(ex[0]["index"])       // read-only fields aren't sent
        XCTAssertTrue(ex[0]["superset_id"] is NSNull)
        XCTAssertEqual(ex[1]["superset_id"] as? Int, 2)                  // older "supersets_id" spelling kept
        let sets = try XCTUnwrap(ex[0]["sets"] as? [[String: Any]])
        XCTAssertEqual(sets.count, 2)
        XCTAssertEqual(sets[0]["type"] as? String, "warmup")
        XCTAssertEqual(sets[1]["weight_kg"] as? Double, 80)
        XCTAssertEqual(sets[1]["reps"] as? Int, 8)
        XCTAssertEqual(sets[1]["rpe"] as? Double, 8.5)
        XCTAssertNil(sets[1]["index"])
        let cardio = try XCTUnwrap((ex[1]["sets"] as? [[String: Any]])?.first)
        XCTAssertEqual(cardio["distance_meters"] as? Double, 1600)
        XCTAssertEqual(cardio["duration_seconds"] as? Double, 600)
        XCTAssertEqual(cardio["custom_metric"] as? Double, 3)
        XCTAssertTrue(cardio["weight_kg"] is NSNull)
        // The body is valid JSON for the request.
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: body))
    }

    func testUpdateBodyChangesOnlyWhatWasAsked() throws {
        let cleared = try HevyWriter.workoutUpdateBody(existing: hevyWorkout, description: .some(nil), startTime: "2026-12-23T22:00:00Z")
        let w = try XCTUnwrap(cleared["workout"] as? [String: Any])
        XCTAssertEqual(w["title"] as? String, "Push")
        XCTAssertTrue(w["description"] is NSNull)
        XCTAssertEqual(w["start_time"] as? String, "2026-12-23T22:00:00Z")
        XCTAssertEqual(w["end_time"] as? String, "2026-12-24T00:10:00+00:00")
        let replaced = try HevyWriter.workoutUpdateBody(existing: hevyWorkout, exercises: [["exercise_template_id": "X", "sets": [Any]()]])
        XCTAssertEqual(((replaced["workout"] as? [String: Any])?["exercises"] as? [[String: Any]])?.count, 1)
    }

    /// A PUT replaces the whole workout, so a copy Hevy sent without readable exercises or sets is never sent back.
    func testIncompleteCopyNeverSendsAnEmptyList() throws {
        var noExercises = hevyWorkout; noExercises["exercises"] = nil
        var empty = hevyWorkout; empty["exercises"] = [Any]()
        var garbled = hevyWorkout; garbled["exercises"] = "oops"
        var mixed = hevyWorkout; mixed["exercises"] = [(hevyWorkout["exercises"] as! [Any])[0], 42]
        var noSets = hevyWorkout
        var ex = hevyWorkout["exercises"] as! [[String: Any]]; ex[1]["sets"] = nil; noSets["exercises"] = ex
        var noTemplate = hevyWorkout
        var ex2 = hevyWorkout["exercises"] as! [[String: Any]]; ex2[0]["exercise_template_id"] = NSNull(); noTemplate["exercises"] = ex2
        for broken in [noExercises, empty, garbled, mixed, noSets, noTemplate] {
            XCTAssertThrowsError(try HevyWriter.workoutUpdateBody(existing: broken, title: "x")) {
                XCTAssertEqual($0 as? HevyWriter.WriteError, .incomplete("the workout"))
            }
        }
        XCTAssertThrowsError(try HevyWriter.routineUpdateBody(existing: ["id": "r1", "title": "Push A"], title: "Push B"))
        // An explicit, confirmed exercise list doesn't depend on Hevy's copy.
        XCTAssertNoThrow(try HevyWriter.workoutUpdateBody(existing: noExercises, exercises: [["exercise_template_id": "X", "sets": [Any]()]]))
    }

    func testKeyNeverInErrorText() {
        let key = "hevy-secret-key-123456"
        XCTAssertEqual(HevyWriter.redacting(key, in: "bad key hevy-secret-key-123456"), "bad key •••")
        let message = HevyWriter.WriteError.http(500, HevyWriter.redacting(key, in: "echo: \(key)")).errorDescription ?? ""
        XCTAssertFalse(message.contains(key))
        XCTAssertFalse((HevyWriter.WriteError.http(401, key).errorDescription ?? "").contains(key))
    }

    func testRequestBuilding() throws {
        let body = try JSONSerialization.data(withJSONObject: ["workout": ["title": "x"]])
        let put = HevyWriter.request("PUT", "workouts/abc-123", apiKey: "KEY", body: body)
        XCTAssertEqual(put.httpMethod, "PUT")
        XCTAssertEqual(put.url?.absoluteString, "https://api.hevyapp.com/v1/workouts/abc-123")
        XCTAssertEqual(put.value(forHTTPHeaderField: "api-key"), "KEY")
        XCTAssertEqual(put.value(forHTTPHeaderField: "content-type"), "application/json")
        XCTAssertEqual(put.httpBody, body)
        let get = HevyWriter.request("GET", "workouts", apiKey: "KEY", query: ["pageSize": "5", "page": "1"])
        XCTAssertEqual(get.url?.absoluteString, "https://api.hevyapp.com/v1/workouts?page=1&pageSize=5")
        XCTAssertNil(get.httpBody)
        XCTAssertNil(get.value(forHTTPHeaderField: "content-type"))
    }

    func testUnwrapNewestAndIds() {
        XCTAssertEqual(HevyWriter.unwrap(["workout": ["id": "a"]], key: "workout")?["id"] as? String, "a")
        XCTAssertEqual(HevyWriter.unwrap(["workout": [["id": "b"]]], key: "workout")?["id"] as? String, "b")
        XCTAssertEqual(HevyWriter.unwrap(["id": "c", "title": "x"], key: "workout")?["id"] as? String, "c")
        XCTAssertNil(HevyWriter.unwrap(["error": "nope"], key: "workout"))
        let newest = HevyWriter.newest([["id": "old", "start_time": "2026-12-20T10:00:00Z"],
                                        ["id": "new", "start_time": "2026-12-23T18:00:00-05:00"],
                                        ["id": "mid", "start_time": "2026-12-23T22:00:00Z"]])
        XCTAssertEqual(newest?["id"] as? String, "new")
        XCTAssertTrue(HevyWriter.looksLikeId("b459cba5-cd6d-463c-abd6-54f8eafcadcb"))
        XCTAssertFalse(HevyWriter.looksLikeId("Push A"))
        XCTAssertEqual(HevyWriter.hevyTime("2026-12-23T18:00:00-05:00"), "2026-12-23T23:00:00Z")
    }

    func testExerciseTitlesMatchLooselyAndFromHistory() {
        func t(_ id: String, _ title: String) -> HevyExerciseTemplate {
            HevyExerciseTemplate(id: id, title: title, type: nil, primaryMuscleGroup: nil, secondaryMuscleGroups: nil, isCustom: nil)
        }
        let lib = [t("A", "Triceps Pushdown"), t("B", "Seated Cable Row - V Grip (Cable)"), t("C", "Squat (Barbell)"), t("D", "Squat (Smith Machine)")]
        XCTAssertEqual(HevyWriter.resolveTemplate(title: "Seated Cable Row – V Grip (Cable) ", in: lib), "B")   // dash and space differences
        XCTAssertEqual(HevyWriter.resolveTemplate(title: "Seated Cable Row", in: lib), "B")                       // only one has all the words
        XCTAssertEqual(HevyWriter.resolveTemplate(title: "Triceps Pushdown (Cable - Straight Bar)", in: [], history: ["Triceps Pushdown (Cable - Straight Bar)": "X"]), "X")
        XCTAssertNil(HevyWriter.resolveTemplate(title: "Squat", in: lib))                                         // still never guesses
    }

    func testExerciseTitlesResolveToTemplates() throws {
        let lib = [HevyExerciseTemplate(id: "79D0BB3A", title: "Bench Press (Barbell)", type: nil, primaryMuscleGroup: nil, secondaryMuscleGroups: nil, isCustom: nil),
                   HevyExerciseTemplate(id: "D04AC939", title: "Squat (Barbell)", type: nil, primaryMuscleGroup: nil, secondaryMuscleGroups: nil, isCustom: nil),
                   HevyExerciseTemplate(id: "B5D3A742", title: "Squat (Smith Machine)", type: nil, primaryMuscleGroup: nil, secondaryMuscleGroups: nil, isCustom: nil)]
        XCTAssertEqual(HevyWriter.resolveTemplate(title: "bench press (barbell)", in: lib), "79D0BB3A")
        XCTAssertEqual(HevyWriter.resolveTemplate(title: "Bench", in: lib), "79D0BB3A")          // the only one containing it
        XCTAssertNil(HevyWriter.resolveTemplate(title: "Squat", in: lib))                       // ambiguous: never guess
        let payload: [JSONValue] = [.object(["title": .string("Bench Press (Barbell)"), "sets": .array([.object(["reps": .int(8), "weight_kg": .number(80)])])])]
        let out = try HevyWriter.exercises(from: payload, templates: lib, routine: false)
        XCTAssertEqual(out.first?["exercise_template_id"] as? String, "79D0BB3A")
        XCTAssertEqual((out.first?["sets"] as? [[String: Any]])?.first?["type"] as? String, "normal")
        XCTAssertThrowsError(try HevyWriter.exercises(from: [.object(["title": .string("Squat"), "sets": .array([])])], templates: lib, routine: false)) {
            XCTAssertEqual($0 as? HevyWriter.WriteError, .unknownExercise("Squat"))
        }
        let routine = try HevyWriter.exercises(from: [.object(["exercise_template_id": .string("X"), "rest_seconds": .int(90),
                                                                "sets": .array([.object(["reps": .int(5), "rpe": .number(8)])])])], templates: [], routine: true)
        XCTAssertEqual(routine.first?["rest_seconds"] as? Int, 90)
        XCTAssertNil((routine.first?["sets"] as? [[String: Any]])?.first?["rpe"])               // routines take no RPE
    }

    func testRoutineBodies() throws {
        let set: [String: Any] = ["index": 0, "type": "normal", "weight_kg": 80, "reps": 8]
        let exercise: [String: Any] = ["index": 0, "title": "Bench", "exercise_template_id": "79D0BB3A", "rest_seconds": 120, "sets": [set]]
        let existing: [String: Any] = ["id": "r1", "title": "Push A", "notes": "Heavy", "folder_id": 4, "exercises": [exercise]]
        let r = try XCTUnwrap(try HevyWriter.routineUpdateBody(existing: existing, title: "Push B")["routine"] as? [String: Any])
        XCTAssertEqual(r["title"] as? String, "Push B")
        XCTAssertEqual(r["notes"] as? String, "Heavy")
        XCTAssertNil(r["folder_id"])
        XCTAssertEqual((r["exercises"] as? [[String: Any]])?.first?["rest_seconds"] as? Int, 120)
    }

    // MARK: Calendar ids and card text

    func testCalendarShortIdsAreStableAndMatchTheContext() {
        let start = Date(timeIntervalSince1970: 1_798_300_800)
        let id = CalendarShortId.make(identifier: "ABC:123", start: start)
        XCTAssertEqual(id, CalendarShortId.make("ABC:123@1798300800"))
        XCTAssertNotNil(id.range(of: "^ev-[0-9a-f]{6}$", options: .regularExpression))
        XCTAssertNotEqual(id, CalendarShortId.make(identifier: "ABC:123", start: start.addingTimeInterval(86_400)))

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let e = CalEvent(id: "ABC:123@1798300800", title: "Dentist", start: start, end: start.addingTimeInterval(3600), isAllDay: false, calendarTitle: "Home")
        let withIds = Timeline.context(events: [e], now: start, calendar: cal, ids: true)
        XCTAssertTrue(withIds.contains("Dentist [\(id)]"), withIds)
        XCTAssertFalse(Timeline.context(events: [e], now: start, calendar: cal).contains("[ev-"))   // default unchanged
        let up = Timeline.upcomingLine(events: [e, e], calendar: cal)
        XCTAssertEqual(up?.components(separatedBy: "Dentist").count, 2)                          // deduped
        XCTAssertTrue(up?.contains("[\(id)]") ?? false)
        XCTAssertNil(Timeline.upcomingLine(events: []))
    }

    func testCardDetailLine() {
        let tz = TimeZone(identifier: "America/New_York")!
        let now = LifeCoding.parse("2026-12-24T12:00:00-05:00")!
        let add = ProposedAction(id: "1", kind: .calendarUpsert, summary: "Add",
                                 payload: ["start": .string("2026-12-26T09:00:00-05:00"), "end": .string("2026-12-26T10:00:00-05:00"), "location": .string("Main St")])
        XCTAssertEqual(add.detail(timeZone: tz, now: now), "Sat, Dec 26, 9:00 AM – 10:00 AM · Main St")
        let tomorrow = ProposedAction(id: "2", kind: .calendarUpsert, summary: "Add", payload: ["start": .string("2026-12-25T00:00:00-05:00"), "all_day": .bool(true)])
        XCTAssertEqual(tomorrow.detail(timeZone: tz, now: now), "Tomorrow (all day)")
        let rename = ProposedAction(id: "3", kind: .hevyWorkoutUpdate, summary: "Rename", payload: ["workout_id": .string("last"), "title": .string("x")])
        XCTAssertEqual(rename.detail(timeZone: tz, now: now), "Exercises and sets stay as they are")
        XCTAssertEqual(rename.symbol, "dumbbell")
    }

    func testAllDayEventKeepsTheWrittenDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Chicago")!
        let p = ProposedAction(id: "1", kind: .calendarUpsert, summary: "Add",
                               payload: ["start": .string("2026-12-26T00:00:00Z"), "end": .string("2026-12-27T00:00:00Z"), "all_day": .bool(true)])
        let start = p.allDay("start", calendar: cal)
        XCTAssertEqual(start.map { cal.component(.day, from: $0) }, 26)                     // not Dec 25 (UTC midnight is 6 PM the day before)
        XCTAssertEqual(p.allDay("end", after: start, calendar: cal).map { cal.component(.day, from: $0) }, 26)   // midnight end is exclusive
        let twoDays = ProposedAction(id: "2", kind: .calendarUpsert, summary: "Add",
                                     payload: ["start": .string("2026-12-26"), "end": .string("2026-12-27T12:00:00-06:00"), "all_day": .bool(true)])
        XCTAssertEqual(twoDays.allDay("end", after: twoDays.allDay("start", calendar: cal), calendar: cal).map { cal.component(.day, from: $0) }, 27)
        let utc = ProposedAction(id: "3", kind: .calendarUpsert, summary: "Add", payload: ["start": .string("2026-12-25T00:00:00Z"), "all_day": .bool(true)])
        XCTAssertEqual(utc.detail(timeZone: cal.timeZone, now: LifeCoding.parse("2026-12-24T12:00:00-06:00")!), "Tomorrow (all day)")
    }

    func testProposalErrorsAreReadable() {
        XCTAssertEqual(ChatStore.proposalError(HevyWriter.WriteError.http(401, "")), "Hevy didn't accept the API key. Check it in Settings.")
        XCTAssertEqual(ChatStore.proposalError(CalendarService.ProposalError.eventNotFound), "Couldn't find that event. It may have been moved or deleted.")
        XCTAssertEqual(ChatStore.proposalError(APIError.missingKey("Hevy")), "Add your Hevy API key in Settings first.")
        XCTAssertEqual(ChatStore.proposalError(NSError(domain: "x", code: 1)), "That didn't work. Try again.")
    }

    /// A new workout or routine that timed out may already be in Hevy: say so instead of inviting a duplicate.
    func testTimedOutCreateWarnsBeforeRetry() {
        let log = ProposedAction(id: "1", kind: .hevyWorkoutCreate, summary: "Log", payload: [:])
        let newRoutine = ProposedAction(id: "2", kind: .hevyRoutineUpsert, summary: "Save", payload: ["title": .string("Push A")])
        let editRoutine = ProposedAction(id: "3", kind: .hevyRoutineUpsert, summary: "Save", payload: ["routine": .string("Push A")])
        let rename = ProposedAction(id: "4", kind: .hevyWorkoutUpdate, summary: "Rename", payload: ["title": .string("x")])
        let timeout = URLError(.timedOut)
        XCTAssertTrue(ChatStore.proposalError(timeout, for: log).hasPrefix("Hevy may have saved it"))
        XCTAssertTrue(ChatStore.proposalError(URLError(.networkConnectionLost), for: newRoutine).hasPrefix("Hevy may have saved it"))
        XCTAssertEqual(ChatStore.proposalError(timeout, for: editRoutine), ChatStore.proposalError(timeout))   // a PUT is safe to repeat
        XCTAssertEqual(ChatStore.proposalError(timeout, for: rename), ChatStore.proposalError(timeout))
        XCTAssertEqual(ChatStore.proposalError(HevyWriter.WriteError.http(401, ""), for: log), "Hevy didn't accept the API key. Check it in Settings.")
    }

    func testChatLineKeepsProposalsWhenTheSavedRowReplacesIt() {
        var local = ChatMessage(id: UUID(), role: "assistant", content: "Tap Confirm to apply.", createdAt: Date())
        local.proposals = [ProposedAction(id: "1", kind: .calendarDelete, summary: "Delete", payload: [:]),
                           ProposedAction(id: "2", kind: .hevyWorkoutCreate, summary: "Log", payload: [:])]
        var saved = ChatMessage(id: UUID(), role: "assistant", content: "Tap Confirm to apply.", createdAt: Date())
        XCTAssertFalse(saved.hasExtras)
        saved.carryExtras(from: local)
        XCTAssertEqual(saved.proposals.count, 2)
        XCTAssertTrue(saved.hasExtras)
    }
}
