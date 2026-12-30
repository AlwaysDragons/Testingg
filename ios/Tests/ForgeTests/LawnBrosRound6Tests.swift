import XCTest
@testable import Forge

/// Lawn Bros round 6: the photo queue retries on its own (next retry time, skipping the wait when the connection
/// comes back), clearer queue lines, Recent entries a sent quote makes (customer key, not the name), the Recent row
/// skipping entries that open nothing, social week-over-week change and its VoiceOver text, and metric names.
final class LawnBrosRound6Tests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_798_308_000)

    private func pending(at s: Double, held: Bool = false, attempts: Int = 0, lastTry: Date? = nil) -> LBPendingPhoto {
        let id = UUID()
        return LBPendingPhoto(id: id, subject: LBPhotoSubject(jobRef: "job_1"), kind: .before, takenAt: t0.addingTimeInterval(s), note: nil,
                              file: id.uuidString.lowercased() + ".jpg", contentType: "image/jpeg", held: held, attempts: attempts, lastTry: lastTry)
    }

    // MARK: Photo queue

    func testNextRetryAndForcedDue() {
        let now = t0.addingTimeInterval(100)
        let waiting = pending(at: 0, attempts: 3, lastTry: t0.addingTimeInterval(90))   // 20 s wait, 10 s gone
        let held = pending(at: 1, held: true)
        XCTAssertNil(LBJobPhotoLogic.nextRetry([], now: now))
        XCTAssertNil(LBJobPhotoLogic.nextRetry([held], now: now))                       // camera still open: nothing to wake for
        XCTAssertEqual(LBJobPhotoLogic.nextRetry([waiting, held], now: now) ?? -1, 10, accuracy: 0.001)
        XCTAssertEqual(LBJobPhotoLogic.nextRetry([pending(at: 2)], now: now), 1)         // due now: at least a second
        let overdue = pending(at: 0, attempts: 1, lastTry: t0)
        XCTAssertEqual(LBJobPhotoLogic.nextRetry([overdue], now: now), 1)
        // Connection back / app opened: the wait is skipped, held photos still wait for their session.
        XCTAssertTrue(LBJobPhotoLogic.due([waiting, held], now: now).isEmpty)
        XCTAssertEqual(LBJobPhotoLogic.due([waiting, held], now: now, ignoringWait: true).map(\.id), [waiting.id])
    }

    func testQueueLineSaysWhatIsHappening() {
        let fresh = pending(at: 0)
        let failed = pending(at: 1, attempts: 2, lastTry: t0)
        XCTAssertEqual(LBJobPhotoLogic.queueLine([fresh], online: true), "1 photo uploading")
        XCTAssertEqual(LBJobPhotoLogic.queueLine([fresh, failed], online: true), "2 photos uploading")
        XCTAssertEqual(LBJobPhotoLogic.queueLine([failed], online: true), "1 photo saved on this phone · retrying soon")
        XCTAssertEqual(LBJobPhotoLogic.queueLine([failed], online: false), "1 photo waiting for a connection")
        XCTAssertEqual(LBJobPhotoLogic.queueLine([fresh, failed], online: true, available: false),
                       "2 photos saved on this phone · they upload once the database update is applied")
        XCTAssertNil(LBJobPhotoLogic.queueLine([], online: true, available: false))
    }

    // MARK: Recent

    func testQuoteTouchUsesTheCustomersKey() {
        let c = LBQuoteCustomer(name: "Sam Smith", phone: "(205) 555-1234", address: "1 Oak St")
        let plain = LBRecency.quoteTouch(prefillKind: nil, prefillKey: nil, customer: c)
        XCTAssertEqual(plain.kind, .customer)
        XCTAssertEqual(plain.key, LawnBrosLogic.customerKey(name: c.name, phone: c.phone))
        XCTAssertEqual(plain.key, "2055551234")
        let noPhone = LBRecency.quoteTouch(prefillKind: nil, prefillKey: nil, customer: LBQuoteCustomer(name: " Sam ", phone: "", address: ""))
        XCTAssertEqual(noPhone.key, "sam")
        var lead = c
        lead.leadId = "q_17"
        XCTAssertEqual(LBRecency.quoteTouch(prefillKind: nil, prefillKey: nil, customer: lead).kind, .quote)
        XCTAssertEqual(LBRecency.quoteTouch(prefillKind: nil, prefillKey: nil, customer: lead).key, "q_17")
        // From an AI quote: what the photos were for wins; an empty key falls back.
        let nd = LBRecency.quoteTouch(prefillKind: .nextdoor, prefillKey: "nd-key", customer: lead)
        XCTAssertEqual(nd.kind, .nextdoor)
        XCTAssertEqual(nd.key, "nd-key")
        XCTAssertEqual(LBRecency.quoteTouch(prefillKind: .nextdoor, prefillKey: " ", customer: lead).key, "q_17")
    }

    func testRecentRowSkipsEntriesThatOpenNothing() {
        let gone = LBRecentEntry(kind: .customer, key: "Sam Smith", name: "Sam Smith", at: t0.addingTimeInterval(50))
        let real = LBRecentEntry(kind: .customer, key: "2055551234", name: "Sam Smith", at: t0.addingTimeInterval(10))
        let other = LBRecentEntry(kind: .job, key: "job_1", name: "Pat", at: t0)
        let list = [gone, real, other]
        // Without the check the stale entry hides the real one (same name) and then gets filtered out.
        XCTAssertEqual(LBRecency.row(list).map(\.key), ["Sam Smith", "job_1"])
        XCTAssertEqual(LBRecency.row(list, valid: { $0.key != "Sam Smith" }).map(\.key), ["2055551234", "job_1"])
        XCTAssertEqual(LBRecency.row(list, limit: 1, valid: { $0.key != "Sam Smith" }).map(\.key), ["2055551234"])
    }

    // MARK: Social

    func testWeekChange() {
        XCTAssertEqual(LBSocialLogic.change(125, last: 100), "+25%")
        XCTAssertEqual(LBSocialLogic.change(60, last: 100), "\u{2212}40%")
        XCTAssertEqual(LBSocialLogic.change(100, last: 100), "Same")
        XCTAssertEqual(LBSocialLogic.change(3, last: 0), "New")
        XCTAssertNil(LBSocialLogic.change(0, last: 0))
        XCTAssertNil(LBSocialLogic.change(nil, last: 100))
        XCTAssertNil(LBSocialLogic.change(100, last: nil))
        XCTAssertEqual(LBSocialLogic.change(1, last: 3), "\u{2212}67%")
    }

    func testStatAccessibility() {
        XCTAssertEqual(LBSocialLogic.statAccessibility("Views", 1200, last: 900), "Views 1.2K, last week 900, up 33%")
        XCTAssertEqual(LBSocialLogic.statAccessibility("Likes", 10, last: 20), "Likes 10, last week 20, down 50%")
        XCTAssertEqual(LBSocialLogic.statAccessibility("Posts", 4, last: 4), "Posts 4, last week 4, same as last week")
        XCTAssertEqual(LBSocialLogic.statAccessibility("Leads", nil, last: 2), "Leads not reported, last week 2")
        XCTAssertEqual(LBSocialLogic.statAccessibility("Posts", 2, last: 0), "Posts 2, last week 0")
    }

    func testMetricNamesAndNegatives() {
        XCTAssertEqual(LBSocialLogic.canonical(" Video Views "), "views")
        XCTAssertEqual(LBSocialLogic.canonical("view-count"), "views")
        XCTAssertEqual(LBSocialLogic.canonical("Reactions"), "likes")
        XCTAssertEqual(LBSocialLogic.canonical("Link Clicks"), "link_clicks")
        XCTAssertNil(LBSocialLogic.number(.int(-3)))
        XCTAssertNil(LBSocialLogic.number(.string("-3")))
        XCTAssertEqual(LBSocialLogic.number(.int(3)), 3)
        let m = LBSocialLogic.canonicalMetrics(["Video Views": .int(40), "views": .int(30), "likes": .int(-1), "Hearts": .int(5)])
        XCTAssertEqual(m["views"], 40)
        XCTAssertEqual(m["likes"], 5)
    }
}
