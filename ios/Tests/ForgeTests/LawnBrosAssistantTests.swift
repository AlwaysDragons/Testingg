import XCTest
@testable import Forge

/// The assistant and Lawn Bros: the device-context block (website leads, Nextdoor leads, jobs with ids, customers,
/// money; tests left out; nothing while locked) and decoding / applying the `lawnbros.*` proposals.
final class LawnBrosAssistantTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-24T18:00:00Z")!
    private var today: String { LawnBrosLogic.day(now) }

    private func quote(_ id: String, _ name: String, services: String, address: String = "", status: String = "new", daysAgo: Double = 1) -> LBQuote {
        LBQuote(json: ["id": .string(id), "name": .string(name), "services": .string(services), "address": .string(address),
                       "status": .string(status), "timestamp": .string(ISO8601DateFormatter().string(from: now.addingTimeInterval(-daysAgo * 86_400)))])
    }

    private func lead(_ id: String, _ author: String, status: String = "", hoursAgo: Double = 5) -> LBNextdoorLead {
        LBNextdoorLead(json: ["postId": .string(id), "author": .string(author), "status": .string(status), "services": .string("Leaf Removal, Mowing"),
                              "scraped": .string(ISO8601DateFormatter().string(from: now.addingTimeInterval(-hoursAgo * 3600)))])
    }

    private func job(_ id: String, _ customer: String, date: String, time: String = "", status: String = "scheduled", price: String = "") -> LBJob {
        LBJob(raw: ["id": .string(id), "customer": .string(customer), "service": .string("Leaf Removal"), "date": .string(date),
                    "time": .string(time), "status": .string(status), "price": .string(price), "duration": .int(60)])
    }

    // MARK: Context block

    /// The bug: "what are my current website quotes" got "no open leads" while the Website tab showed two.
    func testBlockListsWebsiteQuotesAndLeavesOutTests() {
        let quotes = [quote("q1", "Daniel Lowe", services: "Gutter Cleaning", address: "123 Oak St, Hoover, AL", daysAgo: 3),
                      quote("q2", "Andrew Patterson", services: "Monthly Total Care", daysAgo: 1),
                      quote("q3", "TEST - Claude booking check", services: "Mowing"),
                      quote("q4", "Booked Person", services: "Mulch", status: "booked")]
        let s = LawnBrosContext.block(jobs: [], quotes: quotes, leads: [], testIds: [LBLeadLogic.id(quote: quotes[2])], now: now)
        XCTAssertTrue(s.contains("Website leads (website quotes): 2 open, 2 new, 1 booked, 0 lost"), s)
        XCTAssertTrue(s.contains("[q:q1] Daniel Lowe - Gutter Cleaning - 123 Oak St - new 3d"), s)
        XCTAssertTrue(s.contains("[q:q2] Andrew Patterson - Monthly Total Care - new 24h"), s)
        XCTAssertFalse(s.contains("TEST"), "test leads are left out")
        XCTAssertFalse(s.contains("Booked Person"), "only open leads are listed")
        XCTAssertTrue(s.contains("Nextdoor leads: 0 open, 0 waiting for a reply"), s)
        XCTAssertFalse(s.contains("read-only"))
    }

    func testBlockListsNextdoorLeadsWithKeysAndStages() {
        let leads = [lead("7429113", "Sam Neighbor", hoursAgo: 30), lead("88", "Pat", status: "replied"),
                     lead("99", "Test Account"), lead("77", "Gone", status: "not_fit"), lead("66", "Old", hoursAgo: 24 * 30)]
        let s = LawnBrosContext.block(jobs: [], quotes: [], leads: leads, testIds: [LBLeadLogic.id(lead: leads[2])], now: now)
        XCTAssertTrue(s.contains("Nextdoor leads: 2 open, 1 waiting for a reply: [nd:7429113] Sam Neighbor - Leaf Removal - new 30h; [nd:88] Pat - Leaf Removal - contacted"), s)
        XCTAssertFalse(s.contains("Test Account"))
        XCTAssertFalse(s.contains("Gone"))
        XCTAssertFalse(s.contains("Old"), "leads older than 21 days are left out")
        // Quoted on this phone reads as quoted.
        let q = LawnBrosContext.block(jobs: [], quotes: [], leads: [leads[1]], quoted: ["88"], now: now)
        XCTAssertTrue(q.contains("[nd:88] Pat - Leaf Removal - quoted"), q)
    }

    func testBlockListsJobsWithIdsMoneyAndCustomers() {
        let jobs = [job("job_1", "Linda Moore", date: today, time: "09:30", price: "85"),
                    job("job_2", "Christie", date: LawnBrosLogic.addDays(today, 1)),
                    job("job_3", "Pat", date: LawnBrosLogic.addDays(today, 3), time: "14:00"),
                    job("job_4", "Gone", date: today, status: "cancelled"),
                    job("job_5", "Late", date: LawnBrosLogic.addDays(today, -2)),
                    job("job_6", "Linda Moore", date: LawnBrosLogic.addDays(today, -3), status: "completed", price: "50")]
        let reviews = [LBReview(raw: ["id": .string("rev_1"), "name": .string("Pat"), "rating": .int(5), "text": .string("Great")])]
        let s = LawnBrosContext.block(jobs: jobs, quotes: [], leads: [], reviews: reviews, goal: 500, now: now)
        XCTAssertTrue(s.contains("Jobs today: [job_1] 9:30 AM Linda Moore Leaf Removal $85"), s)
        XCTAssertTrue(s.contains("today so far: 0 of 1 done · $0 of $85; up next [job_1] Linda Moore ("), s)   // the Up next card's numbers
        XCTAssertTrue(s.contains("tomorrow: [job_2] Christie Leaf Removal"), s)
        XCTAssertTrue(s.contains("later this week: [job_3] " + LawnBrosContext.shortDay(LawnBrosLogic.addDays(today, 3)) + " 2 PM Pat"), s)
        XCTAssertFalse(s.contains("Gone"), "cancelled jobs are left out")
        XCTAssertTrue(s.contains("past jobs not marked done: 1: [job_5]"), s)
        XCTAssertTrue(s.contains("this month earned $50"), s)
        XCTAssertTrue(s.contains("season \(today.prefix(4)) earned $50 from 1 completed jobs"), s)
        XCTAssertTrue(s.contains("goal $500"), s)
        XCTAssertTrue(s.contains("Customers (4): Linda Moore; Christie"), s)
        XCTAssertTrue(s.contains("[rev_1] Pat 5/5"), s)
    }

    func testBlockStaysUnderItsLimitAndLeadsComeFirst() {
        let quotes = (0..<40).map { quote("q\($0)", "Customer \($0)", services: "Gutter Cleaning and full yard cleanup", address: "\($0) Long Street Name") }
        let jobs = (0..<40).map { job("job_\($0)", "Customer \($0)", date: today, time: "09:00", price: "45") }
        let s = LawnBrosContext.block(jobs: jobs, quotes: quotes, leads: [], now: now, limit: 1200)
        XCTAssertLessThanOrEqual(s.count, 1200)
        XCTAssertTrue(s.contains("Website leads (website quotes): 40 open"), s)
        XCTAssertTrue(s.contains("more)"), "long lists say how many were left out")
        XCTAssertLessThan(s.range(of: "Website leads")!.lowerBound, s.range(of: "Jobs today")!.lowerBound)
    }

    @MainActor
    func testNothingWhileLockedOrSignedOut() {
        let lawn = Area(id: UUID(), name: "Lawn Bros", icon: nil, color: nil, kind: "custom", config: .emptyObject,
                        sortOrder: 0, pinned: true, hidden: false, createdAt: now, updatedAt: now)
        XCTAssertNil(LawnBrosContext.line(areas: [lawn], isOpen: { _ in false }))
        if !LawnBrosStore.shared.isSignedIn { XCTAssertNil(LawnBrosContext.line(areas: [lawn])) }
    }

    // MARK: Proposals

    private let snakeDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    func testLawnBrosActionsDecode() throws {
        let json = """
        {"reply": "Proposed. Tap Confirm to apply.", "tool_calls": [],
         "device_actions": [
           {"type": "lawnbros.quote.update", "id": "l1", "needs_confirmation": true, "summary": "Move Lawn Bros lead \\"Daniel Lowe\\" to Contacted",
            "payload": {"quote_id": "q:1766600000000", "stage": "contacted", "add_note": "Called, left a voicemail"}},
           {"type": "lawnbros.draft_message", "id": "l2", "needs_confirmation": true, "summary": "Open a text",
            "payload": {"channel": "text", "body": "Hi Daniel, Raoul with Lawn Bros.", "quote_id": "q:1766600000000"}},
           {"type": "lawnbros.job.upsert", "id": "l3", "needs_confirmation": true, "summary": "",
            "payload": {"customer": "Linda Moore", "date": "2026-12-27", "price": 85, "duration_minutes": 90, "assigned": ["raoul"]}},
           {"type": "lawnbros.job.upsert", "id": "l4", "summary": "no confirmation flag", "payload": {}}
         ]}
        """
        let reply = try snakeDecoder.decode(AgentClient.Reply.self, from: Data(json.utf8))
        let p = ProposedAction.from(reply.deviceActions)
        XCTAssertEqual(p.map(\.id), ["l1", "l2", "l3"], "actions without needs_confirmation never run")
        XCTAssertEqual(p.map(\.kind), [.lbQuoteUpdate, .lbDraftMessage, .lbJobUpsert])
        XCTAssertTrue(p.allSatisfy { $0.kind.isLawnBros && !$0.kind.isHevy })
        XCTAssertEqual(p[0].string("quote_id"), "q:1766600000000")
        XCTAssertEqual(p[0].detail(), "Called, left a voicemail")
        XCTAssertEqual(p[1].detail(), "Hi Daniel, Raoul with Lawn Bros.", "the card shows the words before Messages opens")
        XCTAssertEqual(p[1].symbol, "square.and.pencil")
        XCTAssertEqual(p[2].summary, "Save a Lawn Bros job", "empty summary falls back")
        XCTAssertEqual(p[2].string("duration_minutes"), nil)
        XCTAssertEqual(p[2].payload["duration_minutes"]?.int, 90, "snake_case keys survive the decoder")
    }

    func testEveryServerActionTypeIsKnown() {
        let server = ["lawnbros.job.upsert", "lawnbros.job.status", "lawnbros.job.delete", "lawnbros.job.repeat", "lawnbros.jobs.mark_past_done",
                      "lawnbros.quote.add", "lawnbros.quote.update", "lawnbros.quote.delete", "lawnbros.lead.stage", "lawnbros.lead.delete",
                      "lawnbros.lead.test", "lawnbros.customer.one_time", "lawnbros.review.upsert", "lawnbros.review.delete", "lawnbros.goal.set",
                      "lawnbros.draft_message"]
        XCTAssertEqual(Set(ProposedAction.Kind.allCases.filter(\.isLawnBros).map(\.rawValue)), Set(server))
        for k in ProposedAction.Kind.allCases { XCTAssertFalse(ProposedAction.fallbackSummary(k).isEmpty, k.rawValue) }
    }

    @MainActor
    func testJobFieldsAreCopiedOnlyWhenSent() {
        var j = LBJob.new(customer: "Linda Moore", service: "Lawn Mowing", date: today, notes: "gate code 1234", assigned: ["raoul"])
        let p = ProposedAction(id: "1", kind: .lbJobUpsert, summary: "Move", payload: [
            "job_id": .string(j.id), "date": .string("2026-12-29"), "time": .string("14:30"), "price": .number(42.5),
            "notes": .string(""), "assigned": .array([.string("braden"), .string("ryder")]),
        ])
        LawnBrosActions.fill(&j, p)
        XCTAssertEqual(j.date, "2026-12-29")
        XCTAssertEqual(j.time, "14:30")
        XCTAssertEqual(j.priceText, "42.50")
        XCTAssertEqual(j.notes, "", "an empty string clears notes")
        XCTAssertEqual(j.assigned, ["braden", "ryder"])
        XCTAssertEqual(j.customer, "Linda Moore", "fields not sent stay")
        XCTAssertEqual(j.service, "Lawn Mowing")
        XCTAssertEqual(LawnBrosActions.amountText(85), "85")
    }
}
