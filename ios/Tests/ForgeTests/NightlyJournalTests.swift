import XCTest
@testable import Forge

/// Nightly journal: scheduling date math, the notification plan, the summary text and "never overwrite a manual entry".
final class NightlyJournalTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private let us = Locale(identifier: "en_US")
    private let m = NightlyJournalSettings.defaultMinutes   // 22:30

    private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    // MARK: Date math

    func testNextFireBeforeAndAfterTheTime() {
        XCTAssertEqual(NightlyJournal.nextFire(after: at(2026, 12, 26, 21), minutes: m, calendar: cal), at(2026, 12, 26, 22, 30))
        XCTAssertEqual(NightlyJournal.nextFire(after: at(2026, 12, 26, 22, 31), minutes: m, calendar: cal), at(2026, 12, 27, 22, 30))
        // Exactly at the time counts as passed.
        XCTAssertEqual(NightlyJournal.nextFire(after: at(2026, 12, 26, 22, 30), minutes: m, calendar: cal), at(2026, 12, 27, 22, 30))
    }

    func testDaylightSavingDayKeepsWallClockTime() {
        // US clocks spring forward on Mar 8, 2026: 10:30 PM stays 10:30 PM (22.5 real hours after 11 PM the night before).
        let before = at(2026, 3, 7, 23)
        let fire = NightlyJournal.nextFire(after: before, minutes: m, calendar: cal)
        let c = cal.dateComponents([.month, .day, .hour, .minute], from: fire)
        XCTAssertEqual([c.month, c.day, c.hour, c.minute], [3, 8, 22, 30])
        XCTAssertEqual(fire.timeIntervalSince(before), 22.5 * 3600, accuracy: 1)
        // Fall back (Nov 1, 2026): still 10:30 PM.
        let fall = NightlyJournal.fireDate(on: at(2026, 11, 1, 9), minutes: m, calendar: cal)
        XCTAssertEqual(cal.component(.hour, from: fall), 22)
        XCTAssertEqual(cal.component(.minute, from: fall), 30)
    }

    func testBackgroundRefreshAsksTenMinutesEarly() {
        let now = at(2026, 12, 26, 18)
        XCTAssertEqual(NightlyJournal.refreshBegin(now: now, minutes: m, writtenToday: false, calendar: cal), at(2026, 12, 26, 22, 20))
        // Already written today, or past the time: tomorrow's.
        XCTAssertEqual(NightlyJournal.refreshBegin(now: now, minutes: m, writtenToday: true, calendar: cal), at(2026, 12, 27, 22, 20))
        XCTAssertEqual(NightlyJournal.refreshBegin(now: at(2026, 12, 26, 23), minutes: m, writtenToday: false, calendar: cal), at(2026, 12, 27, 22, 20))
    }

    func testCatchUpDayAndBackgroundWindow() {
        XCTAssertEqual(NightlyJournal.catchUpDay(now: at(2026, 12, 26, 9), minutes: m, calendar: cal), at(2026, 12, 25, 0))
        XCTAssertEqual(NightlyJournal.catchUpDay(now: at(2026, 12, 26, 22, 45), minutes: m, calendar: cal), at(2026, 12, 26, 0))
        XCTAssertTrue(NightlyJournal.inBackgroundWindow(now: at(2026, 12, 26, 22, 20), minutes: m, calendar: cal))
        XCTAssertFalse(NightlyJournal.inBackgroundWindow(now: at(2026, 12, 26, 7), minutes: m, calendar: cal))
    }

    // MARK: Notifications

    func testPlanUsesSummaryOnlyForItsNight() {
        let plan = NightlyJournal.plan(now: at(2026, 12, 26, 20), minutes: m, summary: ("2026-12-26", "Today: 1 workout."), calendar: cal)
        XCTAssertEqual(plan.map(\.id), ["journal.nightly.2026-12-26", "journal.nightly.2026-12-27", "journal.nightly.2026-12-28"])
        XCTAssertEqual(plan[0].body, "Today: 1 workout.")
        XCTAssertEqual(plan[1].body, NightlyJournal.genericBody)
        XCTAssertEqual(plan[0].components.hour, 22)
        XCTAssertEqual(plan[0].components.minute, 30)
        // After tonight's time, a stale summary for today isn't used.
        let later = NightlyJournal.plan(now: at(2026, 12, 26, 23), minutes: m, summary: ("2026-12-26", "Today: 1 workout."), calendar: cal)
        XCTAssertEqual(later.first?.day, "2026-12-27")
        XCTAssertTrue(later.allSatisfy { $0.body == NightlyJournal.genericBody })
    }

    func testStaleIdsCoverThePlan() {
        let now = at(2026, 12, 26, 20)
        let stale = Set(NightlyJournal.staleIds(now: now, calendar: cal))
        for p in NightlyJournal.plan(now: now, minutes: m, summary: nil, calendar: cal) { XCTAssertTrue(stale.contains(p.id)) }
    }

    func testNotificationIdRoundTrip() {
        let d = NightlyJournal.day(fromNotificationId: NightlyJournal.notificationId(day: "2026-12-26"))
        XCTAssertEqual(d.map { LifeCoding.dayString($0) }, "2026-12-26")
        XCTAssertNil(NightlyJournal.day(fromNotificationId: "review.weekly"))
    }

    // MARK: Summary text

    func testSummaryWithEverything() {
        var f = NightlyJournal.DayFacts()
        f.workouts = 1; f.tasksDone = 3; f.shifts = 1; f.shiftHours = 6
        f.steps = 8214; f.sleepHours = 7.2; f.spent = 24.5
        XCTAssertEqual(NightlyJournal.summary(f, locale: us),
                       "Today: 1 workout, 3 tasks done and 1 shift (6 hrs). 8,214 steps, 7.2 hours of sleep and $24.50 spent.")
    }

    func testSummaryPluralsAndMissingData() {
        var f = NightlyJournal.DayFacts()
        f.workouts = 2; f.tasksDone = 1
        XCTAssertEqual(NightlyJournal.summary(f, locale: us), "Today: 2 workouts and 1 task done.")
        XCTAssertNil(NightlyJournal.summary(NightlyJournal.DayFacts(), locale: us))
        var h = NightlyJournal.DayFacts()
        h.sleepHours = 1
        XCTAssertEqual(NightlyJournal.summary(h, locale: us), "Today: 1 hour of sleep.")
    }

    func testFactsFromDigestNeverInventNumbers() {
        let digest: JSONValue = .object([
            "completed": .array([.object(["title": .string("Call Sam"), "area": .string("Tasks")]),
                                 .object(["title": .string("Shoes"), "area": .string("Orders")])]),
            "workouts": .array([.object(["title": .string("Push"), "sets": .int(18)])]),
            "health": .object([:]),
            "metrics": .array([.object(["name": .string("expense"), "value": .number(12), "unit": .string("USD")]),
                               .object(["name": .string("expense"), "value": .number(8.5), "unit": .null]),
                               .object(["name": .string("bodyweight"), "value": .number(80), "unit": .string("kg")])]),
        ])
        let f = NightlyJournal.facts(digest: digest)
        XCTAssertEqual(f.workouts, 1)
        XCTAssertEqual(f.tasksDone, 1)   // the delivered order isn't a task
        XCTAssertNil(f.steps)
        XCTAssertNil(f.sleepHours)
        XCTAssertEqual(f.spent, 20.5)
        let text = NightlyJournal.summary(f, locale: us) ?? ""
        XCTAssertFalse(text.contains("steps"))
        XCTAssertFalse(text.contains("sleep"))
        XCTAssertEqual(text, "Today: 1 workout and 1 task done. $20.50 spent.")

        let mixed: JSONValue = .object(["metrics": .array([.object(["name": .string("expense"), "value": .number(5), "unit": .string("USD")]),
                                                           .object(["name": .string("expense"), "value": .number(5), "unit": .string("EUR")])])])
        let g = NightlyJournal.facts(digest: mixed)
        XCTAssertNil(g.spent)
        XCTAssertEqual(NightlyJournal.summary(g, locale: us), "Today: 2 expenses logged.")
    }

    // MARK: Manual entries

    func testNeverOverwritesAnExistingEntry() {
        let manual = JournalEntry(id: UUID(), date: "2026-12-26", content: "My own words.", source: "manual")
        let ai = JournalEntry(id: UUID(), date: "2026-12-26", content: "Written for you.", source: "ai")
        XCTAssertFalse(NightlyJournal.shouldWrite(existing: manual))
        XCTAssertFalse(NightlyJournal.shouldWrite(existing: ai))
        XCTAssertTrue(NightlyJournal.shouldWrite(existing: nil))
    }

    // MARK: Settings

    func testSettingsDefaultsAndRoundTrip() {
        let d = NightlyJournalSettings(nil as JSONValue?)
        XCTAssertTrue(d.autoWrite)
        XCTAssertTrue(d.notify)
        XCTAssertEqual(d.minutes, 22 * 60 + 30)
        let s = NightlyJournalSettings(autoWrite: false, minutes: 21 * 60 + 5, notify: true)
        XCTAssertEqual(NightlyJournalSettings(s.json), s)
        XCTAssertEqual(s.json["time"]?.string, "21:05")
    }
}
