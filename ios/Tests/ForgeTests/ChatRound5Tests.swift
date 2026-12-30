import XCTest
@testable import Forge

/// AI round 5: "Apply edits without asking" (only edits skip Confirm), Undo snapshots for Hevy and reminder edits,
/// and the compacted phone context.
final class ChatRound5Tests: XCTestCase {
    private func p(_ kind: ProposedAction.Kind, _ payload: [String: JSONValue] = [:], summary: String = "x") -> ProposedAction {
        ProposedAction(id: UUID().uuidString, kind: kind, summary: summary, payload: payload)
    }

    // MARK: Gate

    func testOnlyEditsOfExistingThingsAutoApply() {
        XCTAssertTrue(AutoApply.allows(p(.hevyWorkoutUpdate, ["workout_id": .string("last"), "title": .string("Push")])))
        XCTAssertTrue(AutoApply.allows(p(.hevyRoutineUpsert, ["routine": .string("Push A"), "title": .string("Push B")])))
        XCTAssertTrue(AutoApply.allows(p(.calendarUpsert, ["event_id": .string("ev-3fa9c1"), "start": .string("2026-12-31T16:00:00-06:00")])))
        // New things, deletes, sends, money and Lawn Bros keep the Confirm card.
        XCTAssertFalse(AutoApply.allows(p(.hevyRoutineUpsert, ["title": .string("New routine")])), "a new routine")
        XCTAssertFalse(AutoApply.allows(p(.calendarUpsert, ["title": .string("Dentist")])), "a new event")
        XCTAssertFalse(AutoApply.allows(p(.hevyWorkoutCreate)))
        XCTAssertFalse(AutoApply.allows(p(.calendarDelete, ["event_id": .string("ev-3fa9c1")])))
        XCTAssertFalse(AutoApply.allows(p(.gmailSend)))
        XCTAssertFalse(AutoApply.allows(p(.gmailDraftCreate)))
        XCTAssertFalse(AutoApply.allows(p(.dashboardDelete)))
        XCTAssertFalse(AutoApply.allows(p(.lbDraftMessage)))
        XCTAssertFalse(AutoApply.allows(p(.ordersUpdate, ["action": .string("delete")])))
        // Every kind: only the three edit kinds can ever pass, whatever the payload says.
        let full: [String: JSONValue] = ["event_id": .string("ev-1"), "routine": .string("r"), "workout_id": .string("last"), "action": .string("delivered")]
        let passing = ProposedAction.Kind.allCases.filter { AutoApply.allows(p($0, full)) }
        XCTAssertEqual(Set(passing), [.hevyWorkoutUpdate, .hevyRoutineUpsert, .calendarUpsert])
        for k in ProposedAction.Kind.allCases where p(k, full).isDestructive { XCTAssertFalse(AutoApply.allows(p(k, full)), k.rawValue) }
    }

    func testShouldRunNeedsTheSettingAndAWaitingCard() {
        let edit = p(.calendarUpsert, ["event_id": .string("ev-3fa9c1")])
        XCTAssertTrue(AutoApply.shouldRun(edit, editsOn: true, hevyAll: false))
        XCTAssertFalse(AutoApply.shouldRun(edit, editsOn: false, hevyAll: false))
        XCTAssertFalse(AutoApply.shouldRun(edit, editsOn: false, hevyAll: true), "the Hevy setting doesn't cover the calendar")
        var ran = edit
        ran.state = .done("Moved in your calendar")
        XCTAssertFalse(AutoApply.shouldRun(ran, editsOn: true, hevyAll: true), "never twice")
        // The older "Apply Hevy changes right away" still covers new workouts (it was opt-in).
        XCTAssertTrue(AutoApply.shouldRun(p(.hevyWorkoutCreate), editsOn: false, hevyAll: true))
        XCTAssertFalse(AutoApply.shouldRun(p(.hevyWorkoutCreate), editsOn: true, hevyAll: false))
        XCTAssertFalse(AutoApply.shouldRun(p(.calendarDelete, ["event_id": .string("ev-1")]), editsOn: true, hevyAll: true))
        XCTAssertFalse(AutoApply.shouldRun(p(.gmailSend), editsOn: true, hevyAll: true))
    }

    func testSettingDefaultsOn() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "round5.\(UUID().uuidString)"))
        XCTAssertTrue(AutoApply.isOn(d))
        d.set(false, forKey: AutoApply.key)
        XCTAssertFalse(AutoApply.isOn(d))
        d.set(true, forKey: AutoApply.key)
        XCTAssertTrue(AutoApply.isOn(d))
    }

    func testDoneTextIsPastTense() {
        XCTAssertEqual(AutoApply.doneText(p(.calendarUpsert, summary: "Move \"Gym\" in your calendar")), "Moved \"Gym\" in your calendar")
        XCTAssertEqual(AutoApply.doneText(p(.hevyWorkoutUpdate, summary: "Rename your last Hevy workout to \"Push\"")), "Renamed your last Hevy workout to \"Push\"")
        XCTAssertEqual(AutoApply.doneText(p(.hevyRoutineUpsert, summary: "Update Hevy routine \"A\": notes")), "Updated Hevy routine \"A\": notes")
        var other = p(.calendarUpsert, summary: "Shift it")
        other.state = .done("Updated in your calendar")
        XCTAssertEqual(AutoApply.doneText(other), "Updated in your calendar")
    }

    // MARK: Hevy undo snapshot

    func testHevySnapshotRestoresEveryFieldAndKeepsTypes() throws {
        let json = """
        {"id": "w1", "title": "Push", "description": null, "start_time": "2026-12-29T15:00:00Z", "end_time": "2026-12-29T16:00:00Z",
         "is_private": true,
         "exercises": [{"exercise_template_id": "79D0BB3A", "superset_id": null, "notes": "slow",
                        "sets": [{"type": "normal", "weight_kg": 82.5, "reps": 1, "distance_meters": null, "duration_seconds": null, "rpe": 8}]}]}
        """
        let existing = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let body = try HevyWriter.workoutUpdateBody(existing: existing)
        let snapshot = JSONValue(any: body)
        // A 1-rep set stays a number and is_private stays a boolean (NSNumber bridging would mix them up).
        let workout = snapshot["workout"]
        XCTAssertEqual(workout?["is_private"], .bool(true))
        XCTAssertEqual(workout?["exercises"]?.array.first?["sets"]?.array.first?["reps"], .int(1))
        XCTAssertEqual(workout?["exercises"]?.array.first?["sets"]?.array.first?["weight_kg"], .number(82.5))
        XCTAssertEqual(workout?["title"], .string("Push"))
        XCTAssertEqual(workout?["description"], .null)
        // Undo sends this back: the same JSON as the body built from Hevy's copy.
        let restored = try XCTUnwrap(snapshot.anyValue as? [String: Any])
        let a = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: restored))
        let b = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: body))
        XCTAssertEqual(a, b)
        // The token is a plain value (stored on the card).
        XCTAssertEqual(UndoToken.restoreWorkout(id: "w1", body: snapshot), UndoToken.restoreWorkout(id: "w1", body: snapshot))
        XCTAssertNotEqual(UndoToken.restoreWorkout(id: "w1", body: snapshot), UndoToken.restoreRoutine(id: "w1", body: snapshot))
    }

    // MARK: Reminder edits

    private let snakeDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private let id = "6f1c2b1e-3d4a-4f5b-9c6d-7e8f9a0b1c2d"

    private func reply(_ edits: String) throws -> AgentClient.Reply {
        try snakeDecoder.decode(AgentClient.Reply.self, from: Data("""
        {"reply": "Moved it.", "device_actions": [], "tool_calls": [], "edits": [\(edits)]}
        """.utf8))
    }

    func testReminderEditDecodesAndRestoresThePreviousValues() throws {
        let r = try reply("""
        {"table": "reminders", "id": "\(id)", "tool": "update_reminder",
         "before": {"title": "Dentist", "notes": null, "remind_at": "2026-12-30T15:00:00Z", "repeat_rule": null, "notify_mode": "app", "area_id": null, "completed_at": null},
         "after": {"title": "Dentist", "notes": null, "remind_at": "2027-01-02T15:00:00Z", "repeat_rule": null, "notify_mode": "app", "area_id": null, "completed_at": null}}
        """)
        let e = try XCTUnwrap(r.edits?.first)
        XCTAssertTrue(e.isUndoable)
        XCTAssertEqual(e.state, .done)
        // Keys read back snake_case whatever the decoder did.
        XCTAssertEqual(e.beforeFields["remind_at"], .string("2026-12-30T15:00:00Z"))
        let now = ISO8601DateFormatter().date(from: "2026-12-30T12:00:00Z")!
        XCTAssertEqual(e.summary(timeZone: TimeZone(identifier: "UTC")!, now: now), "Moved \u{201C}Dentist\u{201D} to Sat, Jan 2, 3:00 PM")
        let f = e.restoreFields(now: now)
        XCTAssertEqual(f["remind_at"], .string("2026-12-30T15:00:00Z"))
        XCTAssertEqual(f["completed_at"], .null)
        XCTAssertEqual(f["notes"], .null)
        XCTAssertEqual(f["title"], .string("Dentist"))
        XCTAssertEqual(f["sync_status"], .string("pending_push"))
        XCTAssertNotNil(f["source_modified_at"])
        XCTAssertNil(f["id"])
        XCTAssertNil(f["user_id"])
    }

    func testReminderEditSummariesAndMerging() throws {
        let complete = try XCTUnwrap(try reply("""
        {"table": "reminders", "id": "\(id)", "tool": "complete_reminder",
         "before": {"title": "Pay rent", "remind_at": "2026-12-30T15:00:00Z", "completed_at": null, "notify_mode": "app"},
         "after": {"title": "Pay rent", "remind_at": "2026-12-30T15:00:00Z", "completed_at": "2026-12-30T16:00:00Z", "notify_mode": "app"}}
        """).edits?.first)
        XCTAssertEqual(complete.summary(), "Completed \u{201C}Pay rent\u{201D}")
        XCTAssertEqual(complete.restoreFields()["completed_at"], .null, "Undo reopens it")

        let rename = try XCTUnwrap(try reply("""
        {"table": "reminders", "id": "\(id)", "tool": "update_reminder", "before": {"title": "Call Sam", "notify_mode": "app"},
         "after": {"title": "Call Sam back", "notify_mode": "app"}}
        """).edits?.first)
        XCTAssertEqual(rename.summary(), "Renamed \u{201C}Call Sam\u{201D} to \u{201C}Call Sam back\u{201D}")

        // A title is never written as null; a bad id or another table has no Undo.
        let nullTitle = ChatEdit(table: "reminders", id: id, tool: "update_reminder", before: .object(["title": .null, "notes": .string("n")]))
        XCTAssertNil(nullTitle.restoreFields()["title"])
        XCTAssertFalse(ChatEdit(table: "reminders", id: "nope", tool: "update_reminder", before: .object(["title": .string("a")])).isUndoable)
        XCTAssertFalse(ChatEdit(table: "items", id: id, tool: "upsert_item", before: .object(["title": .string("a")])).isUndoable)

        // Two changes to one reminder: one row, the first "before", the last "after".
        let first = ChatEdit(table: "reminders", id: id, tool: "update_reminder", before: .object(["title": .string("A")]), after: .object(["title": .string("B")]))
        let second = ChatEdit(table: "reminders", id: id, tool: "update_reminder", before: .object(["title": .string("B")]), after: .object(["title": .string("C")]))
        let merged = ChatEdit.merged([first, second])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].beforeFields["title"], .string("A"))
        XCTAssertEqual(merged[0].afterFields["title"], .string("C"))
    }

    func testOlderServerHasNoEdits() throws {
        let r = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(#"{"reply": "Done.", "device_actions": [], "tool_calls": []}"#.utf8))
        XCTAssertNil(r.edits)
        XCTAssertTrue(ChatEdit.merged(r.edits ?? []).isEmpty)
    }

    func testMessageExtrasCarryEditsAndSteps() {
        var old = ChatMessage(id: UUID(), role: "assistant", content: "Moved it.", createdAt: Date())
        old.edits = [ChatEdit(table: "reminders", id: id, tool: "update_reminder", before: .object(["title": .string("A")]))]
        old.steps = ["Checked reminders"]
        XCTAssertTrue(old.hasExtras)
        var saved = ChatMessage(id: UUID(), role: "assistant", content: "Moved it.", createdAt: Date())
        saved.carryExtras(from: old)
        XCTAssertEqual(saved.edits, old.edits)
        XCTAssertEqual(saved.steps, ["Checked reminders"])
        XCTAssertEqual(ChatStepsLine.title(["Checked reminders"]), "Checked reminders")
        XCTAssertEqual(ChatStepsLine.title(["a", "b", "c"]), "3 steps")
    }

    // MARK: Context compaction

    func testContextCompactionKeepsFactsAndDropsRepeats() {
        let ahead = "Next 3 weeks (Dec 31 – Jan 20; check these before scheduling; [ev-…] ids for calendar changes). Events: Wed Dec 31: 4:00 PM-5:00 PM Gym [ev-3fa9c1]"
        let raw = "Today: 9:00 AM Standup [ev-111111]\n\n  Free 10:30 AM-12:00 PM. Gym weekly target: 4 workouts, 2 done this week (Settings); Home shows the same. "
            + "Reminders:. Units: lb, inches, 12-hour time (Hevy stores kg; show lb only). "
            + "Calendar next 7 days: Wed Dec 31 4:00 PM Gym [ev-3fa9c1]. "
            + "Gym weekly target: 4 workouts, 2 done this week (Settings); Home shows the same. " + ahead
        let c = ChatContextCompactor.compact(raw)
        XCTAssertLessThan(c.count, raw.count)
        XCTAssertTrue(c.contains("Today: 9 AM Standup [ev-111111] Free 10:30 AM-12 PM"), c)
        XCTAssertTrue(c.contains("4 PM-5 PM Gym [ev-3fa9c1]"), c)
        XCTAssertFalse(c.contains("Calendar next 7 days"), "the look-ahead has the same events and ids")
        XCTAssertEqual(c.components(separatedBy: "Gym weekly target").count, 2, "said once")
        XCTAssertFalse(c.contains("Reminders:."), "an empty label is left out")
        XCTAssertTrue(c.contains("Units: lb, inches"))
        XCTAssertFalse(c.contains("\n"))
        XCTAssertFalse(c.contains("  "))
    }

    func testContextCompactionKeepsTheWeekWithoutAFullLookAhead() {
        let noIds = "Calendar next 7 days: Wed Dec 31 4:00 PM Gym [ev-3fa9c1]. Next 3 weeks (Dec 31 – Jan 20; check these before scheduling). Events: Wed Dec 31: 4 PM-5 PM Gym"
        XCTAssertTrue(ChatContextCompactor.compact(noIds).contains("Calendar next 7 days"), "the look-ahead lost its ids")
        let cut = "Calendar next 7 days: Wed Dec 31 4:00 PM Gym [ev-3fa9c1]. Next 3 weeks (Dec 31 – Jan 20; [ev-…] ids for calendar changes). Events: Wed Dec 31: 4 PM Gym [ev-3fa9c1]; Thu Jan 1: 9 AM Run…"
        XCTAssertTrue(ChatContextCompactor.compact(cut).contains("Calendar next 7 days"), "the look-ahead was cut short")
        // Nothing to squeeze: unchanged. Short repeats are kept.
        XCTAssertEqual(ChatContextCompactor.compact("Units: kg, cm. Gmail: not connected"), "Units: kg, cm. Gmail: not connected")
        XCTAssertEqual(ChatContextCompactor.compact("Shift 8:30 AM. Shift 8:30 AM"), "Shift 8:30 AM. Shift 8:30 AM")
        XCTAssertEqual(ChatContextCompactor.compact(""), "")
    }
}
