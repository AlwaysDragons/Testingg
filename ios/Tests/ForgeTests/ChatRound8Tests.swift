import XCTest
@testable import Forge

/// Round 8: chat titles from the assistant, history grouped by day, saved prompts, the length counter. Pure logic.
final class ChatRound8Tests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        c.locale = Locale(identifier: "en_US")
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    // MARK: Titles

    func testTitlesAreCleanedAndCut() {
        XCTAssertEqual(ChatTitles.cleaned("  \"Tomorrow's   plan\" "), "Tomorrow's plan")
        XCTAssertEqual(ChatTitles.cleaned("\u{201C}Gym week\u{201D}"), "Gym week")
        XCTAssertNil(ChatTitles.cleaned("   "))
        XCTAssertNil(ChatTitles.cleaned("\"\""))
        let long = ChatTitles.cleaned(String(repeating: "word ", count: 30))!
        XCTAssertLessThanOrEqual(long.count, ChatTitles.maxChars)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    func testANewTitleNeverReplacesARename() {
        XCTAssertTrue(ChatTitles.shouldApply(current: "plan my day", saved: "plan my day", new: "Day plan"))
        XCTAssertFalse(ChatTitles.shouldApply(current: "My own name", saved: "plan my day", new: "Day plan"))
        XCTAssertFalse(ChatTitles.shouldApply(current: "Day plan", saved: "Day plan", new: "Day plan"))
    }

    // MARK: History groups

    func testHistoryGroupsByDayThenMonth() {
        let now = date(2026, 12, 30, 15)
        let t = { (name: String, at: Date) in ChatThread(id: UUID(), title: name, updatedAt: at) }
        let threads = [
            t("older", date(2025, 11, 2)), t("today", date(2026, 12, 30, 9)), t("yesterday", date(2026, 12, 29, 23)),
            t("week", date(2026, 12, 25)), t("november", date(2026, 11, 20)), t("today2", date(2026, 12, 30, 14)),
        ]
        let groups = ChatHistoryGroups.group(threads, now: now, calendar: cal)
        XCTAssertEqual(groups.map(\.title), ["Today", "Yesterday", "Previous 7 days", "November", "Nov 2025"])
        XCTAssertEqual(groups[0].threads.map(\.title), ["today2", "today"])   // newest first
        XCTAssertEqual(groups.flatMap(\.threads).count, threads.count)        // nothing dropped
    }

    func testEmptyHistoryHasNoGroups() {
        XCTAssertTrue(ChatHistoryGroups.group([], now: date(2026, 12, 30), calendar: cal).isEmpty)
    }

    // MARK: Saved prompts

    func testSavedPromptsNewestFirstNoRepeatsCapped() {
        var p = ChatSavedPrompts()
        XCTAssertTrue(p.add("Plan my day"))
        XCTAssertTrue(p.add("Log my usual breakfast"))
        XCTAssertTrue(p.add("plan my day "))   // same prompt moves to the front, once
        XCTAssertEqual(p.items, ["plan my day", "Log my usual breakfast"])
        XCTAssertTrue(p.contains("PLAN MY DAY"))
        for i in 0..<20 { p.add("Prompt \(i)") }
        XCTAssertEqual(p.items.count, ChatSavedPrompts.limit)
        XCTAssertEqual(p.items.first, "Prompt 19")
    }

    func testSavedPromptsRefuseEmptyOrLongTextAndDropThePhotoMarker() {
        var p = ChatSavedPrompts()
        XCTAssertFalse(p.add("   "))
        XCTAssertFalse(p.add(String(repeating: "a", count: ChatSavedPrompts.maxChars + 1)))
        XCTAssertTrue(p.add("[Photo] What is this plant?"))
        XCTAssertEqual(p.items, ["What is this plant?"])
        p.remove("what is this plant?")
        XCTAssertTrue(p.items.isEmpty)
    }

    func testSavedPromptsRoundTripThroughDefaults() {
        let suite = "ChatRound8Tests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        var p = ChatSavedPrompts()
        p.add("One"); p.add("Two")
        p.save(d)
        XCTAssertEqual(ChatSavedPrompts.load(d).items, ["Two", "One"])
        d.set(["A", "a", " ", "B"], forKey: ChatSavedPrompts.storageKey)   // odd stored data is cleaned
        XCTAssertEqual(ChatSavedPrompts.load(d).items, ["A", "B"])
    }

    func testMergedChipsPutSavedFirstWithoutRepeats() {
        let out = ChatSavedPrompts.merged(saved: ["Plan my day", "Log water"], suggestions: ["plan my day", "What's overdue?"], max: 3)
        XCTAssertEqual(out, ["Plan my day", "Log water", "What's overdue?"])
    }

    // MARK: Length counter

    func testCounterShowsNearTheLimit() {
        XCTAssertNil(ChatLength.counter(10))
        XCTAssertNil(ChatLength.counter(ChatLength.showFrom - 1))
        XCTAssertEqual(ChatLength.counter(3812, limit: 4000), "3,812 / 4,000")
        XCTAssertFalse(ChatLength.isOver(4000, limit: 4000))
        XCTAssertTrue(ChatLength.isOver(4001, limit: 4000))
    }
}
