import XCTest
@testable import Forge

/// Siri / Shortcuts helpers: loose name matching, the Lawn Bros job pick and route line, gym and calendar answers.
final class SiriIntentsTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // MARK: Name matching

    private let names = ["Jake Miller", "Daniel Ortiz", "Danielle Park", "Mrs. O'Neal", "José Ramírez", "Ryder"]

    private func best(_ q: String) -> SiriNameMatch.Outcome<String> { SiriNameMatch.best(q, in: names, name: { $0 }) }

    func testNormalizeFoldsCaseAccentsPossessivesAndPunctuation() {
        XCTAssertEqual(SiriNameMatch.normalize("  José   Ramírez "), "jose ramirez")
        XCTAssertEqual(SiriNameMatch.normalize("Daniel's"), "daniel")
        XCTAssertEqual(SiriNameMatch.normalize("Mrs. O'Neal"), "mrs o neal")
    }

    func testExactAndWholeWordMatchesAreStrong() {
        guard case .match(let a, .exact) = best("daniel ortiz") else { return XCTFail("exact") }
        XCTAssertEqual(a, "Daniel Ortiz")
        guard case .match(let b, .word) = best("Jake") else { return XCTFail("first name") }
        XCTAssertEqual(b, "Jake Miller")
        guard case .match(let c, .word) = best("jose") else { return XCTFail("accent") }
        XCTAssertEqual(c, "José Ramírez")
        XCTAssertTrue(SiriNameMatch.Strength.word.isStrong)
        XCTAssertFalse(SiriNameMatch.Strength.weak.isStrong)
    }

    func testWholeWordBeatsPrefixSoDanielIsNotAmbiguousWithDanielle() {
        guard case .match(let n, .word) = best("Daniel") else { return XCTFail("Daniel") }
        XCTAssertEqual(n, "Daniel Ortiz")
    }

    func testSharedPrefixIsAmbiguous() {
        guard case .ambiguous(let list) = best("dan") else { return XCTFail("dan") }
        XCTAssertEqual(Set(list), ["Daniel Ortiz", "Danielle Park"])
    }

    func testMisheardNameIsWeak() {
        guard case .match(let n, .weak) = best("Jayke") else { return XCTFail("Jayke") }
        XCTAssertEqual(n, "Jake Miller")
        guard case .match(let r, .weak) = best("Rider") else { return XCTFail("Rider") }
        XCTAssertEqual(r, "Ryder")
    }

    func testShortOrUnrelatedNamesDontMatch() {
        guard case .none = best("Sam") else { return XCTFail("Sam") }
        guard case .none = best("d") else { return XCTFail("one letter") }
        guard case .none = best("   ") else { return XCTFail("blank") }
        XCTAssertNil(SiriNameMatch.strength("Bob", "Rob"))   // 3 letters: no spelling slack
    }

    func testRankedPutsBestFirstAndDropsNonMatches() {
        XCTAssertEqual(SiriNameMatch.ranked("daniel", in: names, name: { $0 }), ["Daniel Ortiz", "Danielle Park"])
        XCTAssertEqual(SiriNameMatch.ranked("zzz", in: names, name: { $0 }), [])
    }

    func testPick() {
        guard case .use = SiriNameMatch.pick("Jake", in: names, name: { $0 }) else { return XCTFail("use") }
        guard case .confirm = SiriNameMatch.pick("Jayke", in: names, name: { $0 }) else { return XCTFail("confirm") }
        guard case .ask = SiriNameMatch.pick("dan", in: names, name: { $0 }) else { return XCTFail("ask") }
        guard case .new = SiriNameMatch.pick("Marcus", in: names, name: { $0 }) else { return XCTFail("new") }
    }

    func testDistance() {
        XCTAssertEqual(SiriNameMatch.distance("kitten", "sitting"), 3)
        XCTAssertEqual(SiriNameMatch.distance("", "abc"), 3)
        XCTAssertEqual(SiriNameMatch.distance("same", "same"), 0)
    }

    func testSpeech() {
        XCTAssertEqual(SiriSpeech.list([]), "")
        XCTAssertEqual(SiriSpeech.list(["a"]), "a")
        XCTAssertEqual(SiriSpeech.list(["a", "b"]), "a and b")
        XCTAssertEqual(SiriSpeech.list(["a", "b", "c"]), "a, b and c")
        XCTAssertEqual(SiriSpeech.count(1, "job"), "1 job")
        XCTAssertEqual(SiriSpeech.count(3, "job"), "3 jobs")
        XCTAssertEqual(SiriSpeech.titleCased("daniel mcKenzie"), "Daniel McKenzie")
    }

    // MARK: Lawn Bros

    func testEveryServiceSavesAsALawnBrosServiceName() {
        for s in SiriLawnService.allCases { XCTAssertTrue(LBConst.services.contains(s.sheetName), s.rawValue) }
        XCTAssertEqual(SiriLawnService.mowing.sheetName, "Lawn Mowing")
        XCTAssertEqual(SiriLawnService.pineStraw.sheetName, "Pine Straw & Mulch")
    }

    private func job(_ id: String, _ customer: String, _ date: String, _ time: String, status: String = "scheduled",
                     service: String = "Lawn Mowing", address: String = "") -> LBJob {
        LBJob(raw: ["id": .string(id), "customer": .string(customer), "date": .string(date), "time": .string(time),
                    "status": .string(status), "service": .string(service), "address": .string(address)])
    }

    func testNextJobPrefersTimerThenInProgressThenFirstScheduled() {
        let jobs = [job("a", "Ann", "2026-12-25", "09:00", status: "completed"),
                    job("b", "Bo", "2026-12-25", "13:00"),
                    job("c", "Cy", "2026-12-25", "11:00"),
                    job("d", "Di", "2026-12-26", "08:00")]
        XCTAssertEqual(SiriLawnPlan.nextJob(jobs, today: "2026-12-25", running: nil)?.id, "c")
        XCTAssertEqual(SiriLawnPlan.nextJob(jobs, today: "2026-12-25", running: "b")?.id, "b")
        XCTAssertEqual(SiriLawnPlan.nextJob(jobs, today: "2026-12-25", running: "a")?.id, "c")   // done job isn't picked
        var busy = jobs
        busy[1].status = "in-progress"
        XCTAssertEqual(SiriLawnPlan.nextJob(busy, today: "2026-12-25", running: nil)?.id, "b")
        XCTAssertNil(SiriLawnPlan.nextJob(jobs, today: "2026-12-27", running: nil))
    }

    func testRouteLineInTimeOrderWithAddresses() {
        let jobs = [job("b", "Bo Smith", "2026-12-25", "13:00", address: "40 Elm St, Hoover, AL"),
                    job("a", "Ann Lee", "2026-12-25", "09:30", status: "completed", service: "Leaf Removal"),
                    job("x", "Cancelled", "2026-12-25", "10:00", status: "cancelled")]
        XCTAssertEqual(SiriLawnPlan.routeLine(jobs, today: "2026-12-25"),
                       "2 jobs today, 1 left: 9:30 AM Ann, Leaf Removal, done; 1 PM Bo, Lawn Mowing, 40 Elm St.")
        XCTAssertEqual(SiriLawnPlan.routeLine(jobs, today: "2026-12-26"), "No Lawn Bros jobs today.")
    }

    func testJobLine() {
        let now = date(2026, 12, 25)
        XCTAssertEqual(SiriLawnPlan.jobLine(customer: "Daniel Ortiz", service: "Lawn Mowing", day: "2026-12-26", price: 45, now: now, calendar: cal),
                       "Lawn Mowing for Daniel Ortiz tomorrow for $45")
        XCTAssertEqual(SiriLawnPlan.jobLine(customer: "Ann", service: "Other", day: "2026-12-25", price: nil, now: now, calendar: cal),
                       "Other for Ann today")
    }

    func testMinutesText() {
        XCTAssertEqual(SiriLawnPlan.minutesText(42 * 60), "42 min")
        XCTAssertEqual(SiriLawnPlan.minutesText(65 * 60), "1 hr 5 min")
        XCTAssertEqual(SiriLawnPlan.minutesText(120 * 60), "2 hr")
    }

    // MARK: Health, gym, calendar

    func testWeightPlausibility() {
        XCTAssertTrue(SiriWeightUnit.lb.isPlausible(182.4))
        XCTAssertFalse(SiriWeightUnit.lb.isPlausible(18))
        XCTAssertFalse(SiriWeightUnit.lb.isPlausible(1824))
        XCTAssertTrue(SiriWeightUnit.kg.isPlausible(82))
        XCTAssertFalse(SiriWeightUnit.kg.isPlausible(.nan))
    }

    private func gym(focus: String? = "Push", training: Bool = true, trained: Bool = false, week: Int = 2, target: Int? = 4) -> WidgetSnapshot.Gym {
        WidgetSnapshot.Gym(focus: focus, isTrainingDay: training, trainedToday: trained, doneTitle: trained ? "Push A" : nil,
                           lastWorkout: nil, lastTitle: nil, thisWeek: week, target: target)
    }

    func testNextWorkoutText() {
        let now = date(2026, 12, 25, 10)
        XCTAssertEqual(SiriGymText.next(gym(), updated: now, now: now, calendar: cal), "Push day today.")
        XCTAssertEqual(SiriGymText.next(gym(training: false), updated: now, now: now, calendar: cal), "Rest day today.")
        XCTAssertEqual(SiriGymText.next(gym(trained: true), updated: now, now: now, calendar: cal), "You've trained today: Push A. Rest up for the next one.")
        XCTAssertEqual(SiriGymText.next(gym(), updated: date(2026, 12, 24), now: now, calendar: cal), SiriGymText.stale)
        XCTAssertEqual(SiriGymText.next(nil, updated: nil, now: now, calendar: cal), SiriGymText.stale)
    }

    func testGymWeekText() {
        let now = date(2026, 12, 25, 10)
        XCTAssertEqual(SiriGymText.week(gym(), updated: now, now: now, calendar: cal), "2 of 4 workouts this week.")
        XCTAssertEqual(SiriGymText.week(gym(week: 1, target: nil), updated: now, now: now, calendar: cal), "1 workout this week.")
    }

    func testDayEvents() {
        let now = date(2026, 12, 25, 12)
        func ev(_ t: String, _ s: Date, _ e: Date, allDay: Bool = false) -> CalEvent {
            CalEvent(id: t, title: t, start: s, end: e, isAllDay: allDay, calendarTitle: "", colorHex: nil)
        }
        XCTAssertEqual(SiriDayText.events([], now: now), "Nothing on your calendar today.")
        let past = ev("Breakfast", date(2026, 12, 25, 8), date(2026, 12, 25, 9))
        XCTAssertEqual(SiriDayText.events([past], now: now), "Nothing else on your calendar today.")
        let text = SiriDayText.events([past, ev("Christmas", date(2026, 12, 25, 0), date(2026, 12, 26, 0), allDay: true),
                                       ev("Lunch", date(2026, 12, 25, 11, 30), date(2026, 12, 25, 12, 30))], now: now)
        XCTAssertTrue(text.hasPrefix("2 events left today: all day Christmas, now Lunch"), text)
    }
}
