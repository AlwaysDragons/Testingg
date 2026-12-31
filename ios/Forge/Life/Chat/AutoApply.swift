import Foundation

/// Settings → Assistant → "Apply edits without asking" (AI round 5, on by default at the user's request).
/// Edits of things that already exist run as soon as the assistant proposes them and show a compact
/// "Done — …" row with Undo. Deletes, sends, money, new items, Gmail and Lawn Bros always keep the Confirm card.
/// Pure (the chat store and the views call it), so the gate is unit-tested.
enum AutoApply {
    static let key = "chat.autoApplyEdits"

    /// On unless you turned it off (the toggle's default is on).
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    /// Only edits of an existing Hevy workout or routine, or an existing calendar event. Never a delete, a send, a
    /// spend, a new workout / routine / event, Gmail, Lawn Bros, concerts, packages or a dashboard delete.
    static func allows(_ p: ProposedAction) -> Bool {
        guard !p.isDestructive else { return false }
        switch p.kind {
        case .hevyWorkoutUpdate: return true
        case .hevyRoutineUpsert: return p.string("routine") != nil      // without it, this makes a new routine
        case .calendarUpsert: return p.string("event_id") != nil        // without it, this adds an event
        default: return false
        }
    }

    /// Runs without a tap: an allowed edit with the setting on, or any Hevy change with the older
    /// "Apply Hevy changes right away" setting. Only a card that is still waiting.
    static func shouldRun(_ p: ProposedAction, editsOn: Bool, hevyAll: Bool) -> Bool {
        guard p.state == .pending else { return false }
        return (editsOn && allows(p)) || (hevyAll && p.kind.isHevy)
    }

    /// "Moved "Dentist" in your calendar" from the card's "Move "Dentist" in your calendar".
    static func doneText(_ p: ProposedAction) -> String {
        // A routine updated from your workouts: the line says what changed ("Updated Push: Bench 80 → 82.5 kg × 8").
        if p.bool("from_history") == true, case .done(let message) = p.state { return message }
        let pastTense = ["Move": "Moved", "Update": "Updated", "Rename": "Renamed", "Change": "Changed", "Edit": "Edited"]
        let s = p.summary
        if let space = s.firstIndex(of: " "), let past = pastTense[String(s[..<space])] {
            return past + s[space...]
        }
        if case .done(let message) = p.state { return message }
        return s
    }
}

// MARK: - Reminder edits with Undo

/// A reminder the turn changed (update_reminder / complete_reminder), with its values before (ai-agent `edits`).
/// Undo puts those values back with the same pending-push rule as every reminder change, so Apple Reminders follows.
struct ChatEdit: Codable, Hashable, Sendable, Identifiable {
    let table: String
    let id: String
    let tool: String
    let before: JSONValue
    var after: JSONValue? = nil

    enum State: String, Codable, Hashable, Sendable { case done, undoing, undone, failed }
    /// Local only (never sent by the server).
    var state: State = .done

    enum CodingKeys: String, CodingKey { case table, id, tool, before, after }

    /// The app's decoder may camelCase dictionary keys; read them back as the database's names.
    var beforeFields: [String: JSONValue] { ProposedAction.snakeKeys(before).object }
    var afterFields: [String: JSONValue] { ProposedAction.snakeKeys(after ?? .null).object }

    /// Only reminders, and only with a real row id.
    var isUndoable: Bool { table == "reminders" && UUID(uuidString: id) != nil && !beforeFields.isEmpty }

    /// "Completed "Dentist"", "Moved "Dentist" to Fri, Jan 2, 9 AM", "Renamed to "Call Sam"", "Updated "Dentist"".
    func summary(timeZone: TimeZone = .current, now: Date = Date()) -> String {
        let b = beforeFields, a = afterFields
        let title = a["title"]?.string ?? b["title"]?.string ?? "reminder"
        let q = "\u{201C}\(title)\u{201D}"
        if tool == "complete_reminder" {
            // A repeating reminder moves to its next time instead of being done.
            if let next = a["remind_at"]?.string, next != b["remind_at"]?.string, a["completed_at"]?.string == nil,
               let d = LifeCoding.parse(next) {
                return "Completed \(q), next \(Self.when(d, timeZone: timeZone, now: now))"
            }
            return "Completed \(q)"
        }
        if let newTitle = a["title"]?.string, let old = b["title"]?.string, newTitle != old {
            return "Renamed \u{201C}\(old)\u{201D} to \(q)"
        }
        if let at = a["remind_at"]?.string, at != b["remind_at"]?.string, let d = LifeCoding.parse(at) {
            return "Moved \(q) to \(Self.when(d, timeZone: timeZone, now: now))"
        }
        return "Updated \(q)"
    }

    /// The fields Undo writes: the old values, marked for the Reminders sync (most recent edit wins).
    func restoreFields(now: Date = Date()) -> Row {
        var f: Row = [:]
        for key in ["title", "notes", "remind_at", "repeat_rule", "notify_mode", "area_id", "completed_at"] {
            guard let v = beforeFields[key] else { continue }
            // A title and notify mode are never null in the table.
            if v == .null && (key == "title" || key == "notify_mode") { continue }
            f[key] = v
        }
        f["sync_status"] = .string("pending_push")
        f["source_modified_at"] = .of(now)
        return f
    }

    /// One row per reminder: the values before the turn's first change and after its last, undoable ones only.
    static func merged(_ list: [ChatEdit]) -> [ChatEdit] {
        var out: [ChatEdit] = []
        for e in list where e.isUndoable {
            if let i = out.firstIndex(where: { $0.id == e.id }) {
                out[i].after = e.after
                if e.tool == "complete_reminder" { out[i] = ChatEdit(table: e.table, id: e.id, tool: e.tool, before: out[i].before, after: e.after) }
            } else {
                out.append(e)
            }
        }
        return out
    }

    static func when(_ d: Date, timeZone: TimeZone, now: Date) -> String {
        ProposedAction.when(start: d, end: nil, allDay: false, timeZone: timeZone, now: now)
    }
}

// MARK: - Hevy snapshots for Undo

extension JSONValue {
    /// A Foundation value from JSONSerialization (or Hevy's reads) as JSON. Booleans stay booleans: NSNumber
    /// bridging would otherwise read a 1 rep set as `true`.
    init(any v: Any) {
        switch v {
        case let s as String:
            self = .string(s)
        case let n as NSNumber:
            // A boolean NSNumber is its own class with type "c"; integers are "q"/"i"/"l", decimals "d"/"f".
            let type = String(cString: n.objCType)
            if type == "c" && Swift.type(of: n) == Swift.type(of: NSNumber(value: true)) { self = .bool(n.boolValue) }
            else if type == "d" || type == "f" { self = .number(n.doubleValue) }
            else { self = .int(n.intValue) }
        case let a as [Any]:
            self = .array(a.map { JSONValue(any: $0) })
        case let o as [String: Any]:
            self = .object(o.mapValues { JSONValue(any: $0) })
        default:
            self = .null
        }
    }
}
