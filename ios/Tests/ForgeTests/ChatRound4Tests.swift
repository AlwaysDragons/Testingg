import XCTest
@testable import Forge

/// AI round 4: the live progress stream, "Open …" buttons under a reply, dashboard deletes that wait for Confirm,
/// and the clearer Confirm buttons. Pure logic only (no network).
final class ChatRound4Tests: XCTestCase {
    private let snakeDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()
    private let id = "3f2a9c1e-1111-4222-8333-444455556666"

    // MARK: Stream lines

    @MainActor func testStreamParsesProgressPingDoneAndError() throws {
        XCTAssertEqual(AgentStream.parse(#"{"type":"ping"}"#), .ping)
        XCTAssertEqual(AgentStream.parse(#"{"type":"progress","labels":["Checking Gym"," Checking reminders ",""]}"#),
                       .progress(["Checking Gym", "Checking reminders"]))
        XCTAssertNil(AgentStream.parse(#"{"type":"progress","labels":[]}"#))
        XCTAssertNil(AgentStream.parse(""))
        XCTAssertNil(AgentStream.parse("not json"))
        XCTAssertNil(AgentStream.parse(#"{"type":"something_new"}"#))

        guard case .done(let data) = AgentStream.parse(#"{"type":"done","result":{"reply":"Done.","device_actions":[],"tool_calls":[],"links":[{"label":"Open Reminders","url":"forge://reminders"}]}}"#) else {
            return XCTFail("expected done")
        }
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: data)
        XCTAssertEqual(reply.reply, "Done.")
        XCTAssertEqual(reply.links?.first?.url, "forge://reminders")

        guard case .failure(let status, let body) = AgentStream.parse(#"{"type":"error","status":429,"error":"rate_limited"}"#) else {
            return XCTFail("expected failure")
        }
        XCTAssertEqual(status, 429)
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("rate_limited"))
        XCTAssertFalse(text.contains("\"type\""))
        // The friendly message is the same as without streaming.
        XCTAssertEqual(ChatStore.friendly(APIError.http(status, text)), ChatStore.friendly(APIError.http(429, #"{"error":"rate_limited"}"#)))
        XCTAssertTrue(ChatStore.friendly(APIError.http(503, #"{"error":"overloaded"}"#)).contains("busy"))
    }

    func testOlderReplyWithoutLinksStillDecodes() throws {
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(#"{"reply":"Hi.","device_actions":[],"tool_calls":[]}"#.utf8))
        XCTAssertNil(reply.links)
        XCTAssertEqual(ChatLink.cleaned(reply.links), [])
    }

    func testDroppedStreamMayStillBeRunning() {
        XCTAssertTrue(ChatStore.mayStillBeRunning(AgentStreamInterrupted()))
        XCTAssertTrue(AgentStream.isCancelled(CancellationError()))
        XCTAssertTrue(AgentStream.isCancelled(URLError(.cancelled)))
        XCTAssertFalse(AgentStream.isCancelled(URLError(.timedOut)))
    }

    // MARK: Live steps

    func testProgressMergeLineAndDoneSteps() {
        var steps = ChatProgress.merge([], ["Checking Gym", "Checking reminders"])
        steps = ChatProgress.merge(steps, ["Checking reminders", "Drawing a chart"])
        XCTAssertEqual(steps, ["Checking Gym", "Checking reminders", "Drawing a chart"])
        XCTAssertEqual(ChatProgress.merge([], (0..<40).map { "Step \($0)" }).count, ChatProgress.maxSteps)

        // The real step wins over the guess; with no steps it falls back to the old line.
        XCTAssertEqual(ChatProgress.line(hint: "Checking your calendar", steps: steps, seconds: 3), "Drawing a chart")
        XCTAssertEqual(ChatProgress.line(hint: "Checking your calendar", steps: [], seconds: 3), "Checking your calendar")
        XCTAssertNil(ChatProgress.line(hint: nil, steps: [], seconds: 0.2))
        XCTAssertEqual(ChatProgress.line(hint: nil, steps: steps, seconds: 60), "Still working on it")

        XCTAssertEqual(ChatProgress.doneSteps(steps), ["Checking Gym", "Checking reminders"])
        XCTAssertEqual(ChatProgress.doneSteps(["Only"]), [])
        XCTAssertEqual(ChatProgress.doneSteps(["a", "b", "c", "d", "e"]), ["b", "c", "d"])
    }

    // MARK: Links

    func testLinksOnlyOpenScreensTheAppKnows() {
        let links = ChatLink.cleaned([
            ChatLink(label: "Open Reminders", url: "forge://reminders"),
            ChatLink(label: "Again", url: "forge://reminders"),
            ChatLink(label: "Evil", url: "https://example.com"),
            ChatLink(label: "Unknown", url: "forge://settings"),
            ChatLink(label: "  ", url: "forge://gym"),
            ChatLink(label: " Open Gym ", url: "forge://gym"),
            ChatLink(label: "Open area", url: "forge://area/\(id)"),
        ])
        XCTAssertEqual(links.map(\.url), ["forge://reminders", "forge://gym"])
        XCTAssertEqual(links[1].label, "Open Gym")
        XCTAssertEqual(links[0].symbol, "bell")
        XCTAssertEqual(links[1].symbol, "dumbbell")
        XCTAssertEqual(ChatLink(label: "x", url: "forge://lawnbros/leads").symbol, "leaf")
        XCTAssertEqual(ChatLink.cleaned([ChatLink(label: "Open area", url: "forge://area/\(id)")]).count, 1)
        XCTAssertEqual(ChatLink.cleaned([ChatLink(label: "Bad area", url: "forge://area/not-a-uuid")]).count, 0)
    }

    func testLinksSurviveTheSavedRowSwap() {
        var local = ChatMessage(id: UUID(), role: "assistant", content: "Twelve overdue.", createdAt: Date())
        local.links = [ChatLink(label: "Open Reminders", url: "forge://reminders")]
        XCTAssertTrue(local.hasExtras)
        var saved = ChatMessage(id: UUID(), role: "assistant", content: "Twelve overdue.", createdAt: Date())
        saved.carryExtras(from: local)
        XCTAssertEqual(saved.links, local.links)
    }

    // MARK: Deletes after Confirm

    private func deleteCard(_ payload: String) throws -> ProposedAction? {
        let json = #"{"reply":"Tap Confirm to apply.","tool_calls":[],"device_actions":[{"type":"dashboard.delete","id":"d1","needs_confirmation":true,"summary":"Delete reminder \"Dentist\"?","payload":"# + payload + "}]}"
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(json.utf8))
        return ProposedAction.from(reply.deviceActions).first
    }

    func testDeleteCardDecodesAndRunsOnlyTheMatchingFunction() throws {
        let p = try XCTUnwrap(deleteCard(#"{"tool":"delete_reminder","fn":"ai_delete_reminder","args":{"p_id":"\#(id)"},"title":"Dentist"}"#))
        XCTAssertEqual(p.kind, .dashboardDelete)
        XCTAssertFalse(p.kind.isAppAction || p.kind.isHevy || p.kind.isLawnBros)
        XCTAssertEqual(p.symbol, "trash")
        XCTAssertEqual(p.detail(), "This can't be undone.")
        XCTAssertTrue(p.isDestructive)
        XCTAssertEqual(p.confirmTitle, "Delete")
        XCTAssertEqual(p.runningText, "Deleting")
        let r = try XCTUnwrap(DashboardDeletes.request(p))
        XCTAssertEqual(r.fn, "ai_delete_reminder")
        XCTAssertEqual(r.args, ["p_id": .string(id)])

        let person = try XCTUnwrap(deleteCard(#"{"tool":"delete_person","fn":"ai_remove_person","args":{"p_person":"Sam"}}"#))
        XCTAssertEqual(DashboardDeletes.request(person)?.fn, "ai_remove_person")
        XCTAssertTrue(person.detail()?.contains("hangouts") == true)

        let metric = try XCTUnwrap(deleteCard(#"{"tool":"delete_metric","fn":"ai_delete_metric","args":{"p_name":"weight","p_area":null,"p_date":"2026-12-29"}}"#))
        XCTAssertEqual(DashboardDeletes.request(metric)?.fn, "ai_delete_metric")
    }

    func testDeleteCardRefusesAnythingElse() throws {
        let bad = [
            #"{"tool":"delete_reminder","fn":"ai_delete_item","args":{"p_id":"\#(id)"}}"#,          // function doesn't match the tool
            #"{"tool":"upsert_item","fn":"ai_upsert_item","args":{"p_title":"x"}}"#,                // not a delete
            #"{"tool":"delete_item","fn":"ai_delete_item","args":{"p_id":"nope"}}"#,                // not an id
            #"{"tool":"delete_item","fn":"ai_delete_item","args":{"p_id":"\#(id)","p_all":true}}"#, // extra argument
            #"{"tool":"delete_item","fn":"ai_delete_item","args":{}}"#,
            #"{"tool":"delete_person","fn":"ai_remove_person","args":{"p_person":""}}"#,
        ]
        for payload in bad {
            let p = try XCTUnwrap(deleteCard(payload), payload)
            XCTAssertNil(DashboardDeletes.request(p), payload)
        }
        // Another card kind with the same payload never runs here.
        let other = ProposedAction(id: "x", kind: .ordersUpdate, summary: "x",
                                   payload: ["tool": .string("delete_item"), "fn": .string("ai_delete_item"), "args": .object(["p_id": .string(id)])])
        XCTAssertNil(DashboardDeletes.request(other))
        XCTAssertFalse(ProposedAction.fallbackSummary(.dashboardDelete).isEmpty)
    }

    func testConfirmButtonWords() {
        let send = ProposedAction(id: "s", kind: .gmailSend, summary: "Send", payload: [:])
        XCTAssertEqual(send.confirmTitle, "Send")
        XCTAssertFalse(send.isDestructive)
        let cal = ProposedAction(id: "c", kind: .calendarDelete, summary: "Delete", payload: [:])
        XCTAssertEqual(cal.confirmTitle, "Delete")
        let pkgDelete = ProposedAction(id: "p", kind: .ordersUpdate, summary: "x", payload: ["action": .string("delete")])
        let pkgArchive = ProposedAction(id: "q", kind: .ordersUpdate, summary: "x", payload: ["action": .string("archive")])
        XCTAssertTrue(pkgDelete.isDestructive)
        XCTAssertEqual(pkgArchive.confirmTitle, "Confirm")
        XCTAssertEqual(pkgArchive.runningText, "Updating Packages")
        let hevy = ProposedAction(id: "h", kind: .hevyWorkoutUpdate, summary: "x", payload: [:])
        XCTAssertEqual(hevy.confirmTitle, "Confirm")
        XCTAssertEqual(hevy.confirmHint, "Applies this change in Hevy")
        XCTAssertEqual(ProposedAction(id: "e", kind: .calendarUpsert, summary: "x", payload: [:]).runningText, "Applying to your calendar")
    }
}
