import XCTest
@testable import Forge

/// Round 6 (chat): replies decode even with one odd entry, an answer we can't read is never resent,
/// a second failed Undo doesn't stack its reason, and the VoiceOver text of a reply is worked out once.
final class ChatRound6Tests: XCTestCase {
    private let snakeDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    func testOneBadEntryDropsOnlyThatEntry() throws {
        let json = #"""
        {"reply": "Moved it.", "tool_calls": [{"name": "update_reminder", "ok": true}, {"ok": true}],
         "device_actions": [
           {"type": "reminder.upsert", "reminder": {"id": "r1", "title": "Dentist"}},
           {"type": "calendar.event.upsert", "id": "p1", "needs_confirmation": true, "summary": "Move \"Gym\"", "payload": {"event_id": "ev-1"}}
         ],
         "changes": [{"kind": "reminder", "action": "updated", "title": "Dentist"}, {"kind": "reminder"}],
         "follow_ups": ["Show the week", null, 3]}
        """#
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(json.utf8))
        XCTAssertEqual(reply.reply, "Moved it.")
        XCTAssertEqual(reply.toolCalls.map(\.name), ["update_reminder"])
        // The reminder row without its columns is skipped; the calendar card is kept.
        XCTAssertEqual(reply.deviceActions.map(\.type), ["calendar.event.upsert"])
        XCTAssertEqual(ProposedAction.from(reply.deviceActions).map(\.id), ["p1"])
        XCTAssertEqual(reply.changes?.map(\.title), ["Dentist"])
        XCTAssertEqual(reply.followUps, ["Show the week"])
        XCTAssertNil(reply.sources)
        XCTAssertNil(reply.edits)
    }

    func testMissingListsAndReplyStillDecode() throws {
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(#"{"partial": true}"#.utf8))
        XCTAssertEqual(reply.reply, "")
        XCTAssertTrue(reply.deviceActions.isEmpty)
        XCTAssertTrue(reply.toolCalls.isEmpty)
    }

    func testLossyListSkipsAnyKindOfValue() throws {
        let list = try snakeDecoder.decode(AgentClient.LossyList<String>.self, from: Data(#"["a", null, 3, {"x": 1}, [1], "b"]"#.utf8))
        XCTAssertEqual(list.items, ["a", "b"])
    }

    func testAnAnswerWeCantReadIsNotResent() {
        let bad = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "x"))
        XCTAssertTrue(ChatStore.mayStillBeRunning(bad))
        XCTAssertFalse(ChatStore.mayStillBeRunning(URLError(.notConnectedToInternet)))
    }

    func testSecondFailedUndoReplacesTheReason() {
        let once = ChatStore.undoFailedText("Moved \u{201C}Gym\u{201D}", error: "You're offline.")
        XCTAssertEqual(once, "Moved \u{201C}Gym\u{201D}. Couldn't undo: You're offline.")
        XCTAssertEqual(ChatStore.undoFailedText(once, error: "That didn't work. Try again."),
                       "Moved \u{201C}Gym\u{201D}. Couldn't undo: That didn't work. Try again.")
    }

    @MainActor
    func testVoiceOverTextIsCachedAndUnchanged() {
        let text = "**Done.** Added it\n- `Mow` lawn\nMore"
        XCTAssertEqual(ChatText.plain(text), "Done. Added it\nMow lawn")
        XCTAssertEqual(ChatTextCache.shared.plain(text), "Done. Added it\nMow lawn")
        XCTAssertEqual(ChatText.plain(text), "Done. Added it\nMow lawn")
        XCTAssertNotNil(ChatTextCache.shared.linkDetector)
    }

    func testCacheEmptiesPastItsLimit() {
        let cache = ChatTextCache()
        for i in 0..<ChatTextCache.limit { cache.setPlain("v\(i)", for: "k\(i)") }
        XCTAssertEqual(cache.plain("k0"), "v0")
        cache.setPlain("new", for: "fresh")
        XCTAssertNil(cache.plain("k0"))
        XCTAssertEqual(cache.plain("fresh"), "new")
    }
}
