import XCTest
@testable import Forge

/// Lawn Bros job / quote photos (pairing, the upload queue, paths and rows, the 15-photo cap, AI picks and frames),
/// the AI quote mapping, social metric aliases (Nextdoor hearts / impressions) and picture fields, and newest-first
/// sorting with the Recent row.
final class LawnBrosJobPhotoTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_798_308_000)

    private func job(_ id: String, _ customer: String, date: String, time: String = "09:00", status: String = "scheduled", service: String = "Lawn Mowing") -> LBJob {
        LBJob(raw: ["id": .string(id), "customer": .string(customer), "service": .string(service), "date": .string(date),
                    "time": .string(time), "status": .string(status)])
    }

    private func pending(_ kind: LBPhotoKind, at s: Double, subject: LBPhotoSubject = LBPhotoSubject(jobRef: "job_1", label: "Smith · Lawn Mowing"),
                         held: Bool = false, attempts: Int = 0, lastTry: Date? = nil) -> LBPendingPhoto {
        let id = UUID()
        return LBPendingPhoto(id: id, subject: subject, kind: kind, takenAt: t0.addingTimeInterval(s), note: nil,
                              file: id.uuidString.lowercased() + (kind.isVideo ? ".mov" : ".jpg"), contentType: kind.isVideo ? "video/quicktime" : "image/jpeg",
                              held: held, attempts: attempts, lastTry: lastTry)
    }

    // MARK: Pairing and groups

    func testPairsBeforeAndAfterInOrder() {
        let items = [pending(.after, at: 30), pending(.before, at: 10), pending(.before, at: 20), pending(.other, at: 5)].map(LBPhotoItem.init)
        let pairs = LBJobPhotoLogic.pairs(items)
        XCTAssertEqual(pairs.count, 2)
        XCTAssertEqual(pairs[0].before?.takenAt, t0.addingTimeInterval(10))
        XCTAssertEqual(pairs[0].after?.takenAt, t0.addingTimeInterval(30))
        XCTAssertEqual(pairs[1].before?.takenAt, t0.addingTimeInterval(20))
        XCTAssertNil(pairs[1].after)
        XCTAssertTrue(LBJobPhotoLogic.pairs([]).isEmpty)
    }

    func testGroupsPerJobNewestFirstAndRowWins() {
        let other = LBPhotoSubject(leadRef: "q:7", label: "Jones quote")
        var a = pending(.before, at: 0)
        let b = pending(.quote, at: 100, subject: other)
        let row = LBJobPhoto(id: a.id, jobRef: "job_1", jobLabel: "Smith · Lawn Mowing", kind: "before", storagePath: "u/job-job_1/x.jpg", takenAt: a.takenAt)
        a.uploaded = true
        let groups = LBJobPhotoLogic.groups(photos: [row], pending: [a, b])
        XCTAssertEqual(groups.map(\.key), ["lead:q:7", "job:job_1"])
        XCTAssertEqual(groups[1].count, 1)
        XCTAssertEqual(groups[1].pairs.first?.before?.storagePath, "u/job-job_1/x.jpg")   // the uploaded row, not the queued copy
        XCTAssertEqual(groups[0].others.count, 1)                                         // quote photos aren't paired
        XCTAssertTrue(groups[0].pairs.isEmpty)
    }

    // MARK: Queue

    func testQueueDueRetryAndStale() {
        let held = pending(.before, at: 0, held: true)
        let fresh = pending(.after, at: 5)
        let waiting = pending(.after, at: 1, attempts: 3, lastTry: t0.addingTimeInterval(100))   // 20 s wait
        let now = t0.addingTimeInterval(110)
        XCTAssertEqual(LBJobPhotoLogic.due([held, fresh, waiting], now: now).map(\.id), [fresh.id])
        XCTAssertEqual(LBJobPhotoLogic.due([waiting], now: t0.addingTimeInterval(121)).map(\.id), [waiting.id])
        XCTAssertEqual(LBJobPhotoLogic.retryDelay(attempts: 0), 0)
        XCTAssertEqual(LBJobPhotoLogic.retryDelay(attempts: 1), 5)
        XCTAssertEqual(LBJobPhotoLogic.retryDelay(attempts: 2), 10)
        XCTAssertEqual(LBJobPhotoLogic.retryDelay(attempts: 50), 600)
        XCTAssertTrue(LBJobPhotoLogic.releasingStale([held], now: t0.addingTimeInterval(300))[0].held)
        XCTAssertFalse(LBJobPhotoLogic.releasingStale([held], now: t0.addingTimeInterval(601))[0].held)
        XCTAssertNil(LBJobPhotoLogic.queueLine([], online: true))
        XCTAssertEqual(LBJobPhotoLogic.queueLine([fresh], online: true), "1 photo uploading")
        XCTAssertEqual(LBJobPhotoLogic.queueLine([fresh, held], online: false), "2 photos waiting for a connection")
    }

    // MARK: Paths and rows

    func testFolderPathAndRow() {
        XCTAssertEqual(LBJobPhotoLogic.folder(LBPhotoSubject(jobRef: "job_17/../x")), "job-job_17-x")
        XCTAssertEqual(LBJobPhotoLogic.folder(LBPhotoSubject(leadRef: "nd:Sam Neighbor|2026")), "lead-nd-Sam-Neighbor-2026")
        XCTAssertEqual(LBJobPhotoLogic.folder(LBPhotoSubject(customerRef: "2055551234")), "customer-2055551234")
        XCTAssertEqual(LBJobPhotoLogic.folder(.unassigned), "no-job")
        var p = pending(.before, at: 0)
        p.note = "  Front yard  "
        p.subject.date = "2026-12-26"
        let path = LBJobPhotoLogic.storagePath(userId: "ABC-123", p)
        XCTAssertEqual(path, "abc-123/job-job_1/\(p.id.uuidString.lowercased()).jpg")
        XCTAssertFalse(path.contains(".."))
        let row = LBJobPhotoLogic.row(p, path: path)
        XCTAssertEqual(row["kind"], .string("before"))
        XCTAssertEqual(row["storage_path"], .string(path))
        XCTAssertEqual(row["note"], .string("Front yard"))
        XCTAssertEqual(row["job_date"], .string("2026-12-26"))
        XCTAssertEqual(row["lead_ref"], .null)
        XCTAssertEqual(pending(.quoteVideo, at: 0).fileExtension, "mov")
        XCTAssertNil(LBJobPhotoLogic.validDay("Dec 26"))
        XCTAssertEqual(LBJobPhotoLogic.validDay("2026-01-02"), "2026-01-02")
    }

    func testScaledSize() {
        let s = LBJobPhotoLogic.scaledSize(width: 4032, height: 3024, maxLong: 2000)
        XCTAssertEqual(s.width, 2000)
        XCTAssertEqual(s.height, 1500)
        let small = LBJobPhotoLogic.scaledSize(width: 800, height: 600, maxLong: 2000)
        XCTAssertEqual(small.width, 800)   // never scaled up
    }

    // MARK: Which job

    func testDefaultJobAndPickable() {
        let jobs = [job("a", "Ann", date: "2026-12-26", time: "08:00", status: "completed"),
                    job("b", "Bob", date: "2026-12-26", time: "10:00"),
                    job("c", "Cy", date: "2026-12-26", time: "12:00", status: "in-progress"),
                    job("d", "Dee", date: "2026-12-24"),
                    job("e", "Eve", date: "2026-11-01")]
        XCTAssertEqual(LBJobPhotoLogic.defaultJob(jobs, today: "2026-12-26")?.id, "c")       // in progress wins
        XCTAssertEqual(LBJobPhotoLogic.defaultJob(Array(jobs.prefix(2)), today: "2026-12-26")?.id, "b")   // next open one
        XCTAssertEqual(LBJobPhotoLogic.defaultJob([jobs[3]], today: "2026-12-26")?.id, "d")  // last 3 days
        XCTAssertNil(LBJobPhotoLogic.defaultJob([jobs[4]], today: "2026-12-26"))            // too old: No job
        let pick = LBJobPhotoLogic.pickable(jobs, today: "2026-12-26").map(\.id)
        XCTAssertEqual(Array(pick.prefix(3)), ["a", "b", "c"])
        XCTAssertFalse(pick.contains("e"))
        XCTAssertEqual(LBJobPhotoLogic.label(jobs[0]), "Ann · Lawn Mowing")
        XCTAssertEqual(LBJobPhotoLogic.subject(jobs[0]).groupKey, "job:a")
    }

    // MARK: Quote sessions

    func testFifteenPhotoCap() {
        XCTAssertTrue(LBJobPhotoLogic.canAdd(taken: 14, quote: true))
        XCTAssertFalse(LBJobPhotoLogic.canAdd(taken: 15, quote: true))
        XCTAssertFalse(LBJobPhotoLogic.canAdd(taken: 16, quote: true))
        XCTAssertTrue(LBJobPhotoLogic.canAdd(taken: 40, quote: false))   // job photos have no cap
        XCTAssertEqual(LBJobPhotoLogic.countLabel(7, quote: true), "7 of 15")
        XCTAssertEqual(LBJobPhotoLogic.countLabel(7, quote: false), "7")
        XCTAssertEqual(LBJobPhotoLogic.maxVideoSeconds, 60)
    }

    func testSpreadPicksAndFrameTimes() {
        XCTAssertEqual(LBJobPhotoLogic.spreadPicks(count: 0), [])
        XCTAssertEqual(LBJobPhotoLogic.spreadPicks(count: 5), [0, 1, 2, 3, 4])
        let p = LBJobPhotoLogic.spreadPicks(count: 15)
        XCTAssertEqual(p.count, 8)
        XCTAssertEqual(p.first, 0)
        XCTAssertEqual(p.last, 14)
        XCTAssertEqual(p, p.sorted())
        XCTAssertEqual(Set(p).count, p.count)
        XCTAssertEqual(LBJobPhotoLogic.frameTimes(duration: 60), [10, 20, 30, 40, 50])
        XCTAssertEqual(LBJobPhotoLogic.frameTimes(duration: 0), [])
        XCTAssertEqual(LBJobPhotoLogic.frameTimes(duration: .nan), [])
        XCTAssertTrue(LBJobPhotoLogic.frameTimes(duration: 7).allSatisfy { $0 > 0 && $0 < 7 })
    }

    // MARK: AI quote

    private func quote(_ status: String = "quote", price: Double? = 150, high: Double? = nil, summary: String = "Weekly mowing, front and back",
                       label: String = "$150/visit", message: String = "Hi Sam, mowing would be $150 a visit. Does [day 1] work?") -> LBAIQuote {
        LBAIQuote(status: status, serviceSummary: summary, assumptions: ["About 1/3 acre"], lines: [.init(service: "Mow", qty: "1/3 ac", rate: "$60/hr", amount: 150)],
                  modifiers: [], profitCheck: "2 h × $60 = $120 ≤ $150", price: price, priceHigh: high, priceLabel: label, flags: [],
                  question: nil, message: message, sheetLine: "")
    }

    func testAIQuoteDecodesAndMaps() throws {
        let json = """
        {"quote":{"status":"quote","service_summary":"Mulch 3 beds","assumptions":["About 4 yards"],"lines":[{"service":"Mulch","qty":"4 yd","rate":"$75/yd","amount":300}],
        "modifiers":[],"profit_check":"ok","price":300,"price_high":null,"price_label":"$300","flags":["Check bed edges"],"question":null,
        "message":"Hi, 3 beds of mulch would be $300.","sheet_line":"Mulch | $300"}}
        """
        struct Reply: Decodable { var quote: LBAIQuote }
        let q = try LifeCoding.decoder.decode(Reply.self, from: Data(json.utf8)).quote
        XCTAssertTrue(q.isQuote)
        XCTAssertEqual(q.price, 300)
        XCTAssertEqual(q.flags, ["Check bed edges"])
        let lines = LBAIQuoteLogic.lines(q)
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].price, 300)
        XCTAssertEqual(lines[0].per, "")
        XCTAssertEqual(lines[0].name, "Mulch 3 beds")
    }

    func testAIQuoteMappingRules() {
        XCTAssertEqual(LBAIQuoteLogic.per(quote()), "/visit")
        XCTAssertEqual(LBAIQuoteLogic.per(quote(summary: "Monthly plan", label: "$200/mo")), "/mo")
        XCTAssertEqual(LBAIQuoteLogic.priceText(quote()), "$150/visit")
        XCTAssertEqual(LBAIQuoteLogic.priceText(quote(price: 110, high: 175, label: "$110–175")), "$110–175")
        XCTAssertTrue(LBAIQuoteLogic.lines(quote("needs_info", price: nil)).isEmpty)   // nothing to fill without a price
        XCTAssertTrue(LBAIQuoteLogic.lines(quote("declined")).isEmpty)
        XCTAssertTrue(LBAIQuoteLogic.hasPlaceholders(quote().message))
        XCTAssertFalse(LBAIQuoteLogic.hasPlaceholders("See you Tuesday"))
        XCTAssertFalse(LBAIQuoteLogic.friendly(code: "unknown_mode").isEmpty)
    }

    func testQuoteSubjectsAndParams() {
        let web = LBQuoteSubjectInfo(source: .website, ref: "Q12", name: "Sam Lee", phone: "205-555-1234", address: "1 Oak St", services: "Mowing", notes: "Corner lot")
        XCTAssertEqual(web.photoSubject.leadRef, "q:Q12")
        XCTAssertEqual(web.quoteCustomer.leadId, "Q12")                     // sending marks the website lead Quoted
        let nd = LBQuoteSubjectInfo(source: .nextdoor, ref: "p9", name: "Sam", phone: "", address: "", services: "", notes: "")
        XCTAssertEqual(nd.photoSubject.leadRef, "nd:p9")
        XCTAssertNil(nd.quoteCustomer.leadId)
        let cust = LBQuoteSubjectInfo(source: .customer, ref: "2055551234", name: "Ann", phone: "", address: "", services: "", notes: "")
        XCTAssertEqual(cust.photoSubject.customerRef, "2055551234")
        XCTAssertEqual(cust.recentKind, .customer)
        let params = LBAIQuoteLogic.leadParams(web, photoCount: 40, videoFrames: 5, today: "2026-12-26")
        XCTAssertEqual(params["photo_count"], .int(30))
        XCTAssertEqual(params["name"], .string("Sam Lee"))
        XCTAssertEqual(params["source"], .string("website"))
        XCTAssertNil(params["existing_rate"])   // blanks left out
    }

    // MARK: Social metrics and pictures

    func testNextdoorMetricAliases() {
        let m: [String: JSONValue] = ["reactions": .int(12), "impressions": .string("1.2K"), "comments": .string("3"), "likes": .null, "views": .int(0)]
        let c = LBSocialLogic.canonicalMetrics(m)
        XCTAssertEqual(c["likes"], 12)          // hearts / reactions are likes; a null never wins
        XCTAssertEqual(c["views"], 1200)        // impressions are views; the larger number is kept
        XCTAssertEqual(c["comments"], 3)
        XCTAssertNil(c["reactions"])
        XCTAssertEqual(LBSocialLogic.metric(m, "hearts"), 12)
        XCTAssertEqual(LBSocialLogic.number(.string("1,250")), 1250)
        XCTAssertEqual(LBSocialLogic.number(.string("3M")), 3_000_000)
        XCTAssertNil(LBSocialLogic.number(.string("lots")))
        XCTAssertEqual(LBSocialLogic.label("likes", platform: .nextdoor), "Likes (hearts)")
        XCTAssertEqual(LBSocialLogic.label("views", platform: .nextdoor), "Views (impressions)")
        XCTAssertEqual(LBSocialLogic.label("likes", platform: .facebook), "Likes")
    }

    func testSocialPostDecodesPictureFields() throws {
        let json = """
        [{"id":"6f1c1d2e-1111-4a4a-9999-000000000001","platform":"nextdoor","status":"posted",
          "photo_ids":["6f1c1d2e-1111-4a4a-9999-0000000000aa"],"image_url":"https://example.com/a.jpg","image_note":"Before / after, Oak St",
          "metrics":{"reactions":5,"impressions":340},"created_at":"2026-12-26T12:00:00Z"}]
        """
        let p = try LifeCoding.decoder.decode([LBSocialPost].self, from: Data(json.utf8))[0]
        XCTAssertEqual(p.photoIds?.count, 1)
        XCTAssertEqual(p.imageNote, "Before / after, Oak St")
        XCTAssertTrue(p.hasPicture)
        XCTAssertEqual(p.metric("likes"), 5)
        XCTAssertEqual(p.metric("views"), 340)
        let names = LBSocialLogic.allMetrics(p).map(\.name)
        XCTAssertTrue(names.contains("Likes (hearts)"))
        XCTAssertTrue(names.contains("Views (impressions)"))
    }

    // MARK: Newest first and Recent

    func testNewestFirstStableWithNilsLast() {
        let items: [(String, Date?)] = [("a", nil), ("b", t0), ("c", t0.addingTimeInterval(60)), ("d", t0), ("e", nil)]
        XCTAssertEqual(LBRecency.newestFirst(items) { $0.1 }.map(\.0), ["c", "b", "d", "a", "e"])
    }

    func testLeadActivityUsesTouchAndQuoteJumpsToTop() {
        let older = LBQuote(json: ["id": .string("1"), "name": .string("Old"), "timestamp": .string("2026-12-01T10:00:00Z")])
        let newer = LBQuote(json: ["id": .string("2"), "name": .string("New"), "timestamp": .string("2026-12-20T10:00:00Z")])
        var sorted = LBRecency.newestFirst([older, newer]) { LBRecency.activity($0, touched: nil) }
        XCTAssertEqual(sorted.map(\.id), ["2", "1"])
        // Quoting the older lead today touches it, so it moves to the top.
        let touched: [String: Date] = ["1": t0]
        sorted = LBRecency.newestFirst([older, newer]) { LBRecency.activity($0, touched: touched[$0.id]) }
        XCTAssertEqual(sorted.map(\.id), ["1", "2"])
        let nd = LBNextdoorLead(json: ["author": .string("Sam"), "postId": .string("5"), "scraped": .string("2026-12-02 10:00"), "statusAt": .string("2026-12-24T10:00:00Z")])
        XCTAssertEqual(LBRecency.activity(nd, touched: nil), LawnBrosLogic.parseTime("2026-12-24T10:00:00Z"))
    }

    func testJobActivityCapsFutureDays() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Chicago")!
        let now = t0
        let future = job("f", "Fay", date: "2027-02-01")
        let past = job("p", "Pat", date: "2026-12-20")
        let a = LBRecency.activity(future, touched: nil, now: now, calendar: cal)
        XCTAssertEqual(a, cal.startOfDay(for: now))
        XCTAssertEqual(LBRecency.newestFirst([past, future]) { LBRecency.activity($0, touched: nil, now: now, calendar: cal) }.map(\.id), ["f", "p"])
        // A job you just saved is above one booked for later.
        let justSaved: [String: Date] = ["p": now.addingTimeInterval(30)]
        XCTAssertEqual(LBRecency.newestFirst([future, past]) { LBRecency.activity($0, touched: justSaved[$0.id], now: now, calendar: cal) }.map(\.id), ["p", "f"])
    }

    func testTouchingAndRecentRow() {
        var list: [LBRecentEntry] = []
        list = LBRecency.touching(list, LBRecentEntry(kind: .quote, key: "1", name: "Sam Lee", at: t0))
        list = LBRecency.touching(list, LBRecentEntry(kind: .job, key: "j1", name: "Ann", at: t0.addingTimeInterval(10)))
        list = LBRecency.touching(list, LBRecentEntry(kind: .quote, key: "1", name: "Sam Lee", at: t0.addingTimeInterval(20)))
        XCTAssertEqual(list.map(\.id), ["quote:1", "job:j1"])   // one entry per thing, moved to the front
        list = LBRecency.touching(list, LBRecentEntry(kind: .customer, key: "c1", name: "sam lee", at: t0.addingTimeInterval(30)))
        list = LBRecency.touching(list, LBRecentEntry(kind: .job, key: "j2", name: "  ", at: t0.addingTimeInterval(40)))
        let row = LBRecency.row(list)
        XCTAssertEqual(row.map(\.id), ["customer:c1", "job:j1"])   // same person once, blank names left out
        var many: [LBRecentEntry] = []
        for i in 0..<60 { many = LBRecency.touching(many, LBRecentEntry(kind: .job, key: "\(i)", name: "P\(i)", at: t0.addingTimeInterval(Double(i)))) }
        XCTAssertEqual(many.count, LBRecency.keep)
        XCTAssertEqual(LBRecency.row(many).count, 5)
        XCTAssertEqual(LBRecency.row(many).first?.key, "59")
    }

    func testSearchMatchesNameAddressPhone() {
        XCTAssertTrue(LBRecency.matches("", name: "x", address: "", phone: ""))
        XCTAssertTrue(LBRecency.matches("oak", name: "Sam", address: "12 Oak St", phone: ""))
        XCTAssertTrue(LBRecency.matches("SAM", name: "Sam Lee", address: "", phone: ""))
        XCTAssertTrue(LBRecency.matches("555-1234", name: "", address: "", phone: "(205) 555-1234"))
        XCTAssertTrue(LBRecency.matches("2055551234", name: "", address: "", phone: "205-555-1234"))
        XCTAssertFalse(LBRecency.matches("12", name: "Sam", address: "", phone: "205-555-1234"))   // 2 digits is too short for phone
        XCTAssertTrue(LBRecency.matches("mulch", name: "Sam", address: "", phone: "", extra: ["Mulch beds"]))
        XCTAssertFalse(LBRecency.matches("gutters", name: "Sam", address: "Oak", phone: ""))
    }
}
