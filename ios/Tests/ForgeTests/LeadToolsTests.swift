import XCTest
@testable import Forge

/// Test-lead flag, lead stages and priority sort, and junk detection.
final class LeadToolsTests: XCTestCase {
    private func quote(_ id: String, _ name: String, status: String = "new", phone: String = "", timestamp: String = "", services: String = "Mowing") -> LBQuote {
        LBQuote(json: ["id": .string(id), "name": .string(name), "status": .string(status), "phone": .string(phone),
                       "timestamp": .string(timestamp), "services": .string(services)])
    }

    private func lead(_ id: String, _ author: String, status: String = "", phone: String = "", scraped: String = "", content: String = "") -> LBNextdoorLead {
        LBNextdoorLead(json: ["postId": .string(id), "author": .string(author), "status": .string(status), "phone": .string(phone),
                              "scraped": .string(scraped), "content": .string(content)])
    }

    // MARK: Test flag

    func testLooksLikeTest() {
        XCTAssertTrue(LBLeadLogic.looksLikeTest(quote("1", "TEST - Claude booking check")))
        XCTAssertTrue(LBLeadLogic.looksLikeTest(["testing the form"]))
        XCTAssertFalse(LBLeadLogic.looksLikeTest(quote("2", "Christie Testerman")), "a name containing 'test' isn't a test")
        XCTAssertFalse(LBLeadLogic.looksLikeTest(["contest winner", "latest post"]))
    }

    func testTestLeadsAreLeftOutOfCounts() {
        let quotes = [quote("1", "TEST - Claude booking check"), quote("2", "Linda Moore")]
        let leads = [lead("10", "Pat"), lead("11", "Test Account")]
        let ids: Set<String> = [LBLeadLogic.id(quote: quotes[0]), LBLeadLogic.id(lead: leads[1])]
        XCTAssertEqual(LBLeadLogic.withoutTests(quotes, testIds: ids).map(\.name), ["Linda Moore"])
        XCTAssertEqual(LBLeadLogic.withoutTests(leads, testIds: ids).map(\.author), ["Pat"])
        // Website and Nextdoor ids never collide even with the same raw id.
        XCTAssertNotEqual(LBLeadLogic.id(quote: quote("10", "x")), LBLeadLogic.id(lead: lead("10", "x")))
    }

    func testAssistantContextSkipsTestLeads() {
        let now = Date()
        let leads = [lead("10", "TEST - Claude booking check"), lead("11", "Pat")]
        let s = LawnBrosContext.text(jobs: [], openLeads: leads, testIds: [LBLeadLogic.id(lead: leads[0])], now: now)
        XCTAssertTrue(s.contains("leads waiting for a reply: 1"))
        XCTAssertFalse(s.contains("TEST"))
    }

    @MainActor
    func testLocalFlagsPersistAndSuggest() {
        let suite = "LeadToolsTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let q = quote("1", "TEST - Claude booking check")
        let real = quote("2", "Linda Moore")
        let flags = LBLocalLeads(defaults: d)
        XCTAssertEqual(flags.suggestions(quotes: [q, real], leads: []).quotes.map(\.id), ["1"])
        flags.setTest(LBLeadLogic.id(quote: q), true)
        XCTAssertTrue(LBLocalLeads(defaults: d).isTest(q), "saved on device")
        XCTAssertTrue(flags.suggestions(quotes: [q, real], leads: []).quotes.isEmpty, "already marked")
        flags.setTest(LBLeadLogic.id(quote: q), false)
        XCTAssertTrue(flags.suggestions(quotes: [q, real], leads: []).quotes.isEmpty, "waved off stays hidden")
    }

    // MARK: Stages

    func testStagesMapToBackendStatuses() {
        XCTAssertEqual(LBLeadLogic.stage(quote("1", "a", status: "booked")), .won)
        XCTAssertEqual(LBLeadLogic.stage(quote("1", "a", status: "dead")), .lost)
        XCTAssertEqual(LBLeadLogic.quoteStatus(for: .won), "booked")
        XCTAssertEqual(LBLeadLogic.quoteStatus(for: .lost), "dead")
        let l = lead("1", "a", status: "replied")
        XCTAssertEqual(LBLeadLogic.stage(l, localDone: [], quotedLocally: false), .contacted)
        XCTAssertEqual(LBLeadLogic.stage(l, localDone: [], quotedLocally: true), .quoted)
        XCTAssertEqual(LBLeadLogic.stage(lead("2", "b", status: "not_fit"), localDone: [], quotedLocally: false), .lost)
        XCTAssertEqual(LBLeadLogic.nextdoorStatus(for: .quoted), "replied")
        XCTAssertEqual(LBLeadLogic.nextdoorStatus(for: .new), "")
    }

    // MARK: Priority

    func testLeadPrioritySort() {
        let now = ISO8601DateFormatter().date(from: "2026-12-24T12:00:00Z")!
        let old = "2026-12-23T12:00:00Z"     // 24 h ago
        let fresh = "2026-12-24T11:00:00Z"   // 1 h ago
        let quotes = [
            quote("won", "Won", status: "booked", timestamp: old),
            quote("fresh", "Fresh", timestamp: fresh),
            quote("test", "TEST - Claude booking check", timestamp: old),
            quote("quoted", "Quoted", status: "quoted", timestamp: old),
            quote("old", "Old", timestamp: old),
            quote("phone", "Phone", phone: "205-555-0101", timestamp: fresh),
        ]
        let testIds: Set<String> = [LBLeadLogic.id(quote: quotes[2])]
        let order = LBLeadLogic.sorted(quotes, testIds: testIds, now: now).map(\.id)
        // New first (longest wait first, then phone beats no phone), then quoted, then won, test last.
        XCTAssertEqual(order, ["old", "phone", "fresh", "quoted", "won", "test"])
    }

    func testPrioritySortIsStableForTies() {
        let quotes = [quote("a", "A"), quote("b", "B"), quote("c", "C")]
        XCTAssertEqual(LBLeadLogic.sorted(quotes, testIds: []).map(\.id), ["a", "b", "c"])
    }

    func testNextdoorPriorityPutsNewAboveContacted() {
        let now = Date()
        let leads = [lead("1", "Replied", status: "replied"), lead("2", "Open")]
        let order = LBLeadLogic.sorted(leads, localDone: ["1"], quoted: [], testIds: [], now: now).map(\.author)
        XCTAssertEqual(order, ["Open", "Replied"])
    }

    // MARK: Junk

    func testJunkDetection() {
        for t in ["g", "  g ", "ab", "test", "TEST", "asdf", "aaaa", "...", ""] {
            XCTAssertTrue(JunkDetector.isJunk(t), t)
        }
        for t in ["Gym", "Call mom", "Test booking on 3 sites", "Leg day", "abcd"] {
            XCTAssertFalse(JunkDetector.isJunk(t), t)
        }
    }
}
