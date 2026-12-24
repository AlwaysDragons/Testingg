import XCTest
@testable import Forge

/// Pure Lawn Bros logic: rebook list, season profit, the 20-hour lead rule and JSON round-trips.
final class LawnBrosTests: XCTestCase {
    private func job(_ id: String, _ customer: String, phone: String = "", service: String = "Lawn Mowing", date: String,
                     status: String = "completed", price: JSONValue = .string("50"), cost: String = "", duration: Int = 60, oneTime: Bool = false) -> LBJob {
        LBJob(raw: ["id": .string(id), "customer": .string(customer), "phone": .string(phone), "service": .string(service),
                    "date": .string(date), "status": .string(status), "price": price, "cost": .string(cost),
                    "duration": .int(duration), "oneTime": .bool(oneTime)])
    }

    // MARK: Call / text links (open Phone or Messages prefilled; never sent)

    func testContactLinksArePrefilledNotSent() {
        XCTAssertEqual(LawnBrosLogic.telURL("+1 (205) 555-0142")?.absoluteString, "tel:2055550142")
        let sms = LawnBrosLogic.smsURL("205-555-0142", body: "Hi Ann, about the mowing & edging?")?.absoluteString ?? ""
        XCTAssertTrue(sms.hasPrefix("sms:2055550142&body="))
        XCTAssertFalse(sms.contains(" "))
        XCTAssertTrue(sms.contains("%26"))   // "&" in the text is encoded, so the body isn't cut off
        XCTAssertEqual(LawnBrosLogic.smsURL("2055550142")?.absoluteString, "sms:2055550142")
        XCTAssertEqual(LawnBrosLogic.digits("no phone"), "")
    }

    // MARK: Rebook list

    func testRebookListSkipsOneTimeCustomers() {
        let jobs = [
            job("1", "Christie", phone: "205-555-0101", date: "2026-09-01"),
            job("2", "Christie", phone: "(205) 555-0101", date: "2026-10-01"),
            job("3", "Pat One-Time", service: "Leaf Removal", date: "2026-10-05", oneTime: true),
            job("4", "Linda Moore", date: "2026-12-01"),
        ]
        let customers = LawnBrosLogic.customers(jobs, today: "2026-12-24")
        XCTAssertEqual(customers.count, 3, "same phone digits = one customer")
        let rebook = LawnBrosLogic.rebookList(customers).map(\.name)
        XCTAssertEqual(Set(rebook), ["Christie", "Linda Moore"])
        XCTAssertFalse(rebook.contains("Pat One-Time"))
        // Christie: recurring, last visit 30+ days ago, nothing booked → due, listed first.
        XCTAssertEqual(rebook.first, "Christie")
        XCTAssertTrue(customers.first { $0.name == "Christie" }!.due)
        XCTAssertFalse(customers.first { $0.name == "Linda Moore" }!.due, "last visit under 30 days ago")
    }

    func testLatestFinishedJobDecidesOneTime() {
        let jobs = [job("1", "Kathy", date: "2026-06-01", oneTime: true), job("2", "Kathy", date: "2026-07-01", oneTime: false)]
        let c = LawnBrosLogic.customers(jobs, today: "2026-12-24")
        XCTAssertEqual(LawnBrosLogic.rebookList(c).map(\.name), ["Kathy"])
    }

    func testBookedCustomerIsNotDue() {
        let jobs = [job("1", "Aaron", date: "2026-08-01"), job("2", "Aaron", date: "2026-12-30", status: "scheduled")]
        let c = LawnBrosLogic.customers(jobs, today: "2026-12-24").first!
        XCTAssertEqual(c.next, "2026-12-30")
        XCTAssertFalse(c.due)
    }

    // MARK: Season profit

    func testSeasonProfit() {
        let jobs = [
            job("1", "A", date: "2026-05-02", price: .string("$1,200"), cost: "200", duration: 120),
            job("2", "B", date: "2026-05-20", price: .int(300), cost: "$50"),
            job("3", "C", date: "2026-06-01", status: "cancelled", price: .string("999")),
            job("4", "D", date: "2027-01-10", status: "scheduled", price: .string("80")),
            job("5", "E", date: "2026-12-30", status: "scheduled", price: .number(75.5)),
            job("6", "F", date: "2025-04-01", price: .string("400")),
        ]
        let s = LawnBrosLogic.season("2026", jobs: jobs, today: "2026-12-24")
        XCTAssertEqual(s.earned, 1500)
        XCTAssertEqual(s.costs, 250)
        XCTAssertEqual(s.profit, 1250)
        XCTAssertEqual(s.done, 2)
        XCTAssertEqual(s.booked, 75.5, "cancelled and other seasons left out")
        XCTAssertEqual(s.ahead, 1)
        XCTAssertEqual(s.hours, 3)
        XCTAssertEqual(s.perHour, 500)
        XCTAssertEqual(s.months[4].earned, 1500)
        XCTAssertEqual(LawnBrosLogic.season("2025", jobs: jobs, today: "2026-12-24").earned, 400)
        XCTAssertEqual(LawnBrosLogic.season("2027", jobs: jobs, today: "2026-12-24").booked, 80)
    }

    func testAmountParsing() {
        XCTAssertEqual(LawnBrosLogic.amount("$1,200.50"), 1200.5)
        XCTAssertEqual(LawnBrosLogic.amount(""), 0)
        XCTAssertEqual(LawnBrosLogic.amount("abc"), 0)
    }

    // MARK: Lead age (20 hours)

    private func lead(scraped: String, status: String = "", postId: String = "p1") -> LBNextdoorLead {
        LBNextdoorLead(json: ["scraped": .string(scraped), "postId": .string(postId), "author": .string("Sam Neighbor"), "status": .string(status)])
    }

    func testLeadNeedsNudgeAfter20Hours() {
        let now = ISO8601DateFormatter().date(from: "2026-12-24T12:00:00Z")!
        XCTAssertFalse(LawnBrosLogic.needsNudge(lead(scraped: "2026-12-23T17:00:00Z"), localDone: [], now: now), "19 hours")
        XCTAssertTrue(LawnBrosLogic.needsNudge(lead(scraped: "2026-12-23T15:00:00Z"), localDone: [], now: now), "21 hours")
        XCTAssertFalse(LawnBrosLogic.needsNudge(lead(scraped: "2026-12-23T15:00:00Z", status: "replied"), localDone: [], now: now))
        XCTAssertFalse(LawnBrosLogic.needsNudge(lead(scraped: "2026-12-23T15:00:00Z"), localDone: ["p1"], now: now))
        XCTAssertEqual(LawnBrosLogic.nudgeTime(lead(scraped: "2026-12-23T15:00:00Z")), ISO8601DateFormatter().date(from: "2026-12-24T11:00:00Z"))
    }

    func testAppsScriptDateStringParses() {
        let d = LawnBrosLogic.parseTime("Fri Nov 20 2026 09:12:33 GMT-0600 (Central Standard Time)")
        XCTAssertEqual(d, ISO8601DateFormatter().date(from: "2026-11-20T15:12:33Z"))
        XCTAssertNotNil(LawnBrosLogic.parseTime("2026-11-20T15:12:33.000Z"))
        XCTAssertNotNil(LawnBrosLogic.parseTime("2026-11-20 09:12"))
    }

    // MARK: JSON round-trip keeps unknown fields

    func testJobRoundTripKeepsUnknownFields() throws {
        let json = #"{"id":"job_1","customer":"Riverchase","price":65,"status":"scheduled","photos":["a.jpg"],"gateCode":"1234","meta":{"x":1.5}}"#
        var j = try JSONDecoder().decode(LBJob.self, from: Data(json.utf8))
        XCTAssertEqual(j.price, 65)
        j.status = "completed"
        let back = try JSONDecoder().decode([String: JSONValue].self, from: try JSONEncoder().encode(j))
        XCTAssertEqual(back["gateCode"], .string("1234"))
        XCTAssertEqual(back["photos"], .array([.string("a.jpg")]))
        XCTAssertEqual(back["meta"]?["x"], .number(1.5))
        XCTAssertEqual(back["price"], .int(65), "untouched fields keep their JSON type")
        XCTAssertEqual(back["status"], .string("completed"))
    }

    func testAdminDataKeepsOtherKeysAndSaveMergesJob() throws {
        let json = #"{"jobs":[{"id":"a","customer":"Lanier","extra":true}],"availability":{"2026-12-24":{"raoul":"busy"}},"reviews":[{"id":"r"}],"importedEvents":[]}"#
        let d = try JSONDecoder().decode(LBAdminData.self, from: Data(json.utf8))
        XCTAssertEqual(d.reviewsCount, 1)
        var edit = d.jobs[0]
        edit.notes = "Back gate"
        let merged = LBOp.apply(.upsertJob(edit), to: d.rawJobs)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0]["extra"], .bool(true))
        XCTAssertEqual(merged[0]["notes"], .string("Back gate"))
        let back = try JSONDecoder().decode([String: JSONValue].self, from: try JSONEncoder().encode(d))
        XCTAssertNotNil(back["availability"]?["2026-12-24"])
    }

    func testOpsRoundTrip() throws {
        let ops: [LBOp] = [.upsertJob(job("1", "A", date: "2026-12-24")), .leadStatus(postId: "9", status: "replied"), .markDone(["1"])]
        let back = try JSONDecoder().decode([LBOp].self, from: try JSONEncoder().encode(ops))
        XCTAssertEqual(back, ops)
        let done = LBOp.apply(.markDone(["1"]), to: [.object(job("1", "A", date: "2026-12-01", status: "scheduled").raw)])
        XCTAssertEqual(done[0]["status"], .string("completed"))
    }

    // MARK: Drafts and search

    func testDraftUsesScraperDraftOrBuildsOne() {
        var l = LBNextdoorLead(json: ["author": .string("jane doe"), "services": .string("Gutter Cleaning"), "content": .string("How much for gutters?")])
        let d = LawnBrosLogic.draft(for: l)
        XCTAssertTrue(d.hasPrefix("Hey Jane!"))
        XCTAssertTrue(d.contains("free quote, no obligation"))
        XCTAssertTrue(d.contains(LBConst.phone))
        l.draft = "Custom reply"
        XCTAssertEqual(LawnBrosLogic.draft(for: l), "Custom reply")
    }

    func testSearchCoversJobsCustomersAndLeads() {
        let jobs = [job("1", "Samuel Chelsea", date: "2026-12-01")]
        let customers = LawnBrosLogic.customers(jobs, today: "2026-12-24")
        let leads = [LBNextdoorLead(json: ["author": .string("Chelsea Park"), "postId": .string("5")])]
        let hits = LawnBrosLogic.search("chelsea", jobs: jobs, customers: customers, leads: leads, quotes: [])
        XCTAssertEqual(Set(hits.map(\.kind)), ["job", "customer", "lead"])
    }

    // MARK: Today timeline

    func testTimedJobsBecomeLawnBrosEvents() {
        var timed = job("t1", "Smith", date: "2026-12-24", status: "scheduled", duration: 90)
        timed.time = "14:30"
        var untimed = job("t2", "Jones", date: "2026-12-24", status: "scheduled")
        untimed.time = ""
        var cancelled = job("t3", "Gone", date: "2026-12-24", status: "cancelled")
        cancelled.time = "10:00"
        var tomorrow = job("t4", "Later", date: "2026-12-25", status: "scheduled")
        tomorrow.time = "09:00"
        let events = LawnBrosLogic.calEvents([timed, untimed, cancelled, tomorrow], day: "2026-12-24", colorHex: "#34C3A0")
        XCTAssertEqual(events.map(\.id), ["lawnbros:t1"], "only today's timed, active jobs")
        let e = events[0]
        XCTAssertEqual(e.title, "Smith")
        XCTAssertTrue(e.calendarTitle.hasPrefix("Lawn Bros"))
        XCTAssertEqual(e.end.timeIntervalSince(e.start), 90 * 60)
        XCTAssertFalse(e.isAllDay)
        XCTAssertEqual(LawnBrosLogic.jobId(fromEventId: e.id), "t1")
        XCTAssertNil(LawnBrosLogic.jobId(fromEventId: "ABC-123"), "ordinary calendar events aren't jobs")
        // In the timeline it sorts by time like any event.
        let entries = Timeline.build(events: events, items: [], reminders: [], day: e.start)
        XCTAssertEqual(entries.first?.id, "e:lawnbros:t1")
    }

    // MARK: Day strip

    func testDayStripCountsActiveJobsForFourteenDays() {
        let jobs = [job("1", "A", date: "2026-12-24", status: "scheduled"), job("2", "B", date: "2026-12-24", status: "cancelled"),
                    job("3", "C", date: "2027-01-06", status: "scheduled"), job("4", "D", date: "2027-01-07", status: "scheduled")]
        let strip = LawnBrosLogic.dayStrip(jobs, today: "2026-12-24")
        XCTAssertEqual(strip.count, 14)
        XCTAssertEqual(strip.first?.day, "2026-12-24")
        XCTAssertEqual(strip.first?.jobs, 1, "cancelled jobs don't count")
        XCTAssertEqual(strip.last?.day, "2027-01-06")
        XCTAssertEqual(strip.last?.jobs, 1)
        XCTAssertEqual(LawnBrosLogic.allJobs(on: "2026-12-24", jobs).count, 2, "the day view lists cancelled jobs too")
    }

    // MARK: Money goal

    func testGoalProgress() {
        XCTAssertNil(LawnBrosLogic.goalProgress(earned: 500, booked: 100, goal: 0), "no goal is never invented")
        let p = LawnBrosLogic.goalProgress(earned: 2500, booked: 1000, goal: 10000)
        XCTAssertEqual(p?.earned, 0.25)
        XCTAssertEqual(p?.booked, 0.1)
        XCTAssertEqual(p?.percent, 35)
        let over = LawnBrosLogic.goalProgress(earned: 9000, booked: 3000, goal: 10000)
        XCTAssertEqual(over?.earned, 0.9)
        XCTAssertEqual(over!.booked, 0.1, accuracy: 1e-9, "the bar never passes full")
        XCTAssertEqual(over?.percent, 120)
    }

    // MARK: Reviews

    func testReviewSaveMergesAndKeepsUnknownFields() throws {
        let stored: [JSONValue] = [.object(["id": .string("rev_1"), "name": .string("Ann"), "text": .string("Great"), "rating": .int(4), "photo": .string("x.jpg")])]
        var edit = LBReview(raw: ["id": .string("rev_1"), "name": .string("Ann B"), "text": .string("Great work")])
        edit.rating = 5
        let saved = LBOp.applyReviews(.saveReview(edit), to: stored)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0]["name"], .string("Ann B"))
        XCTAssertEqual(saved[0]["rating"], .int(5))
        XCTAssertEqual(saved[0]["photo"], .string("x.jpg"), "fields this app doesn't show stay")
        let added = LBOp.applyReviews(.saveReview(LBReview.new(stamp: 7)), to: saved)
        XCTAssertEqual(added.count, 2)
        XCTAssertEqual(added[1]["id"], .string("rev_7"))
        XCTAssertEqual(LBOp.applyReviews(.deleteReview("rev_1"), to: added).count, 1)

        var data = LBAdminData(raw: ["jobs": .array([]), "reviews": .array(stored), "importedEvents": .array([.string("keep")])])
        data = LBOp.applyState(.deleteReview("rev_1"), to: data)
        XCTAssertTrue(data.reviews.isEmpty)
        XCTAssertEqual(data.raw["importedEvents"], .array([.string("keep")]))

        let op = LBOp.saveReview(edit)
        XCTAssertEqual(try JSONDecoder().decode(LBOp.self, from: try JSONEncoder().encode(op)), op)
    }

    func testReviewRatingAndAverage() {
        XCTAssertEqual(LBReview(raw: ["rating": .string("4")]).rating, 4)
        XCTAssertEqual(LBReview(raw: [:]).rating, 5, "missing reads as 5, like the web admin")
        XCTAssertNil(LawnBrosLogic.reviewAverage([]))
        XCTAssertEqual(LawnBrosLogic.reviewAverage([LBReview(raw: ["rating": .int(5)]), LBReview(raw: ["rating": .int(4)])]), 4.5)
    }

    func testReviewAskListNeedsPhoneAndFinishedJob() {
        let jobs = [job("1", "Has Phone", phone: "2055550101", date: "2026-11-01"),
                    job("2", "No Phone", date: "2026-12-01"),
                    job("3", "Booked Only", phone: "2055550102", date: "2027-01-05", status: "scheduled"),
                    job("4", "Recent", phone: "2055550103", date: "2026-12-20")]
        let list = LawnBrosLogic.reviewAskList(LawnBrosLogic.customers(jobs, today: "2026-12-24")).map(\.name)
        XCTAssertEqual(list, ["Recent", "Has Phone"])
    }

    // MARK: Availability

    func testAvailabilityCyclesAndKeepsOthers() {
        XCTAssertEqual(LBAvail.next(after: ""), "available")
        XCTAssertEqual(LBAvail.next(after: "available"), "maybe")
        XCTAssertEqual(LBAvail.next(after: "busy"), "off")
        XCTAssertEqual(LBAvail.next(after: "off"), "", "off clears it")

        var data = LBAdminData(raw: ["availability": .object(["2026-12-26": .object(["braden": .string("busy")])])])
        data = LBOp.applyState(.setAvailability(date: "2026-12-26", member: "raoul", value: "available"), to: data)
        XCTAssertEqual(data.availability(on: "2026-12-26", member: "raoul"), "available")
        XCTAssertEqual(data.availability(on: "2026-12-26", member: "braden"), "busy", "other crew stay")
        data = LBOp.applyState(.setAvailability(date: "2026-12-26", member: "raoul", value: ""), to: data)
        XCTAssertEqual(data.availability(on: "2026-12-26", member: "raoul"), "")
        data = LBOp.applyState(.setAvailability(date: "2026-12-26", member: "braden", value: ""), to: data)
        XCTAssertNil(data.raw["availability"]?["2026-12-26"], "an empty day is removed")
        XCTAssertFalse(LBOp.setAvailability(date: "d", member: "m", value: "busy").isJobChange)
        XCTAssertTrue(LBOp.setAvailability(date: "d", member: "m", value: "busy").isStateChange)
    }

    // MARK: Offline lead queue

    func testLeadOpsRemapToTheServerId() throws {
        let ops: [LBOp] = [.addQuote(localId: "local_1", fields: ["name": .string("Kim")]),
                           .quoteUpdate(id: "local_1", fields: ["status": .string("quoted")]),
                           .deleteQuote("local_1"), .deleteQuote("q_other"), .deleteNextdoor(postId: "77")]
        XCTAssertEqual(try JSONDecoder().decode([LBOp].self, from: try JSONEncoder().encode(ops)), ops)
        XCTAssertTrue(ops.allSatisfy { !$0.isStateChange }, "lead changes never touch the admin state")
        let remapped = ops.map { $0.remappingQuote(from: "local_1", to: "q_9") }
        XCTAssertEqual(remapped[1], .quoteUpdate(id: "q_9", fields: ["status": .string("quoted")]))
        XCTAssertEqual(remapped[2], .deleteQuote("q_9"))
        XCTAssertEqual(remapped[3], .deleteQuote("q_other"))
        XCTAssertEqual(ops.map(\.quoteId), ["local_1", "local_1", "local_1", "q_other", nil])

        let shown = LawnBrosStore.localQuote("local_1", ["name": .string("Kim"), "services": .string("Mowing")])
        XCTAssertEqual(shown.id, "local_1")
        XCTAssertEqual(shown.status, "new")
        XCTAssertEqual(shown.name, "Kim")
        XCTAssertNotNil(LawnBrosLogic.parseTime(shown.timestamp))
    }

    // MARK: Notifications

    func testNotificationTargets() {
        XCTAssertEqual(LawnBrosLogic.notificationTarget("lawnbros.nudge.12345", singleNewLead: nil), .lead("12345"))
        XCTAssertEqual(LawnBrosLogic.notificationTarget("lawnbros.new", singleNewLead: "abc"), .lead("abc"))
        XCTAssertEqual(LawnBrosLogic.notificationTarget("lawnbros.new", singleNewLead: nil), .leads)
        XCTAssertNil(LawnBrosLogic.notificationTarget("checkin.morning", singleNewLead: "abc"))
    }

    // MARK: Assistant context line

    func testAssistantContextListsJobsLeadsAndSeason() {
        let now = ISO8601DateFormatter().date(from: "2026-12-24T12:00:00Z")!
        let today = LawnBrosLogic.day(now), tomorrow = LawnBrosLogic.addDays(today, 1)
        var t = job("t", "Linda Moore", service: "Leaf Removal", date: today, status: "scheduled", price: .string("85"))
        t.time = "09:30"
        let jobs = [t,
                    job("m", "Christie", date: tomorrow, status: "scheduled", price: .string("")),
                    job("x", "Gone", date: today, status: "cancelled"),
                    job("d", "Pat", date: String(today.prefix(4)) + "-01-15", price: .string("50"))]
        let leads = [lead(scraped: "2026-12-24T10:00:00Z", postId: "a"), lead(scraped: "2026-12-22T12:00:00Z", postId: "b")]
        let s = LawnBrosContext.text(jobs: jobs, openLeads: leads, now: now)
        XCTAssertTrue(s.contains("jobs today: 9:30 AM Linda Moore Leaf Removal $85"), s)
        XCTAssertTrue(s.contains("tomorrow: Christie Lawn Mowing"), s)
        XCTAssertFalse(s.contains("Gone"), "cancelled jobs are left out")
        XCTAssertTrue(s.contains("leads waiting for a reply: 2 (oldest: Sam Neighbor 48h, Sam Neighbor 2h)"), s)
        XCTAssertTrue(s.contains("earned so far: $50 from 1 completed jobs"), s)
        XCTAssertLessThanOrEqual(LawnBrosContext.text(jobs: Array(repeating: t, count: 40), openLeads: leads, now: now).count, 600)
        XCTAssertTrue(LawnBrosContext.text(jobs: [], openLeads: [], now: now).contains("jobs today: none, tomorrow: none, leads waiting for a reply: 0"))
    }
}
