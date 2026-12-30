import XCTest
@testable import Forge

/// Lawn Bros round 7: the steps between screens. The quoted price carried into the job, "won but nothing
/// booked", a Nextdoor AI quote pointing at its own lead (no duplicate website lead), and the social post a
/// finished job's photos start.
final class LawnBrosJourneyTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_798_308_000)

    private func job(_ id: String, customer: String, phone: String = "", date: String, status: String = "scheduled") -> LBJob {
        LBJob(raw: ["id": .string(id), "customer": .string(customer), "phone": .string(phone), "date": .string(date),
                    "status": .string(status), "service": .string("Lawn Mowing"), "price": .string("50")])
    }

    private func photo(_ kind: LBPhotoKind, at s: Double, uploaded: Bool = true) -> LBPhotoItem {
        let id = UUID()
        if uploaded {
            return LBPhotoItem(LBJobPhoto(id: id, jobRef: "job_1", jobLabel: "Smith · Lawn Mowing", kind: kind.rawValue,
                                          storagePath: "u/job-job_1/\(id).jpg", takenAt: t0.addingTimeInterval(s)))
        }
        return LBPhotoItem(LBPendingPhoto(id: id, subject: LBPhotoSubject(jobRef: "job_1"), kind: kind, takenAt: t0.addingTimeInterval(s), note: nil,
                                          file: id.uuidString.lowercased() + ".jpg", contentType: "image/jpeg", held: false, attempts: 0, lastTry: nil))
    }

    // MARK: Quoted price → job

    func testQuotedPriceReadsTheLatestQuote() {
        XCTAssertNil(LBJourney.quotedPrice(fromNotes: ""))
        XCTAssertNil(LBJourney.quotedPrice(fromNotes: "Gate code 1234, big dog"))
        XCTAssertEqual(LBJourney.quotedPrice(fromNotes: "Quoted $120 on Dec 3: Mowing $120"), "120")
        let twice = "Quoted $120 on Dec 3: Mowing $120\nQuoted $1,250.50 on Dec 9: Pine straw ×10 $1,250.50"
        XCTAssertEqual(LBJourney.quotedPrice(fromNotes: twice), "1250.50")          // the newest quote wins, commas dropped
        XCTAssertEqual(LBJourney.quotedPrice(fromNotes: "Quoted $40/visit on Dec 3: Mowing $40"), "40")
        XCTAssertNil(LBJourney.quotedPrice(fromNotes: "Quoted $0 on Dec 3"))         // nothing to carry
    }

    func testQuoteNoteRoundTripsIntoAJobPrice() {
        let lines = [LBQuoteLine(name: "Mowing", price: 45), LBQuoteLine(name: "Edging", price: 12.5)]
        let note = LawnBrosLogic.quoteNote(lines, now: t0)
        XCTAssertEqual(LBJourney.quotedPrice(fromNotes: "Their notes\n" + note), "57.50")
    }

    // MARK: Won, nothing booked

    func testHasJobMatchesPhoneThenName() {
        let jobs = [job("a", customer: "Ann Smith", phone: "(205) 555-0142", date: "2026-12-20"),
                    job("b", customer: "Bo Lee", date: "2026-12-28", status: "cancelled"),
                    job("c", customer: "Cy Old", phone: "2055550199", date: "2026-08-01")]
        let today = "2026-12-30"
        XCTAssertTrue(LBJourney.hasJob(phone: "1-205-555-0142", name: "Someone else", in: jobs, today: today))   // phone wins over name
        XCTAssertFalse(LBJourney.hasJob(phone: "2055559999", name: "Ann Smith", in: jobs, today: today))         // both have phones, they differ
        XCTAssertTrue(LBJourney.hasJob(phone: "", name: " ann smith ", in: jobs, today: today))
        XCTAssertFalse(LBJourney.hasJob(phone: "", name: "Bo Lee", in: jobs, today: today))                      // cancelled doesn't count
        XCTAssertFalse(LBJourney.hasJob(phone: "2055550199", name: "Cy Old", in: jobs, today: today))            // older than 60 days
        XCTAssertFalse(LBJourney.hasJob(phone: "", name: "", in: jobs, today: today))
        XCTAssertFalse(LBJourney.hasJob(phone: "", name: "Ann Smith", in: [], today: today))
    }

    // MARK: AI quote for a Nextdoor lead

    func testNextdoorQuoteKeepsItsLeadKey() {
        let nd = LBQuoteSubjectInfo(source: .nextdoor, ref: "p9", name: "Sam", phone: "", address: "", services: "", notes: "")
        XCTAssertEqual(nd.quoteCustomer.nextdoorKey, "p9")      // sending marks that lead Quoted, no new website lead
        XCTAssertNil(nd.quoteCustomer.leadId)
        let web = LBQuoteSubjectInfo(source: .website, ref: "Q1", name: "Sam", phone: "", address: "", services: "", notes: "")
        XCTAssertNil(web.quoteCustomer.nextdoorKey)
        let cust = LBQuoteSubjectInfo(source: .customer, ref: "2055551234", name: "Ann", phone: "", address: "", services: "", notes: "")
        XCTAssertNil(cust.quoteCustomer.nextdoorKey)
        XCTAssertNil(cust.quoteCustomer.leadId)
    }

    // MARK: Social post from a finished job

    func testSocialPhotosPairFirstUploadedOnly() {
        let b1 = photo(.before, at: 0), b2 = photo(.before, at: 10)
        let a1 = photo(.after, at: 100), a2 = photo(.after, at: 200)
        let other = photo(.other, at: 50)
        let queued = photo(.after, at: 300, uploaded: false)
        let video = photo(.quoteVideo, at: 400)
        let ids = LBJourney.socialPhotoIds([queued, video, other, a1, b2, a2, b1])
        XCTAssertEqual(ids, [b1.id, a2.id, b2.id, a1.id])              // first before + latest after, then the rest, max 4
        XCTAssertEqual(LBJourney.socialPhotoIds([other, queued], limit: 4), [other.id])
        XCTAssertTrue(LBJourney.socialPhotoIds([queued, video]).isEmpty)
        XCTAssertTrue(LBJourney.socialPhotoIds([b1], limit: 0).isEmpty)
    }

    func testSocialDraftHasNoPrivateDetails() {
        let d = LBJourney.socialDraft(service: "Pine Straw & Mulch", hasBeforeAfter: true)
        XCTAssertEqual(d.title, "Before & after: Pine Straw & Mulch")
        XCTAssertTrue(d.caption.contains("pine straw & mulch"))
        XCTAssertFalse(d.caption.contains("$"))
        let plain = LBJourney.socialDraft(service: "  ", hasBeforeAfter: false)
        XCTAssertEqual(plain.title, "Job done: Yard work")
        XCTAssertFalse(plain.caption.contains("!"))
    }
}
