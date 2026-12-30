import XCTest
@testable import Forge

/// Round 7: failed sends that stay "Not sent" and never resend the wrong message, longer chat history,
/// document deletes from chat, and the YMCA pay line in the chat's phone context. Pure logic only.
final class ChatRound7Tests: XCTestCase {
    private let snakeDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()
    private let id = "3f2a9c1e-1111-4222-8333-444455556666"

    // MARK: Failed sends

    private func line(_ role: String, _ text: String, notSent: Bool = false, error: Bool = false, retry: String? = nil, at t: TimeInterval) -> ChatMessage {
        var m = ChatMessage(id: UUID(), role: role, content: text, createdAt: Date(timeIntervalSince1970: t), isError: error)
        m.notSent = notSent
        m.retryText = retry
        return m
    }

    func testResendingAFailedMessageReplacesItsNotSentLineAndError() {
        let list = [
            line("user", "Log my run", at: 1), line("assistant", "Logged.", at: 2),
            line("user", "Move gym to 6", notSent: true, at: 3),
            line("assistant", "Claude is busy right now. Tap Retry in a moment.", error: true, retry: "Move gym to 6", at: 4),
        ]
        let out = ChatStore.droppingFailedAttempt(list, resending: " Move gym to 6 ")
        XCTAssertEqual(out.map(\.content), ["Log my run", "Logged."])
    }

    func testOtherTextOrSentLinesAreKept() {
        let failed = [
            line("user", "Move gym to 6", notSent: true, at: 3),
            line("assistant", "You're offline.", error: true, retry: "Move gym to 6", at: 4),
        ]
        XCTAssertEqual(ChatStore.droppingFailedAttempt(failed, resending: "Something else").count, 2)
        // A message that did reach the assistant is never removed, even with the same text.
        let sent = [line("user", "Move gym to 6", at: 3), line("assistant", "Moved.", at: 4)]
        XCTAssertEqual(ChatStore.droppingFailedAttempt(sent, resending: "Move gym to 6").count, 2)
        // A photo message's marker is ignored when matching.
        let photo = [line("user", "[Photo] What is this?", notSent: true, at: 3)]
        XCTAssertTrue(ChatStore.droppingFailedAttempt(photo, resending: "What is this?").isEmpty)
    }

    func testLocalFlagsAreNeverEncoded() throws {
        var m = ChatMessage(id: UUID(), role: "user", content: "hi", createdAt: Date())
        m.notSent = true
        m.retryText = "hi"
        let json = String(decoding: try JSONEncoder().encode(m), as: UTF8.self)
        XCTAssertFalse(json.contains("notSent") || json.contains("retryText"))
        let back = try JSONDecoder().decode(ChatMessage.self, from: try JSONEncoder().encode(m))
        XCTAssertFalse(back.notSent)
        XCTAssertNil(back.retryText)
    }

    // MARK: Long chats

    func testEarlierMessagesOfferedOnlyAfterAFullPage() {
        XCTAssertFalse(ChatStore.mayHaveEarlier(loaded: 12, limit: ChatStore.pageSize))
        XCTAssertTrue(ChatStore.mayHaveEarlier(loaded: ChatStore.pageSize, limit: ChatStore.pageSize))
        XCTAssertFalse(ChatStore.mayHaveEarlier(loaded: ChatStore.maxHistory, limit: ChatStore.maxHistory))
    }

    // MARK: Document deletes

    func testDocumentDeleteCardRunsOnlyItsFunction() throws {
        let json = #"{"reply":"Tap Confirm to apply.","tool_calls":[],"device_actions":[{"type":"dashboard.delete","id":"d1","needs_confirmation":true,"summary":"Delete document \"Passport\"?","payload":{"tool":"delete_document","fn":"ai_delete_document","args":{"p_id":"\#(id)"},"title":"Passport"}}]}"#
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(json.utf8))
        let p = try XCTUnwrap(ProposedAction.from(reply.deviceActions).first)
        XCTAssertFalse(AutoApply.allows(p))
        let r = try XCTUnwrap(DashboardDeletes.request(p))
        XCTAssertEqual(r.fn, "ai_delete_document")
        XCTAssertEqual(r.args, ["p_id": .string(id)])
    }

    func testStoredFileFromTheDeleteResult() {
        XCTAssertEqual(DashboardDeletes.storedFile(from: Data(#"{"action":"deleted","title":"Passport","file_path":"u1/passport.pdf"}"#.utf8)), "u1/passport.pdf")
        XCTAssertNil(DashboardDeletes.storedFile(from: Data(#"{"action":"deleted","file_path":null}"#.utf8)))
        XCTAssertNil(DashboardDeletes.storedFile(from: Data(#"{"file_path":""}"#.utf8)))
        XCTAssertNil(DashboardDeletes.storedFile(from: Data(#"{"file_path":"../other/x.pdf"}"#.utf8)))
        XCTAssertNil(DashboardDeletes.storedFile(from: Data("null".utf8)))
    }

    // MARK: Pay line

    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func day(_ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: 2027, month: m, day: d, hour: 12))! }

    private func estimate(payday: Date, gross: Double, hours: Double, shifts: Int, takeHome: Double? = nil) -> PaycheckEstimate {
        let s = (0..<shifts).map { i in PayShift(id: "s\(i)", title: "YMCA", start: payday, end: payday, jobId: "y", hours: 1, pay: 1) }
        return PaycheckEstimate(period: PayPeriod(containing: payday, calendar: cal), payday: payday, shifts: s, gross: gross,
                                hours: hours, hoursByJob: [:], takeHome: takeHome)
    }

    func testPayLine() {
        let now = day(1, 4)
        let next = estimate(payday: day(1, 8), gross: 412.5, hours: 30, shifts: 7, takeHome: 350)
        let following = estimate(payday: day(1, 22), gross: 120, hours: 8, shifts: 2)
        XCTAssertEqual(ChatPayContext.line(next: next, following: following, now: now, calendar: cal),
                       "YMCA pay (estimate from the shifts calendar, same as Home): next payday Fri, Jan 8: $412.50 gross, 30 h, 7 shifts, take-home $350; then Fri, Jan 22: $120 so far (8 h, 2 shifts)")
        XCTAssertEqual(ChatPayContext.line(next: estimate(payday: day(1, 5), gross: 40, hours: 2.5, shifts: 1), following: nil, now: now, calendar: cal),
                       "YMCA pay (estimate from the shifts calendar, same as Home): next payday tomorrow: $40 gross, 2.5 h, 1 shift")
        XCTAssertNil(ChatPayContext.line(next: nil, following: following, now: now, calendar: cal))
        XCTAssertNil(ChatPayContext.line(next: estimate(payday: day(1, 8), gross: 0, hours: 0, shifts: 0), following: nil, now: now, calendar: cal))
    }

    func testPayFormatting() {
        XCTAssertEqual(ChatPayContext.money(400), "$400")
        XCTAssertEqual(ChatPayContext.money(0.5), "$0.50")
        XCTAssertEqual(ChatPayContext.money(19.999), "$20")
        XCTAssertEqual(ChatPayContext.hours(7.25), "7.3 h")
        XCTAssertEqual(ChatPayContext.day(day(1, 4), now: day(1, 4), calendar: cal), "today")
    }
}
