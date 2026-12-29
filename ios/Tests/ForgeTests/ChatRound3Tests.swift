import XCTest
@testable import Forge

/// AI round 3: charts in chat, follow-up chips, the 3-week look-ahead context, read-aloud rules, the progress hint,
/// and the concert / package proposals. Pure logic only (no network, no EventKit, no Hevy).
final class ChatRound3Tests: XCTestCase {
    private let snakeDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // MARK: Charts

    func testReplyDecodesChartsAndFollowUps() throws {
        let json = """
        {"reply": "Up 10 lb this month.", "tool_calls": [{"name": "show_chart", "ok": true}], "device_actions": [],
         "charts": [{"title": "Bench press", "kind": "line", "unit": "lb", "y_label": "Top set", "goal": 200,
                     "series": [{"name": "Top set", "points": [{"x": "2026-12-01", "y": 185}, {"x": "2026-12-08", "y": 190},
                                                                {"x": "2026-12-15", "y": "bad"}, {"x": "2026-12-22", "y": 195}]}]}],
         "follow_ups": ["Show last 3 months", "Log today's bench"]}
        """
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(json.utf8))
        let charts = ChatChartSpec.cleaned(reply.charts)
        XCTAssertEqual(charts.count, 1)
        let c = charts[0]
        XCTAssertEqual(c.title, "Bench press")
        XCTAssertEqual(c.kind, .line)
        XCTAssertEqual(c.unit, "lb")
        XCTAssertEqual(c.yLabel, "Top set")
        XCTAssertEqual(c.goal, 200)
        XCTAssertEqual(c.series[0].points.map(\.y), [185, 190, 195])   // the bad point is skipped
        XCTAssertEqual(ChatFollowUps.cleaned(reply.followUps), ["Show last 3 months", "Log today's bench"])
    }

    func testOlderServerReplyHasNoChartsOrFollowUps() throws {
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(#"{"reply": "Done.", "tool_calls": [], "device_actions": []}"#.utf8))
        XCTAssertNil(reply.charts)
        XCTAssertNil(reply.followUps)
        XCTAssertEqual(ChatChartSpec.cleaned(reply.charts), [])
        XCTAssertEqual(ChatFollowUps.cleaned(reply.followUps), [])
    }

    func testChartToleranceAndDrawable() throws {
        let json = #"[{"title": "x", "kind": "pie", "series": [{"name": "a", "points": [{"x": 1, "y": 2}, {"x": 2, "y": 3}]}]},"#
            + #"{"title": "ring", "kind": "ring", "series": [{"name": "a", "points": [{"x": "Today", "y": 1200}]}]},"#
            + #"{"title": "one", "kind": "bar", "series": [{"name": "a", "points": [{"x": "Mon", "y": 1}]}]},"#
            + #"{"title": "stat", "kind": "stat", "series": [{"name": "a", "points": [{"x": "Today", "y": 8421}]}]}]"#
        let list = try snakeDecoder.decode([ChatChartSpec].self, from: Data(json.utf8))
        XCTAssertEqual(list[0].kind, .line)                 // unknown kind draws as a line
        XCTAssertEqual(list[0].series[0].points[0].x, "1")  // numeric x read as a label
        XCTAssertFalse(list[1].isDrawable)                  // a ring needs a goal
        XCTAssertFalse(list[2].isDrawable)                  // a bar chart needs 2 points
        XCTAssertTrue(list[3].isDrawable)
        XCTAssertEqual(ChatChartSpec.cleaned(list).map(\.title), ["x", "stat"])
        let many = Array(repeating: list[3], count: 5)
        XCTAssertEqual(ChatChartSpec.cleaned(many).count, 3)
    }

    func testChartMath() {
        XCTAssertEqual(ChatChartMath.format(1250), "1250")
        XCTAssertEqual(ChatChartMath.format(12500), "12,500")
        XCTAssertEqual(ChatChartMath.format(82.5), "82.5")
        XCTAssertEqual(ChatChartMath.format(0.25), "0.25")
        XCTAssertEqual(ChatChartMath.value(40, unit: "$"), "$40")
        XCTAssertEqual(ChatChartMath.value(-5, unit: "$"), "-$5")
        XCTAssertEqual(ChatChartMath.value(185, unit: "lb"), "185 lb")
        XCTAssertEqual(ChatChartMath.value(42, unit: "%"), "42%")
        XCTAssertEqual(ChatChartMath.value(7, unit: nil), "7")

        let pts = [ChatChartSpec.Point(x: "2026-12-01", y: 185), ChatChartSpec.Point(x: "2026-12-22", y: 195)]
        let line = ChatChartSpec(title: "Bench", kind: .line, unit: "lb", series: [.init(name: "Top set", points: pts)])
        XCTAssertEqual(ChatChartMath.latest(line), 195)
        XCTAssertEqual(ChatChartMath.changeText(line), "Up 10 lb")
        XCTAssertNotNil(ChatChartMath.dates(line))
        let summary = ChatChartMath.summary(line)
        XCTAssertTrue(summary.contains("from 185 lb (Dec 1) to 195 lb (Dec 22)"), summary)
        XCTAssertTrue(summary.contains("2 points"), summary)

        let labels = ChatChartSpec(title: "By day", kind: .bar, series: [.init(name: "", points: [.init(x: "Mon", y: 3), .init(x: "Tue", y: 1)])])
        XCTAssertNil(ChatChartMath.dates(labels))           // labels, not dates
        XCTAssertEqual(ChatChartMath.changeText(labels), "Down 2")

        let ring = ChatChartSpec(title: "Water", kind: .ring, unit: "ml", series: [.init(name: "Today", points: [.init(x: "Today", y: 1500)])], goal: 3000)
        XCTAssertEqual(ChatChartMath.ringProgress(ring), 0.5, accuracy: 0.0001)
        XCTAssertTrue(ChatChartMath.summary(ring).contains("1500 ml of 3000 ml, 50 percent"))
        let over = ChatChartSpec(title: "W", kind: .ring, series: [.init(name: "", points: [.init(x: "", y: 5000)])], goal: 3000)
        XCTAssertEqual(ChatChartMath.ringProgress(over), 1)
    }

    // MARK: Follow-ups

    func testFollowUpsCleanAndBase() {
        XCTAssertEqual(ChatFollowUps.cleaned(["  Show   more ", "show more", "", String(repeating: "x", count: 61), "a", "b", "c"]),
                       ["Show more", "a", "b"])
        XCTAssertEqual(ChatFollowUps.base(server: [], fallback: ["Plan my day"]), ["Plan my day"])
        XCTAssertEqual(ChatFollowUps.base(server: ["Move it to Friday"], fallback: ["Plan my day"]), ["Move it to Friday"])
        // "More" still comes first, and what you just asked isn't offered again.
        let chips = ChatTimeline.followUps(base: ChatFollowUps.base(server: ["Move it to Friday", "Plan my day"], fallback: []),
                                           replyHasMore: true, lastAsked: "plan my day")
        XCTAssertEqual(chips, ["More", "Move it to Friday"])
    }

    // MARK: Progress hint and read aloud

    func testProgressHint() {
        XCTAssertEqual(ChatProgress.hint(for: "What's on my calendar tomorrow?"), "Checking your calendar")
        XCTAssertEqual(ChatProgress.hint(for: "show my bench progress"), "Looking at your workouts")
        XCTAssertEqual(ChatProgress.hint(for: "Any new Lawn Bros leads?"), "Checking Lawn Bros")
        XCTAssertEqual(ChatProgress.hint(for: "how much did I spend this week"), "Checking your money")
        XCTAssertEqual(ChatProgress.hint(for: "When does my package arrive"), "Checking your packages")
        XCTAssertEqual(ChatProgress.hint(for: "remind me to call mom"), "Checking your reminders")
        XCTAssertEqual(ChatProgress.hint(for: "Should I say yes to the Hozier concert?"), "Checking your concerts")
        XCTAssertNil(ChatProgress.hint(for: "hello there"))
        XCTAssertNil(ChatProgress.hint(for: nil))
        XCTAssertNil(ChatProgress.line(hint: "Checking your calendar", seconds: 0.5))
        XCTAssertEqual(ChatProgress.line(hint: "Checking your calendar", seconds: 2), "Checking your calendar")
        XCTAssertEqual(ChatProgress.line(hint: nil, seconds: 2), "Thinking")
        XCTAssertEqual(ChatProgress.line(hint: "Checking your calendar", seconds: 20), "Still working on it")
    }

    func testReadAloudRules() {
        XCTAssertTrue(ChatSpeech.shouldAutoSpeak(byVoice: true, settingOn: true, isError: false))
        XCTAssertFalse(ChatSpeech.shouldAutoSpeak(byVoice: true, settingOn: false, isError: false))   // off by default
        XCTAssertFalse(ChatSpeech.shouldAutoSpeak(byVoice: false, settingOn: true, isError: false))   // typed message
        XCTAssertFalse(ChatSpeech.shouldAutoSpeak(byVoice: true, settingOn: true, isError: true))
        XCTAssertTrue(ChatSpeech.sameMessage(" what's next ", "what's next"))
        XCTAssertFalse(ChatSpeech.sameMessage(nil, "what's next"))
        XCTAssertFalse(ChatSpeech.sameMessage("what's next", "something typed later"))
        XCTAssertEqual(ChatSpeech.readAloudKey, "chat.readRepliesAloud")
    }

    // MARK: 3 weeks ahead

    private func event(_ title: String, _ start: Date, minutes: Int = 60, id: String, calendar: String = "Work", allDay: Bool = false) -> AheadContext.Event {
        AheadContext.Event(shortId: id, title: title, start: start, end: start.addingTimeInterval(Double(minutes) * 60), isAllDay: allDay, calendar: calendar)
    }

    func testAheadGroupsByDayAndCollapsesRepeating() throws {
        let now = at(2026, 12, 29, 10)
        let events = [
            event("Dentist", at(2026, 12, 30, 9), id: "ev-000001", calendar: "Home"),
            event("Today's meeting", at(2026, 12, 29, 15), id: "ev-000009"),               // today: in the Today line instead
            event("YMCA", at(2027, 1, 5, 8), minutes: 240, id: "ev-00000a"),
            event("YMCA", at(2027, 1, 7, 8), minutes: 240, id: "ev-00000b"),
            event("YMCA", at(2027, 1, 9, 8), minutes: 240, id: "ev-00000c"),
            event("Late", at(2027, 1, 19, 18, 30), id: "ev-00000d"),
            event("Too far", at(2027, 1, 20, 9), id: "ev-00000e"),                          // day 22
        ]
        let reminders = [AheadContext.Line(day: at(2027, 1, 2, 9), text: "9 AM Pay rent")]
        let shifts = [event("YMCA", at(2027, 1, 5, 8), minutes: 240, id: ""),                 // already a calendar event
                      event("Lifeguard", at(2027, 1, 3, 6), minutes: 180, id: "")]
        let jobs = [AheadContext.Line(day: at(2027, 1, 10, 9), text: "[job_1] Sat Jan 10 9 AM Smith Mowing $45")]
        let line = try XCTUnwrap(AheadContext.line(events: events, reminders: reminders, shifts: shifts, jobs: jobs, now: now, calendar: cal, limit: 6000))
        XCTAssertTrue(line.hasPrefix("Next 3 weeks (Dec 30 – Jan 19"), line)
        XCTAssertTrue(line.contains("Wed Dec 30: 9 AM-10 AM Dentist (Home) [ev-000001]"), line)
        XCTAssertTrue(line.contains("Tue Jan 19: 6:30 PM-7:30 PM Late (Work) [ev-00000d]"), line)
        XCTAssertTrue(line.contains("Repeating: YMCA 8 AM-12 PM (Work) on Jan 5, 7, 9 [ev-00000a, ev-00000b, ev-00000c]"), line)
        XCTAssertFalse(line.contains("Jan 5: 8 AM"), "repeating events aren't listed by day too")
        XCTAssertFalse(line.contains("Today's meeting"))
        XCTAssertFalse(line.contains("Too far"))
        XCTAssertTrue(line.contains("Reminders: Sat Jan 2 9 AM Pay rent"), line)
        XCTAssertTrue(line.contains("Work shifts: Sun Jan 3 6 AM-9 AM Lifeguard"), line)
        XCTAssertEqual(line.components(separatedBy: "YMCA").count - 1, 1, "the shift that's already an event isn't repeated")
        XCTAssertTrue(line.contains("Lawn Bros jobs after this week: [job_1] Sat Jan 10 9 AM Smith Mowing $45"), line)
    }

    func testAheadSqueezesToTheLimit() throws {
        let now = at(2026, 12, 29, 10)
        var events: [AheadContext.Event] = []
        for d in 0..<20 {
            for h in [9, 13, 17] {
                events.append(event("A long meeting title number \(d)-\(h) with extra words", at(2026, 12, 30, h).addingTimeInterval(Double(d) * 86_400),
                                    id: String(format: "ev-%06x", d * 10 + h), calendar: "Calendar name"))
            }
        }
        let full = try XCTUnwrap(AheadContext.line(events: events, reminders: [], shifts: [], jobs: [], now: now, calendar: cal, limit: 100_000))
        XCTAssertTrue(full.contains("(Calendar name)"))
        let squeezed = try XCTUnwrap(AheadContext.line(events: events, reminders: [], shifts: [], jobs: [], now: now, calendar: cal, limit: 2500))
        XCTAssertLessThanOrEqual(squeezed.count, 2500)
        XCTAssertFalse(squeezed.contains("(Calendar name)"), "calendar names go first")
        XCTAssertTrue(squeezed.hasPrefix("Next 3 weeks"))
        XCTAssertNil(AheadContext.line(events: events, reminders: [], shifts: [], jobs: [], now: now, calendar: cal, limit: 50))
    }

    func testAheadEmptyAndAllDay() throws {
        let now = at(2026, 12, 29, 10)
        let empty = try XCTUnwrap(AheadContext.line(events: [], reminders: [], shifts: [], jobs: [], now: now, calendar: cal))
        XCTAssertTrue(empty.contains("nothing in the calendar"))
        let trip = AheadContext.Event(shortId: "ev-0000ff", title: "Trip", start: at(2027, 1, 2), end: at(2027, 1, 5), isAllDay: true, calendar: "")
        let line = try XCTUnwrap(AheadContext.line(events: [trip, trip], reminders: [], shifts: [], jobs: [], now: now, calendar: cal))
        XCTAssertTrue(line.contains("Sat Jan 2: all day through Jan 4 Trip [ev-0000ff]"), line)
        XCTAssertEqual(line.components(separatedBy: "Trip").count - 1, 1)
    }

    func testAheadClockAndDates() {
        XCTAssertEqual(AheadContext.clock(at(2027, 1, 1, 0), cal), "12 AM")
        XCTAssertEqual(AheadContext.clock(at(2027, 1, 1, 12, 5), cal), "12:05 PM")
        XCTAssertEqual(AheadContext.clock(at(2027, 1, 1, 18, 30), cal), "6:30 PM")
        XCTAssertEqual(AheadContext.dateList([at(2027, 1, 13), at(2027, 1, 6), at(2027, 2, 2), at(2027, 1, 8)], cal), "Jan 6, 8, 13, Feb 2")
    }

    func testAheadReminderLines() {
        let now = at(2026, 12, 29, 10)
        func r(_ title: String, _ when: Date?, done: Bool = false, status: String = "synced") -> Reminder {
            Reminder(id: UUID(), itemId: nil, areaId: nil, title: title, notes: nil, remindAt: when, repeatRule: nil, notifyMode: "app",
                     appleReminderId: nil, syncStatus: status, completedAt: done ? now : nil, sourceModifiedAt: nil, updatedAt: now)
        }
        let lines = AheadContext.reminderLines([
            r("Today", at(2026, 12, 29, 15)), r("Pay rent", at(2027, 1, 2, 9)), r("All day", at(2027, 1, 3)),
            r("Done", at(2027, 1, 4, 9), done: true), r("Deleted", at(2027, 1, 4, 9), status: "pending_delete"),
            r("No time", nil), r("Far", at(2027, 2, 1, 9)),
        ], now: now, calendar: cal)
        XCTAssertEqual(lines.map(\.text), ["9 AM Pay rent", "All day"])
    }

    func testDeviceContextCapMatchesServer() {
        XCTAssertEqual(AgentClient.maxDeviceContext, 12_000)
    }

    // MARK: Concert and package proposals

    func testNewProposalKindsDecode() throws {
        let json = """
        {"reply": "Tap Confirm to apply.", "tool_calls": [], "device_actions": [
          {"type": "concert.decide", "id": "c1", "needs_confirmation": true, "summary": "Going to Hozier on Sat, Jan 9",
           "payload": {"artist": "Hozier", "show_date": "2027-01-09", "decision": "yes"}},
          {"type": "orders.update", "id": "o1", "needs_confirmation": true, "summary": "Delete: Nike", "payload": {"match": "Nike", "action": "delete"}},
          {"type": "orders.add", "id": "o2", "needs_confirmation": true, "summary": "Track package", "payload": {"tracking_or_order": "9400111899223197428490"}}
        ]}
        """
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(json.utf8))
        let ps = ProposedAction.from(reply.deviceActions)
        XCTAssertEqual(ps.map(\.kind), [.concertDecide, .ordersUpdate, .ordersAdd])
        XCTAssertTrue(ps.allSatisfy { $0.kind.isAppAction && !$0.kind.isLawnBros && !$0.kind.isHevy })
        XCTAssertEqual(ps[0].string("show_date"), "2027-01-09")
        XCTAssertEqual(ps[1].symbol, "trash")
        XCTAssertEqual(ps[1].detail(), "Removes it from Packages")
        XCTAssertEqual(ps[2].symbol, "shippingbox")
        for k in [ProposedAction.Kind.concertDecide, .ordersUpdate, .ordersAdd] { XCTAssertFalse(ProposedAction.fallbackSummary(k).isEmpty) }
    }

    func testMatchConcert() {
        let a = Concert(artist: "Hozier", venue: "Oak Mountain", showDate: "2027-01-09")
        let b = Concert(artist: "Hozier Tribute Band", venue: "Saturn", showDate: "2027-01-09")
        let c = Concert(artist: "Noah Kahan", venue: "Legacy", showDate: "2027-01-09")
        let list = [a, b, c]
        XCTAssertEqual(AppActions.matchConcert(list, id: c.id, artist: "whatever", day: "x")?.id, c.id)
        XCTAssertEqual(AppActions.matchConcert(list, id: nil, artist: "hozier", day: "2027-01-09")?.id, a.id)   // exact name wins
        XCTAssertEqual(AppActions.matchConcert(list, id: nil, artist: "Kahan", day: "2027-01-09")?.id, c.id)
        XCTAssertNil(AppActions.matchConcert(list, id: nil, artist: "Hozier", day: "2027-01-10"))
        XCTAssertNil(AppActions.matchConcert(list, id: nil, artist: "", day: "2027-01-09"))
    }

    func testMatchPackages() {
        let now = Date()
        var shoes = TrackedOrder(id: UUID(), merchant: "Nike", items: ["Running shoes"], orderNumber: "C01234", lastUpdated: now)
        shoes.trackingNumber = "1Z 999 AA1 0123 4567 84"
        let pods = TrackedOrder(id: UUID(), merchant: "Amazon", items: ["AirPods Pro"], lastUpdated: now)
        let cable = TrackedOrder(id: UUID(), merchant: "Amazon", items: ["USB cable"], lastUpdated: now)
        var oldBox = TrackedOrder(id: UUID(), merchant: "Etsy", items: ["Mug"], lastUpdated: now)
        oldBox.archived = true
        let all = [shoes, pods, cable, oldBox]
        XCTAssertEqual(AppActions.matchPackages(all, query: "1z999aa10123456784").map(\.id), [shoes.id])   // tracking number, spaces ignored
        XCTAssertEqual(AppActions.matchPackages(all, query: "c01234").map(\.id), [shoes.id])
        XCTAssertEqual(AppActions.matchPackages(all, query: "amazon airpods").map(\.id), [pods.id])
        XCTAssertEqual(AppActions.matchPackages(all, query: "Amazon").count, 2)                              // ask which one
        XCTAssertTrue(AppActions.matchPackages(all, query: "mug").isEmpty)                                   // archived
        XCTAssertEqual(AppActions.matchPackages(all, query: "mug", archived: true).map(\.id), [oldBox.id])
        XCTAssertTrue(AppActions.matchPackages(all, query: "  ").isEmpty)
    }
}
