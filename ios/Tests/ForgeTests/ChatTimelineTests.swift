import XCTest
@testable import Forge

/// Chat screen rules: timestamp headers, suggestion chips, empty-chat starters, the progressive reveal,
/// the reply markdown additions (code, quotes) and web sources in the agent's reply.
@MainActor
final class ChatTimelineTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: Timestamps

    func testMarkersDayHeadersAndGaps() {
        let now = date(24, 18)
        let ids = (0..<6).map { _ in UUID() }
        let items: [(id: UUID, date: Date)] = [
            (ids[0], date(23, 21, 5)),    // yesterday: day header
            (ids[1], date(23, 21, 10)),   // 5 min later: nothing
            (ids[2], date(24, 9, 0)),     // new day: day header
            (ids[3], date(24, 9, 14)),    // 14 min: nothing
            (ids[4], date(24, 9, 30)),    // 16 min: time
            (ids[5], date(24, 9, 45)),    // exactly 15 min: nothing
        ]
        let m = ChatTimeline.markers(items, now: now, calendar: cal)
        XCTAssertEqual(m[ids[0]], .day("Yesterday 9:05 PM"))
        XCTAssertNil(m[ids[1]])
        XCTAssertEqual(m[ids[2]], .day("Today 9 AM"))
        XCTAssertNil(m[ids[3]])
        XCTAssertEqual(m[ids[4]], .time("9:30 AM"))
        XCTAssertNil(m[ids[5]])
        XCTAssertEqual(m.count, 3)
    }

    func testMarkersEmptyAndSingle() {
        XCTAssertTrue(ChatTimeline.markers([], calendar: cal).isEmpty)
        let id = UUID()
        let m = ChatTimeline.markers([(id, date(24, 7, 30))], now: date(24, 8), calendar: cal)
        XCTAssertEqual(m[id]?.text, "Today 7:30 AM")
    }

    func testDayLabels() {
        let now = date(24, 12)   // Thursday Dec 24 2026
        XCTAssertEqual(ChatTimeline.dayLabel(date(24, 1), now: now, calendar: cal), "Today")
        XCTAssertEqual(ChatTimeline.dayLabel(date(23, 23), now: now, calendar: cal), "Yesterday")
        XCTAssertEqual(ChatTimeline.dayLabel(date(21, 10), now: now, calendar: cal), "Monday")
        XCTAssertEqual(ChatTimeline.dayLabel(date(3, 10), now: now, calendar: cal), "Dec 3")
        XCTAssertEqual(ChatTimeline.dayLabel(date(3, 10, year: 2025), now: now, calendar: cal), "Dec 3, 2025")
    }

    // MARK: Suggestion chips

    func testSuggestionsShowOnlyAfterAFinishedReply() {
        func show(has: Bool = true, reply: Bool = true, error: Bool = false, pending: Bool = false,
                  sending: Bool = false, empty: Bool = true, recording: Bool = false) -> Bool {
            ChatTimeline.showsSuggestions(hasMessages: has, lastIsReply: reply, lastIsError: error, hasPendingProposal: pending,
                                          isSending: sending, draftIsEmpty: empty, isRecording: recording)
        }
        XCTAssertTrue(show())
        XCTAssertFalse(show(has: false))         // empty chat shows its own starters
        XCTAssertFalse(show(reply: false))       // your own line is last
        XCTAssertFalse(show(error: true))
        XCTAssertFalse(show(pending: true))      // Confirm is the next step
        XCTAssertFalse(show(sending: true))
        XCTAssertFalse(show(empty: false))       // typing
        XCTAssertFalse(show(recording: true))
    }

    func testFollowUps() {
        let base = ["Plan my day", "Clear my overdue", "What should I do now?"]
        XCTAssertEqual(ChatTimeline.followUps(base: base, replyHasMore: true, lastAsked: "plan my day"),
                       ["More", "Clear my overdue", "What should I do now?"])
        XCTAssertEqual(ChatTimeline.followUps(base: base, replyHasMore: false, lastAsked: nil), base)
        XCTAssertEqual(ChatTimeline.followUps(base: base + ["A", "B"], replyHasMore: true, lastAsked: nil).count, 4)
    }

    // MARK: Starters

    func testStarterPromptsFollowYourAreas() {
        let all = ChatTimeline.starterPrompts(hasGym: true, hasLawnBros: true, hasPay: true, overdue: 2, hour: 9)
        XCTAssertEqual(all, ["Plan my day", "Clear my overdue", "How was my week at the gym?", "What's on for Lawn Bros this week?"])
        let none = ChatTimeline.starterPrompts(hasGym: false, hasLawnBros: false, hasPay: false, overdue: 0, hour: 20)
        XCTAssertEqual(none, ["How did today go?", "What reminders are due today?", "Remind me to call mom tomorrow at 6"])
        let pay = ChatTimeline.starterPrompts(hasGym: false, hasLawnBros: false, hasPay: true, overdue: 0, hour: 14)
        XCTAssertEqual(pay, ["Plan the rest of my day", "What reminders are due today?", "When is my next YMCA paycheck?"])
        // Questions only: no starter states a number.
        for s in all + none + pay where !s.hasPrefix("Remind me") {
            XCTAssertNil(s.rangeOfCharacter(from: .decimalDigits), s)
        }
    }

    func testTimelyStartersFollowToday() {
        let base = ["Plan my day", "Clear my overdue", "How was my week at the gym?", "When is my next YMCA paycheck?"]
        XCTAssertEqual(ChatTimeline.timelyStarters(base: base, signals: .init()), base)
        let all = ChatTimeline.timelyStarters(base: base, signals: .init(packagesToday: true, workoutDue: "Legs", shiftToday: true))
        XCTAssertEqual(all, ["Plan my day", "When do my packages arrive?", "What's my legs workout today?", "When is my shift today?"])
        let one = ChatTimeline.timelyStarters(base: base, signals: .init(packagesToday: true))
        XCTAssertEqual(one, ["Plan my day", "When do my packages arrive?", "Clear my overdue", "How was my week at the gym?"])
        // A blank split adds nothing; nothing states a number.
        XCTAssertEqual(ChatTimeline.timelyStarters(base: base, signals: .init(workoutDue: " ")), base)
        for s in all { XCTAssertNil(s.rangeOfCharacter(from: .decimalDigits), s) }
    }

    func testGreeting() {
        XCTAssertEqual(ChatTimeline.greeting(hour: 7), "Good morning")
        XCTAssertEqual(ChatTimeline.greeting(hour: 13), "Good afternoon")
        XCTAssertEqual(ChatTimeline.greeting(hour: 21), "Good evening")
    }

    // MARK: Reveal and typing dots

    func testRevealPrefixCutsAtWordEnds() {
        let text = "Mow the front lawn today"
        XCTAssertEqual(ChatTimeline.revealPrefix(text, fraction: 0), "")
        XCTAssertEqual(ChatTimeline.revealPrefix(text, fraction: 1), text)
        XCTAssertEqual(ChatTimeline.revealPrefix(text, fraction: 0.1), "Mow")       // 2 chars → end of "Mow"
        XCTAssertEqual(ChatTimeline.revealPrefix(text, fraction: 0.5), "Mow the front")
        XCTAssertEqual(ChatTimeline.revealPrefix("", fraction: 0.5), "")
        // Grows monotonically and every step is a prefix of the reply.
        var last = ""
        for i in 0...20 {
            let p = ChatTimeline.revealPrefix(text, fraction: Double(i) / 20)
            XCTAssertTrue(text.hasPrefix(p))
            XCTAssertGreaterThanOrEqual(p.count, last.count)
            last = p
        }
    }

    func testRevealDurationIsShort() {
        XCTAssertEqual(ChatTimeline.revealDuration(for: "Done."), 0)
        XCTAssertLessThanOrEqual(ChatTimeline.revealDuration(for: String(repeating: "word ", count: 2000)), 0.7)
        XCTAssertGreaterThan(ChatTimeline.revealDuration(for: String(repeating: "word ", count: 30)), 0)
    }

    func testTypingDotsStayInRange() {
        for i in 0..<3 {
            for t in stride(from: 0.0, through: 3, by: 0.05) {
                let o = ChatTimeline.typingDotOpacity(time: t, index: i)
                XCTAssertGreaterThanOrEqual(o, 0.3 - 1e-9)
                XCTAssertLessThanOrEqual(o, 0.9 + 1e-9)
            }
        }
        XCTAssertNotEqual(ChatTimeline.typingDotOpacity(time: 0.2, index: 0), ChatTimeline.typingDotOpacity(time: 0.2, index: 2))
    }

    // MARK: Markdown additions

    func testCodeBlocksAndQuotes() {
        let blocks = ChatText.blocks("Run this:\n```\nlet x = 1\n  indented\n```\n> A note\n- item")
        XCTAssertEqual(blocks, [.paragraph("Run this:"), .code("let x = 1\n  indented"), .quote("A note"), .bullet("item")])
        // A fence still open while the reply arrives shows as code, without the marker.
        XCTAssertEqual(ChatText.blocks("Here:\n```\nnpm i"), [.paragraph("Here:"), .code("npm i")])
        // Existing blocks are unchanged.
        XCTAssertEqual(ChatText.blocks("# Plan\n1. Gym\n2) Mow"), [.heading("Plan"), .numbered("1.", "Gym"), .numbered("2)", "Mow")])
    }

    func testInlineCodeIsMarked() {
        let s = ChatText.inline("Open `Settings` now")
        XCTAssertEqual(String(s.characters), "Open Settings now")
        let code = s.runs.filter { $0.inlinePresentationIntent?.contains(.code) ?? false }
        XCTAssertEqual(code.count, 1)
        XCTAssertEqual(code.first.map { String(s[$0.range].characters) }, "Settings")
    }

    func testPlainTextForVoiceOver() {
        XCTAssertEqual(ChatText.plain("**Done.** Added it\n- `Mow` lawn\nMore"), "Done. Added it\nMow lawn")
    }

    // MARK: Web sources

    private let snakeDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    func testReplyDecodesWithSources() throws {
        let json = """
        {"reply": "Mow higher in summer.", "tool_calls": [], "device_actions": [],
         "sources": [{"title": "Mowing tips", "url": "https://www.example.com/mow"},
                     {"title": "", "url": "https://example.org/lawn"},
                     {"title": "Dup", "url": "https://www.example.com/mow"},
                     {"title": "Bad", "url": "javascript:alert(1)"}]}
        """
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(json.utf8))
        XCTAssertEqual(reply.sources?.count, 4)
        XCTAssertEqual(reply.sources?[1].title, "https://example.org/lawn")   // no title: the address
        let cleaned = ChatSource.cleaned(reply.sources ?? [])
        XCTAssertEqual(cleaned.map(\.url), ["https://www.example.com/mow", "https://example.org/lawn"])
        XCTAssertEqual(cleaned.map(\.domain), ["example.com", "example.org"])
    }

    func testReplyDecodesWithoutSources() throws {
        let json = #"{"reply": "Done.", "tool_calls": [], "device_actions": []}"#
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(json.utf8))
        XCTAssertNil(reply.sources)
        let nullJSON = #"{"reply": "Done.", "tool_calls": [], "device_actions": [], "sources": null}"#
        XCTAssertNil(try snakeDecoder.decode(AgentClient.Reply.self, from: Data(nullJSON.utf8)).sources)
    }

    func testSourcesSurviveTheSavedRowSwap() {
        var local = ChatMessage(id: UUID(), role: "assistant", content: "Hi", createdAt: Date())
        local.sources = [ChatSource(title: "A", url: "https://a.com")]
        XCTAssertTrue(local.hasExtras)
        var saved = ChatMessage(id: UUID(), role: "assistant", content: "Hi", createdAt: Date())
        saved.carryExtras(from: local)
        XCTAssertEqual(saved.sources, local.sources)
    }
}
