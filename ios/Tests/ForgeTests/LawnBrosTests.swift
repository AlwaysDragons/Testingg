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
}
