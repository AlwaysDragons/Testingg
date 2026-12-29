import XCTest
@testable import Forge

/// Overnight fixes for business & money: Gmail order-scan watermark, shift overlap pay, cancelled/free
/// events, reminder-about-the-event conflicts. Pure functions only (no network, no EventKit, no Supabase).
@MainActor
final class OvernightBizMoneyTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func event(_ id: String, _ title: String, _ start: Date, hours: Double, calendarId: String = "work") -> PayEvent {
        PayEvent(id: id, title: title, start: start, end: start.addingTimeInterval(hours * 3600), isAllDay: false, calendarId: calendarId)
    }

    // MARK: Gmail order scan

    func testWatermarkMovesOnlyWhenEverythingWasRead() {
        let prev = date(2026, 12, 1)
        let now = date(2026, 12, 28, 9)
        XCTAssertEqual(OrdersStore.scanWatermark(previous: prev, listComplete: true, fetchFailures: 0, backlog: 0, now: now), now)
        XCTAssertEqual(OrdersStore.scanWatermark(previous: prev, listComplete: false, fetchFailures: 0, backlog: 0, now: now), prev,
                       "pages left unread: keep the old watermark")
        XCTAssertEqual(OrdersStore.scanWatermark(previous: prev, listComplete: true, fetchFailures: 2, backlog: 0, now: now), prev,
                       "emails that failed to download must be read next time")
        XCTAssertEqual(OrdersStore.scanWatermark(previous: prev, listComplete: true, fetchFailures: 0, backlog: 40, now: now), prev,
                       "more emails than one scan reads: the rest next scan")
        XCTAssertNil(OrdersStore.scanWatermark(previous: nil, listComplete: true, fetchFailures: 1, backlog: 0, now: now),
                     "first scan with a failure stays a first scan (last 45 days)")
        let future = now.addingTimeInterval(3600)
        XCTAssertEqual(OrdersStore.scanWatermark(previous: future, listComplete: true, fetchFailures: 0, backlog: 0, now: now), future,
                       "never moves backwards")
    }

    func testSeenIdsKeepOrderDedupeAndCap() {
        XCTAssertEqual(OrdersStore.mergeSeen(["a", "b"], adding: ["c", "b"]), ["a", "c", "b"])
        XCTAssertEqual(OrdersStore.mergeSeen(["a", "b", "c"], adding: ["d"], cap: 2), ["c", "d"], "keeps the newest")
        XCTAssertEqual(OrdersStore.mergeSeen([], adding: []), [])
    }

    func testScanNoteSaysWhatsLeft() {
        XCTAssertEqual(OrdersStore.scanNote(read: 1, updated: 0, unreadLeft: 0, listComplete: true), "Read 1 email · nothing new")
        XCTAssertTrue(OrdersStore.scanNote(read: 120, updated: 2, unreadLeft: 30, listComplete: true).hasSuffix("30 more next scan"))
    }

    // MARK: Pay

    func testSameShiftInTwoCalendarsIsPaidOnce() {
        let s = PaySettings()
        let a = event("a", "Lifeguard", date(2027, 1, 4, 6), hours: 4, calendarId: "work")
        let b = event("b", "Lifeguard", date(2027, 1, 4, 6), hours: 4, calendarId: "ymca")
        let shifts = PaycheckLogic.shifts([a, b], settings: s)
        XCTAssertEqual(shifts.count, 1)
        XCTAssertEqual(shifts[0].hours, 4, accuracy: 0.0001)
    }

    func testOverlappingShiftsOnlyPayUncoveredTime() {
        var s = PaySettings()
        s.breakMinutes = 30
        let a = event("a", "Lifeguard", date(2027, 1, 4, 6), hours: 4)       // 6–10
        let b = event("b", "Child Watch", date(2027, 1, 4, 9), hours: 3)     // 9–12, 9–10 already paid
        let inside = event("c", "Lifeguard", date(2027, 1, 4, 7), hours: 1)  // inside the first
        let shifts = PaycheckLogic.shifts([b, inside, a], settings: s)
        XCTAssertEqual(shifts.map(\.id), ["a", "b"])
        XCTAssertEqual(shifts[0].hours, 3.5, accuracy: 0.0001)   // 4 h minus the break
        XCTAssertEqual(shifts[1].hours, 2, accuracy: 0.0001)     // 10–12, no second break
        XCTAssertEqual(shifts[1].pay, 2 * PayJob.learnPlay.rate, accuracy: 0.0001)
    }

    func testBackToBackShiftsBothPaidInFull() {
        let s = PaySettings()
        let shifts = PaycheckLogic.shifts([event("a", "Lifeguard", date(2027, 1, 4, 6), hours: 2),
                                           event("b", "Lifeguard", date(2027, 1, 4, 8), hours: 2)], settings: s)
        XCTAssertEqual(shifts.reduce(0) { $0 + $1.hours }, 4, accuracy: 0.0001)
    }

    func testCancelledShiftIsNotPaid() {
        var e = event("a", "Lifeguard", date(2027, 1, 4, 6), hours: 4)
        e.isCancelled = true
        XCTAssertTrue(PaycheckLogic.shifts([e], settings: PaySettings()).isEmpty)
        XCTAssertTrue(PaycheckLogic.unmatched([e], settings: PaySettings()).isEmpty)
    }

    func testDSTOvernightShiftPaysRealHours() {
        // Nov 7 2027: clocks fall back at 2 AM Central. 10 PM → 6 AM is 9 real hours.
        let start = date(2027, 11, 6, 22)
        let end = date(2027, 11, 7, 6)
        XCTAssertEqual(PaycheckLogic.hours(start: start, end: end, breakMinutes: 0), 9, accuracy: 0.0001)
    }

    // MARK: Conflicts

    func testReminderAboutTheEventIsNotAConflict() {
        let block = ConflictBlock(id: "s", title: "Lifeguard shift", start: date(2026, 12, 26, 8), end: date(2026, 12, 26, 12), kind: .shift)
        let about = ConflictCandidate(source: .reminder(UUID()), title: "Lifeguard", start: date(2026, 12, 26, 8), end: date(2026, 12, 26, 8, 15))
        let other = ConflictCandidate(source: .reminder(UUID()), title: "Call Mom", start: date(2026, 12, 26, 9), end: date(2026, 12, 26, 9, 15))
        let c = ConflictChecker.conflicts(items: [about, other], events: [block])
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].items.map(\.title), ["Call Mom"])
        XCTAssertTrue(ConflictChecker.isAbout(about, block))
        XCTAssertFalse(ConflictChecker.isAbout(other, block))
        let tiny = ConflictCandidate(source: .reminder(UUID()), title: "Go", start: block.start, end: block.end)
        XCTAssertFalse(ConflictChecker.isAbout(tiny, block), "very short titles don't count as 'about'")
    }

    // MARK: Lawn Bros offline queue

    func testRemoveSentTakesTheSentChangeNotTheFirst() {
        var q: [LBOp] = [.deleteQuote("x"), .leadStatus(postId: "p", status: "replied")]
        XCTAssertTrue(LawnBrosStore.removeSent(.leadStatus(postId: "p", status: "replied"), from: &q))
        XCTAssertEqual(q, [.deleteQuote("x")])
        XCTAssertFalse(LawnBrosStore.removeSent(.deleteQuote("gone"), from: &q), "already taken out: nothing else is dropped")
        XCTAssertEqual(q.count, 1)
        var empty: [LBOp] = []
        XCTAssertFalse(LawnBrosStore.removeSent(.deleteQuote("x"), from: &empty), "empty queue never crashes")
    }

    func testRetriedLeadFindsTheRowTheSheetAlreadyMade() {
        let made = Date(timeIntervalSince1970: 1_798_286_400)
        let localId = "local_\(Int(made.timeIntervalSince1970 * 1000))"
        let fields: [String: JSONValue] = ["name": .string("Pat Lee"), "phone": .string("(205) 555-0101"), "address": .string("12 Oak St")]
        let stamp = ISO8601DateFormatter().string(from: made.addingTimeInterval(20))
        let row = LBQuote(json: ["id": .string("q9"), "name": .string("pat lee"), "phone": .string("205-555-0101"),
                                 "address": .string("12 Oak St"), "timestamp": .string(stamp)])
        XCTAssertEqual(LawnBrosStore.alreadySaved(localId: localId, fields: fields, in: [row])?.id, "q9")
        let old = LBQuote(json: ["id": .string("q1"), "name": .string("Pat Lee"), "phone": .string("2055550101"),
                                 "address": .string("12 Oak St"), "timestamp": .string(ISO8601DateFormatter().string(from: made.addingTimeInterval(-30 * 86_400)))])
        XCTAssertNil(LawnBrosStore.alreadySaved(localId: localId, fields: fields, in: [old]), "an older lead from the same person isn't this one")
        let other = LBQuote(json: ["id": .string("q2"), "name": .string("Sam Roe"), "phone": .string("2055550101"), "address": .string("12 Oak St")])
        XCTAssertNil(LawnBrosStore.alreadySaved(localId: localId, fields: fields, in: [other]))
    }

    func testStatusChangeOnlyTouchesStatus() {
        let stored: [JSONValue] = [.object(["id": .string("j1"), "price": .string("60"), "status": .string("scheduled"), "notes": .string("gate 1234")])]
        let out = LBOp.apply(.setJobStatus(jobId: "j1", status: "completed"), to: stored)
        XCTAssertEqual(out[0].object["status"]?.string, "completed")
        XCTAssertEqual(out[0].object["price"]?.string, "60", "a price changed on the web stays")
        XCTAssertEqual(out[0].object["notes"]?.string, "gate 1234")
        XCTAssertTrue(LBOp.setJobStatus(jobId: "j1", status: "completed").isJobChange)
    }

    func testBookedPriceKeepsCents() {
        XCTAssertEqual(LawnBrosLogic.priceField(42.5), "42.50")
        XCTAssertEqual(LawnBrosLogic.priceField(200), "200")
        XCTAssertEqual(LawnBrosLogic.priceField(19.999), "20")
        XCTAssertEqual(LawnBrosLogic.priceField(-5), "0")
        XCTAssertEqual(LawnBrosLogic.amount(LawnBrosLogic.priceField(42.5)), 42.5, accuracy: 0.0001)
    }

    // MARK: Money

    func testTypedAmounts() {
        XCTAssertEqual(AmountText.number("12.50"), 12.5)
        XCTAssertEqual(AmountText.number("12,50"), 12.5)
        XCTAssertEqual(AmountText.number("$1,200"), 1200, "a thousands comma isn't a decimal")
        XCTAssertEqual(AmountText.number("1,200.50"), 1200.5)
        XCTAssertEqual(AmountText.number("1.200,50"), 1200.5)
        XCTAssertEqual(AmountText.number("0,500"), 0.5)
        XCTAssertEqual(AmountText.number(" -20 "), -20)
        XCTAssertNil(AmountText.number("abc"))
        XCTAssertNil(AmountText.number("nan"))
        XCTAssertNil(AmountText.number(""))
        XCTAssertEqual("$8.99".positiveNumber, 8.99)
        XCTAssertNil("-5".positiveNumber)
        XCTAssertEqual("-5".nonZeroNumber, -5)
    }

    func testBudgetRing() {
        XCTAssertEqual(MoneyRing.fraction(spent: 50, budget: 200), 0.25, accuracy: 0.0001)
        XCTAssertEqual(MoneyRing.fraction(spent: 300, budget: 200), 1)
        XCTAssertEqual(MoneyRing.fraction(spent: 10, budget: 0), 1, "spending with a zero budget reads as full, not empty")
        XCTAssertEqual(MoneyRing.percentText(spent: 300, budget: 200), "150%")
        XCTAssertEqual(MoneyRing.percentText(spent: 5, budget: 0), "—")
    }

    // MARK: Gmail

    func testGmailRetriesOnlyReadsOnce() {
        XCTAssertTrue(GmailClient.shouldRetry(status: 429, method: "GET", alreadyRetried: false))
        XCTAssertTrue(GmailClient.shouldRetry(status: 503, method: nil, alreadyRetried: false))
        XCTAssertFalse(GmailClient.shouldRetry(status: 503, method: "GET", alreadyRetried: true))
        XCTAssertFalse(GmailClient.shouldRetry(status: 429, method: "POST", alreadyRetried: false), "a send is never repeated")
        XCTAssertFalse(GmailClient.shouldRetry(status: 404, method: "GET", alreadyRetried: false))
    }

    // MARK: Orders

    func testOlderEmailReadLateKeepsTheNewerETA() {
        let now = Date(timeIntervalSince1970: 1_798_286_400)
        var newer = ParsedOrderEmail(messageId: "new", date: now)
        newer.orderNumber = "A1"; newer.merchant = "Nike"; newer.status = .shipped; newer.eta = now.addingTimeInterval(86_400)
        let first = OrderMerge.merge([newer], into: [], now: now)
        var older = ParsedOrderEmail(messageId: "old", date: now.addingTimeInterval(-2 * 86_400))
        older.orderNumber = "A1"; older.merchant = "Nike"; older.status = .ordered; older.eta = now.addingTimeInterval(5 * 86_400)
        let second = OrderMerge.merge([older], into: first.orders, now: now)
        XCTAssertEqual(second.orders.count, 1)
        XCTAssertEqual(second.orders[0].eta, now.addingTimeInterval(86_400))
    }
}
