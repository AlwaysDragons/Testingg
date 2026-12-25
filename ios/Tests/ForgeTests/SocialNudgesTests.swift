import XCTest
@testable import Forge

/// Catch-up nudges: usual gap between hangouts (median), setting / default fallback, overdue rule.
final class SocialNudgesTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func daysAgo(_ n: Int) -> Date { cal.date(byAdding: .day, value: -n, to: now)! }
    private let jake = UUID()

    func testMedianGapOddAndEven() {
        // Gaps 10, 10, 30 → median 10.
        XCTAssertEqual(SocialNudges.medianGap([daysAgo(73), daysAgo(43), daysAgo(33), daysAgo(23)], calendar: cal), 10)
        // Gaps 4, 10 → median 7.
        XCTAssertEqual(SocialNudges.medianGap([daysAgo(14), daysAgo(10), daysAgo(0)], calendar: cal), 7)
    }

    func testMedianGapNeedsThreeHangoutDays() {
        XCTAssertNil(SocialNudges.medianGap([daysAgo(10), daysAgo(0)], calendar: cal))
        // Two hangouts on the same day count once.
        XCTAssertNil(SocialNudges.medianGap([daysAgo(10), daysAgo(0), daysAgo(0).addingTimeInterval(3600)], calendar: cal))
    }

    func testExpectedEveryFallsBack() {
        XCTAssertEqual(SocialNudges.expectedEvery(hangouts: [daysAgo(5)], setting: 14, calendar: cal).days, 14)
        XCTAssertEqual(SocialNudges.expectedEvery(hangouts: [daysAgo(5)], setting: 14, calendar: cal).source, .setting)
        XCTAssertEqual(SocialNudges.expectedEvery(hangouts: [], setting: nil, calendar: cal).days, 21)
        XCTAssertEqual(SocialNudges.expectedEvery(hangouts: [], setting: nil, calendar: cal).source, .fallback)
    }

    func testJakeExampleLine() {
        let n = SocialNudges.nudge(personId: jake, name: "Jake", phone: nil,
                                   hangouts: [daysAgo(53), daysAgo(43), daysAgo(33), daysAgo(23)],
                                   setting: nil, snoozedUntil: nil, now: now, calendar: cal)
        XCTAssertEqual(n?.line, "Haven't seen Jake in 23 days (usually every 10)")
    }

    func testHistoryNeedsMarginBeforeFlagging() {
        XCTAssertFalse(SocialNudges.isOverdue(daysSince: 3, every: 2, source: .history))   // 1.5× but only +1 day
        XCTAssertFalse(SocialNudges.isOverdue(daysSince: 14, every: 10, source: .history))
        XCTAssertTrue(SocialNudges.isOverdue(daysSince: 15, every: 10, source: .history))
        XCTAssertFalse(SocialNudges.isOverdue(daysSince: 21, every: 21, source: .fallback))
        XCTAssertTrue(SocialNudges.isOverdue(daysSince: 22, every: 21, source: .fallback))
    }

    func testNoHangoutsOrSnoozedGivesNoNudge() {
        XCTAssertNil(SocialNudges.nudge(personId: jake, name: "Jake", phone: nil, hangouts: [], setting: 7,
                                        snoozedUntil: nil, now: now, calendar: cal))
        XCTAssertNil(SocialNudges.nudge(personId: jake, name: "Jake", phone: nil, hangouts: [daysAgo(60)], setting: nil,
                                        snoozedUntil: now.addingTimeInterval(86_400), now: now, calendar: cal))
        // An expired snooze doesn't hide it.
        XCTAssertNotNil(SocialNudges.nudge(personId: jake, name: "Jake", phone: nil, hangouts: [daysAgo(60)], setting: nil,
                                           snoozedUntil: now.addingTimeInterval(-60), now: now, calendar: cal))
    }

    func testSortedByHowFarPastTheirRhythm() {
        let a = Person(id: UUID(), name: "A", birthday: nil, lastContacted: nil, notes: nil, giftIdeas: .null, contactEveryDays: 10, phone: nil)
        let b = Person(id: UUID(), name: "B", birthday: nil, lastContacted: nil, notes: nil, giftIdeas: .null, contactEveryDays: nil, phone: nil)
        let list = SocialNudges.nudges(people: [b, a], hangouts: [a.id: [daysAgo(30)], b.id: [daysAgo(30)]], snoozes: [:], now: now, calendar: cal)
        XCTAssertEqual(list.map(\.name), ["A", "B"])   // 30/10 beats 30/21
    }

    func testMessagesURLNeverIncludesSendAndKeepsDraft() {
        let url = SocialNudges.messagesURL(phone: "(555) 123-4567", body: "Hey Jake, been a while")
        XCTAssertEqual(url?.absoluteString, "sms:5551234567&body=Hey%20Jake,%20been%20a%20while")
    }
}
