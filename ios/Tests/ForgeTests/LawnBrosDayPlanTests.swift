import XCTest
@testable import Forge

/// Lawn Bros round 8: the Today "Up next" card — which job, its live time words, the day's progress,
/// and the arrival text it offers.
final class LawnBrosDayPlanTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private let today = "2026-12-30"

    private func job(_ id: String, _ customer: String = "Ann Smith", date: String = "2026-12-30", time: String = "",
                     status: String = "scheduled", price: String = "50") -> LBJob {
        LBJob(raw: ["id": .string(id), "customer": .string(customer), "date": .string(date), "time": .string(time),
                    "status": .string(status), "service": .string("Lawn Mowing"), "price": .string(price)])
    }

    private func at(_ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: h, minute: m))!
    }

    func testMinutesReadsPaddedAndUnpaddedTimes() {
        XCTAssertEqual(LBDayPlan.minutes("09:30"), 570)
        XCTAssertEqual(LBDayPlan.minutes("9:30"), 570)
        XCTAssertEqual(LBDayPlan.minutes("14"), 840)
        XCTAssertNil(LBDayPlan.minutes(""))
        XCTAssertNil(LBDayPlan.minutes("noon"))
        XCTAssertNil(LBDayPlan.minutes("25:00"))
    }

    func testOrderPutsNineBeforeTenAndUntimedLast() {
        let list = [job("c"), job("b", time: "10:00"), job("a", time: "9:00"), job("d", date: "2026-12-29", time: "15:00")]
        XCTAssertEqual(list.sorted(by: LBDayPlan.order).map(\.id), ["d", "a", "b", "c"])
    }

    func testUpNextPrefersJobInProgressThenEarliestOpen() {
        let jobs = [job("done", time: "08:00", status: "completed"), job("late", time: "09:00"),
                    job("x", time: "07:00", status: "cancelled"), job("tom", date: "2026-12-31", time: "08:00")]
        XCTAssertEqual(LBDayPlan.upNext(jobs, today: today)?.id, "late")
        let working = jobs + [job("w", time: "11:00", status: "in-progress")]
        XCTAssertEqual(LBDayPlan.upNext(working, today: today)?.id, "w")
        XCTAssertNil(LBDayPlan.upNext([job("done", status: "completed")], today: today))
        XCTAssertEqual(LBDayPlan.nextDayJob(jobs, after: today)?.id, "tom")
    }

    func testAfterListsLaterOpenJobsOnly() {
        let a = job("a", time: "09:00"), b = job("b", time: "11:00"), c = job("c", time: "08:00", status: "completed")
        XCTAssertEqual(LBDayPlan.after(a, in: [a, b, c], today: today).map(\.id), ["b"])
    }

    func testProgressCountsCancelledOut() {
        let jobs = [job("a", status: "completed", price: "40"), job("b", price: "60"), job("c", status: "cancelled", price: "99"),
                    job("d", date: "2026-12-31", price: "10")]
        let p = LBDayPlan.progress(jobs, today: today)
        XCTAssertEqual(p, LBDayPlan.Progress(done: 1, total: 2, earned: 40, expected: 100))
        XCTAssertEqual(p.fraction, 0.5)
        XCTAssertFalse(p.isFinished)
        XCTAssertEqual(LBDayPlan.progressText(p), "1 of 2 done · $40 of $100")
        let all = LBDayPlan.Progress(done: 3, total: 3, earned: 180, expected: 180)
        XCTAssertEqual(LBDayPlan.progressText(all), "All 3 done · $180")
        XCTAssertEqual(LBDayPlan.progressText(.init(done: 1, total: 1, earned: 0, expected: 0)), "Done")
        XCTAssertEqual(LBDayPlan.progressText(.init(done: 0, total: 0, earned: 0, expected: 0)), "")
        XCTAssertEqual(LBDayPlan.Progress(done: 0, total: 0, earned: 0, expected: 0).fraction, 0)
    }

    func testWhenTextCountsDownAndGoesLate() {
        let j = job("a", time: "10:00")
        XCTAssertEqual(LBDayPlan.whenText(j, now: at(6), calendar: cal), "At 10 AM")
        XCTAssertEqual(LBDayPlan.whenText(j, now: at(8, 50), calendar: cal), "In 1 h 10 min")
        XCTAssertEqual(LBDayPlan.whenText(j, now: at(9, 35), calendar: cal), "In 25 min")
        XCTAssertEqual(LBDayPlan.whenText(j, now: at(10, 5), calendar: cal), "Now")
        XCTAssertEqual(LBDayPlan.whenText(j, now: at(10, 25), calendar: cal), "25 min late")
        XCTAssertEqual(LBDayPlan.whenText(job("b"), now: at(9), calendar: cal), "Any time today")
        XCTAssertEqual(LBDayPlan.whenText(job("c", time: "10:00", status: "in-progress"), now: at(11), calendar: cal), "In progress")
    }

    func testLateOnlyForScheduledJobsPastTenMinutes() {
        let j = job("a", time: "10:00")
        XCTAssertFalse(LBDayPlan.isLate(j, now: at(10, 10), calendar: cal))
        XCTAssertTrue(LBDayPlan.isLate(j, now: at(10, 11), calendar: cal))
        XCTAssertFalse(LBDayPlan.isLate(job("b", time: "10:00", status: "in-progress"), now: at(12), calendar: cal))
        XCTAssertFalse(LBDayPlan.isLate(job("c"), now: at(23), calendar: cal))   // no time, never late
    }

    func testArrivalTextSwitchesToRunningLate() {
        let j = job("a", time: "10:00")
        XCTAssertEqual(LBDayPlan.arrivalTemplate(j, now: at(9, 45), calendar: cal)?.label, "On my way")
        XCTAssertEqual(LBDayPlan.arrivalTemplate(j, now: at(10, 30), calendar: cal)?.label, "Running late")
    }

    func testDurationAndShortWhen() {
        XCTAssertEqual(LBDayPlan.durationText(0), "0 min")
        XCTAssertEqual(LBDayPlan.durationText(60), "1 h")
        XCTAssertEqual(LBDayPlan.durationText(125), "2 h 5 min")
        XCTAssertEqual(LBDayPlan.shortWhen(job("a", "Bo Lee", date: "2026-12-31", time: "09:00"), now: at(12), calendar: cal), "Tomorrow 9 AM · Bo Lee")
        XCTAssertEqual(LBDayPlan.shortWhen(job("a", "", date: "2026-12-31"), now: at(12), calendar: cal), "Tomorrow · job")
    }

    // MARK: New job: fill from a known customer

    private func cjob(_ id: String, _ name: String, phone: String = "(205) 555-0142", date: String, service: String = "Lawn Mowing",
                      status: String = "completed", price: String = "45") -> LBJob {
        LBJob(raw: ["id": .string(id), "customer": .string(name), "phone": .string(phone), "address": .string("12 Oak St, Hoover"),
                    "date": .string(date), "status": .string(status), "service": .string(service), "price": .string(price)])
    }

    func testSuggestionsMatchNameWordsAndPhone() {
        let jobs = [cjob("a", "Ann Smith", date: "2026-11-01"), cjob("b", "Bo Lee", phone: "2055550199", date: "2026-12-01"),
                    cjob("c", "Annie Hall", phone: "", date: "2026-12-10")]
        let cs = LawnBrosLogic.customers(jobs, today: today)
        XCTAssertEqual(LBCustomerFill.suggestions("a", customers: cs), [])                        // 2 letters first
        XCTAssertEqual(LBCustomerFill.suggestions("an", customers: cs).map(\.name), ["Annie Hall", "Ann Smith"])   // newest visit first
        XCTAssertEqual(LBCustomerFill.suggestions("smi", customers: cs).map(\.name), ["Ann Smith"])  // any word
        XCTAssertEqual(LBCustomerFill.suggestions("0199", customers: cs).map(\.name), ["Bo Lee"])    // phone digits
        XCTAssertEqual(LBCustomerFill.suggestions("zz", customers: cs), [])
        XCTAssertEqual(LBCustomerFill.suggestions("an", customers: cs, limit: 1).count, 1)
    }

    func testFillUsesLatestServiceAndItsLastPaidPrice() {
        let jobs = [cjob("old", "Ann Smith", date: "2026-10-01", price: "40"),
                    cjob("paid", "Ann Smith", date: "2026-11-01", price: "45"),
                    cjob("next", "Ann Smith", date: "2027-01-05", status: "scheduled", price: ""),
                    cjob("x", "Ann Smith", date: "2027-02-01", service: "Leaf Cleanup", status: "cancelled", price: "300")]
        let c = LawnBrosLogic.customers(jobs, today: today)[0]
        let f = LBCustomerFill.fill(from: c)
        XCTAssertEqual(f, LBCustomerFill.Fill(phone: "(205) 555-0142", address: "12 Oak St, Hoover", service: "Lawn Mowing", price: "45"))
        XCTAssertEqual(LBCustomerFill.summary(c, now: at(12), calendar: cal), "Lawn Mowing $45 · 12 Oak St · last " + LawnBrosLogic.dayLabel("2026-11-01", now: at(12), calendar: cal))
    }

    // MARK: Book next visit

    func testUsualGapIsTheMedianClamped() {
        let h = [cjob("a", "Ann", date: "2026-10-01"), cjob("b", "Ann", date: "2026-10-15"), cjob("c", "Ann", date: "2026-10-29"),
                 cjob("d", "Ann", date: "2026-11-26")]
        XCTAssertEqual(LBNextVisit.usualGap(h, service: "Lawn Mowing", calendar: cal), 14)
        XCTAssertNil(LBNextVisit.usualGap(Array(h.prefix(1)), service: "Lawn Mowing", calendar: cal))
        XCTAssertEqual(LBNextVisit.usualGap([cjob("a", "Ann", date: "2026-10-01"), cjob("b", "Ann", date: "2026-10-03")], service: "Lawn Mowing", calendar: cal), 7)
        XCTAssertEqual(LBNextVisit.usualGap([cjob("a", "Ann", date: "2026-06-01"), cjob("b", "Ann", date: "2026-10-03")], service: "Lawn Mowing", calendar: cal), 42)
    }

    func testSuggestionSkipsOneTimeAndAlreadyBooked() {
        let done = cjob("a", "Ann", date: "2026-12-28")
        XCTAssertEqual(LBNextVisit.suggestion(for: done, jobs: [done], today: today, calendar: cal), "2027-01-11")   // mowing: 2 weeks
        let booked = cjob("b", "Ann", date: "2027-01-08", status: "scheduled")
        XCTAssertNil(LBNextVisit.suggestion(for: done, jobs: [done, booked], today: today, calendar: cal))
        var once = done; once.oneTime = true
        XCTAssertNil(LBNextVisit.suggestion(for: once, jobs: [once], today: today, calendar: cal))
        let wash = cjob("w", "Ann", date: "2026-12-28", service: "Pressure Washing")
        XCTAssertNil(LBNextVisit.suggestion(for: wash, jobs: [wash], today: today, calendar: cal))        // not a repeat service
        XCTAssertNil(LBNextVisit.suggestion(for: booked, jobs: [booked], today: today, calendar: cal))    // not finished
        let old = cjob("o", "Ann", date: "2026-11-01")
        XCTAssertEqual(LBNextVisit.suggestion(for: old, jobs: [old], today: today, calendar: cal), "2026-12-31")   // never in the past
    }

    func testNextVisitJobKeepsCustomerServicePriceAndTime() {
        var j = cjob("a", "Ann Smith", date: "2026-12-28")
        j.time = "10:30"; j.assigned = ["braden"]; j.duration = 45; j.notes = "gate 1234"
        let n = LBNextVisit.job(after: j, on: "2027-01-11")
        XCTAssertNotEqual(n.id, j.id)
        XCTAssertEqual([n.customer, n.phone, n.address, n.service, n.priceText, n.time, n.date, n.status],
                       ["Ann Smith", "(205) 555-0142", "12 Oak St, Hoover", "Lawn Mowing", "45", "10:30", "2027-01-11", "scheduled"])
        XCTAssertEqual(n.assigned, ["braden"])
        XCTAssertEqual(n.duration, 45)
        XCTAssertEqual(n.notes, "")
    }
}
