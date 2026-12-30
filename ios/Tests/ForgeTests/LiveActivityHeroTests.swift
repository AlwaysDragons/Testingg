import XCTest
@testable import Forge

/// The restyled Live Activities: headline / secondary / strip words, Next up selection and the Lawn Bros
/// job card's start / stop / next-job decisions, and the new Settings switches' defaults.
final class LiveActivityHeroTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func date(_ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: h, minute: m))!
    }

    // MARK: Shift

    func testShiftHeadlineSecondaryStrip() {
        XCTAssertEqual(LiveActivityText.shiftHeadline(phase: .running, earned: 15.456, pay: 47.4), "Earning $15.46")
        XCTAssertEqual(LiveActivityText.shiftHeadline(phase: .over, earned: 10, pay: 47.4), "Earned $47.40")
        XCTAssertEqual(LiveActivityText.shiftHeadline(phase: .upcoming, earned: 0, pay: 47.4), "Starts in")
        XCTAssertEqual(LiveActivityText.shiftHeadline(phase: .running, earned: -3, pay: 47.4), "Earning $0.00")
        XCTAssertEqual(LiveActivityText.shiftHeadline(phase: .running, earned: .nan, pay: 47.4), "Earning $0.00")

        let running = LiveActivityText.shiftSecondary(phase: .running, start: date(9), end: date(12), calendar: cal)
        XCTAssertEqual(running, .init(lead: "Ends ", bold: "12:00 PM"))
        XCTAssertEqual(running.plain, "Ends 12:00 PM")
        XCTAssertEqual(LiveActivityText.shiftSecondary(phase: .upcoming, start: date(9), end: date(12), calendar: cal).bold, "9:00 AM–12:00 PM")
        XCTAssertEqual(LiveActivityText.shiftSecondary(phase: .over, start: date(9), end: date(12), calendar: cal).plain, "Ended 12:00 PM")

        XCTAssertEqual(LiveActivityText.shiftStrip(phase: .running, earned: 15.46, pay: 47.4, asOf: date(9, 18), calendar: cal),
                       "$15.46 of $47.40 · as of 9:18 AM")
        XCTAssertEqual(LiveActivityText.shiftStrip(phase: .upcoming, earned: 0, pay: 47.4, asOf: date(8), calendar: cal), "$47.40 est. for this shift")
        XCTAssertEqual(LiveActivityText.shiftStrip(phase: .over, earned: 47.4, pay: 47.4, asOf: date(12), calendar: cal), "Shift done · $47.40 est.")
    }

    // MARK: Workout

    func testWorkoutWords() {
        XCTAssertEqual(LiveActivityText.workoutHeadline(resting: true, setText: "140 × 10", setLabel: "Set 2 of 3", setsDone: 1, totalSets: 3), "Rest")
        XCTAssertEqual(LiveActivityText.workoutHeadline(resting: false, setText: "140 × 10", setLabel: "Set 2 of 3", setsDone: 1, totalSets: 3), "140 × 10")
        XCTAssertEqual(LiveActivityText.workoutHeadline(resting: false, setText: "  ", setLabel: "Set 2 of 3", setsDone: 1, totalSets: 3), "Set 2 of 3")
        XCTAssertEqual(LiveActivityText.workoutHeadline(resting: false, setText: nil, setLabel: nil, setsDone: 3, totalSets: 12), "3/12 sets")

        XCTAssertEqual(LiveActivityText.workoutSecondary(exercise: "Bench Press", setLabel: "Set 2 of 3", resting: false, setText: "140 × 10").plain,
                       "Bench Press · Set 2 of 3")
        XCTAssertEqual(LiveActivityText.workoutSecondary(exercise: "Bench Press", setLabel: "Set 2 of 3", resting: true, setText: "140 × 10"),
                       .init(lead: "Bench Press · next ", bold: "140 × 10"))
        XCTAssertEqual(LiveActivityText.workoutSecondary(exercise: nil, setLabel: nil, resting: false, setText: nil).plain, "Workout in progress")

        XCTAssertEqual(LiveActivityText.workoutStrip(setsDone: 3, totalSets: 12, title: "Push day"), "3/12 sets · Push day")
        XCTAssertEqual(LiveActivityText.workoutStrip(setsDone: 3, totalSets: 12, title: " "), "3/12 sets")
    }

    // MARK: Focus

    func testFocusWords() {
        XCTAssertEqual(LiveActivityText.focusHeadline(paused: false, endsAt: date(10, 25), now: date(10)), "Focus")
        XCTAssertEqual(LiveActivityText.focusHeadline(paused: true, endsAt: date(10, 25), now: date(10)), "Paused")
        XCTAssertEqual(LiveActivityText.focusHeadline(paused: false, endsAt: date(10, 25), now: date(10, 25)), "Done")
        XCTAssertEqual(LiveActivityText.focusSecondary(endsAt: date(10, 25), minutes: 25, now: date(10), calendar: cal).plain, "Ends 10:25 AM · 25 min")
        XCTAssertEqual(LiveActivityText.focusSecondary(endsAt: date(10, 25), minutes: 25, now: date(11), calendar: cal).plain, "Done at 10:25 AM · 25 min")
        XCTAssertEqual(LiveActivityText.focusStrip(areaName: "School", endsAt: date(10, 25), minutes: 25, calendar: cal), "Started 10:00 AM · logs to School")
        XCTAssertEqual(LiveActivityText.focusStrip(areaName: "", endsAt: date(10, 25), minutes: 0, calendar: cal), "Started 10:24 AM")
    }

    // MARK: Lawn Bros job

    func testLawnJobWords() {
        XCTAssertEqual(LiveActivityText.lawnJobHeadline(customer: "Dave", service: "Lawn Mowing"), "Dave · Lawn Mowing")
        XCTAssertEqual(LiveActivityText.lawnJobHeadline(customer: " ", service: "Mulch"), "Mulch")
        XCTAssertEqual(LiveActivityText.lawnJobHeadline(customer: "", service: ""), "Lawn Bros job")
        XCTAssertEqual(LiveActivityText.lawnJobSecondary(startedAt: date(9, 5), price: 45, calendar: cal).plain, "Started 9:05 AM · $45")
        XCTAssertEqual(LiveActivityText.lawnJobSecondary(startedAt: date(9, 5), price: 0, calendar: cal).plain, "Started 9:05 AM")
        XCTAssertEqual(LiveActivityText.lawnNextLine(name: "Sarah", timeLabel: "10:30 AM"), "Next: Sarah · 10:30 AM")
        XCTAssertEqual(LiveActivityText.lawnNextLine(name: "Sarah", timeLabel: ""), "Next: Sarah")
        XCTAssertEqual(LiveActivityText.lawnNextLine(name: nil, timeLabel: "10:30 AM"), "Last job today")
    }

    func testLawnNextJobPicksNextOpenAfterCurrent() {
        let stops: [LawnJobActivityLogic.Stop] = [
            .init(id: "a", firstName: "Ann", timeLabel: "8 AM", isOpen: false),
            .init(id: "b", firstName: "Dave", timeLabel: "9 AM", isOpen: true),
            .init(id: "c", firstName: "Cy", timeLabel: "10 AM", isOpen: false),
            .init(id: "d", firstName: "Sarah", timeLabel: "10:30 AM", isOpen: true),
            .init(id: "e", firstName: "Eve", timeLabel: "1 PM", isOpen: true),
        ]
        XCTAssertEqual(LawnJobActivityLogic.nextLine(stops, current: "b"), "Next: Sarah · 10:30 AM")
        // Timing the last one: an earlier job still open comes next.
        XCTAssertEqual(LawnJobActivityLogic.nextLine(stops, current: "e"), "Next: Dave · 9 AM")
        // A job not on today's list: today's first open job.
        XCTAssertEqual(LawnJobActivityLogic.nextLine(stops, current: "zz"), "Next: Dave · 9 AM")
        XCTAssertEqual(LawnJobActivityLogic.nextLine([stops[1]], current: "b"), "Last job today")
        XCTAssertEqual(LawnJobActivityLogic.nextLine([], current: "b"), "Last job today")
    }

    func testLawnJobStartStopDecision() {
        typealias L = LawnJobActivityLogic
        XCTAssertEqual(L.action(newStatus: "in-progress", jobId: "a", runningJobId: nil, autoStart: true), .start)
        XCTAssertEqual(L.action(newStatus: "in-progress", jobId: "a", runningJobId: nil, autoStart: false), .none)
        XCTAssertEqual(L.action(newStatus: "in-progress", jobId: "a", runningJobId: "a", autoStart: true), .none)
        XCTAssertEqual(L.action(newStatus: "in-progress", jobId: "a", runningJobId: "b", autoStart: true), .start)
        XCTAssertEqual(L.action(newStatus: "completed", jobId: "a", runningJobId: "a", autoStart: false), .stop)
        XCTAssertEqual(L.action(newStatus: "cancelled", jobId: "a", runningJobId: "a", autoStart: false), .stop)
        // Another job finished: the running timer keeps going.
        XCTAssertEqual(L.action(newStatus: "completed", jobId: "b", runningJobId: "a", autoStart: true), .none)
        XCTAssertEqual(L.action(newStatus: "scheduled", jobId: "a", runningJobId: "a", autoStart: true), .none)
    }

    // MARK: Next up

    private func event(_ id: String, start: Date, minutes: Double = 45, allDay: Bool = false) -> EventActivityLogic.Candidate {
        .init(id: id, title: "Dentist", start: start, end: start.addingTimeInterval(minutes * 60), isAllDay: allDay,
              location: "Main St", calendarTitle: "Home", colorHex: nil)
    }

    private func reminder(_ id: String, at: Date?, done: Bool = false, locked: Bool = false, title: String = "Call Mom") -> NextUpLogic.ReminderInput {
        .init(id: id, title: title, remindAt: at, isDone: done, areaName: "Family", colorHex: "#FF8800", isLocked: locked)
    }

    func testNextUpWindowIsAnHourAndEndsAtStart() {
        let start = date(14, 30)
        XCTAssertFalse(NextUpLogic.inWindow(start: start, now: date(13, 29)))
        XCTAssertTrue(NextUpLogic.inWindow(start: start, now: date(13, 30)))
        XCTAssertTrue(NextUpLogic.inWindow(start: start, now: date(14, 29)))
        XCTAssertFalse(NextUpLogic.inWindow(start: start, now: date(14, 30)))
    }

    func testNextUpPicksSoonestEventOrReminder() {
        let now = date(14, 12)
        let events = NextUpLogic.items(events: [event("dentist", start: date(14, 30)), event("allday", start: date(14, 20), allDay: true),
                                                event("shift", start: date(14, 15)), event("late", start: date(16))],
                                       shiftStarts: [date(14, 15)])
        XCTAssertEqual(events.map(\.id), ["dentist", "late"])
        let reminders = NextUpLogic.items(reminders: [reminder("r1", at: date(14, 25)), reminder("done", at: date(14, 13), done: true),
                                                      reminder("locked", at: date(14, 14), locked: true), reminder("untimed", at: nil),
                                                      reminder("blank", at: date(14, 14), title: "  ")])
        XCTAssertEqual(reminders.map(\.id), ["reminder:r1"])
        XCTAssertEqual(reminders.first?.end, nil)
        XCTAssertEqual(reminders.first?.sourceTitle, "Family")

        XCTAssertEqual(NextUpLogic.pick(events + reminders, now: now)?.id, "reminder:r1")
        XCTAssertEqual(NextUpLogic.pick(events, now: now)?.id, "dentist")
        // Same minute: the event wins.
        let same = NextUpLogic.items(reminders: [reminder("r2", at: date(14, 30))])
        XCTAssertEqual(NextUpLogic.pick(same + events, now: now)?.id, "dentist")
        // Nothing within the hour, or switched off: end.
        XCTAssertNil(NextUpLogic.pick(events, now: date(9)))
        XCTAssertEqual(NextUpLogic.decide(events, enabled: false, now: now), .endAll)
        XCTAssertEqual(NextUpLogic.decide(events, enabled: true, now: date(14, 30)), .endAll)   // started: gone
        XCTAssertEqual(NextUpLogic.decide(events, enabled: true, now: date(15)), .show(events[1]))
        XCTAssertEqual(NextUpLogic.decide(events, enabled: true, now: date(16)), .endAll)
    }

    func testNextUpSentence() {
        XCTAssertEqual(LiveActivityText.nextUpSentence(title: "Dentist", start: date(14, 30), end: date(15, 15), now: date(14, 12), calendar: cal),
                       "Dentist in 18 min · 2:30–3:15 PM")
        XCTAssertEqual(LiveActivityText.nextUpSentence(title: "Call Mom", start: date(14, 30), end: nil, now: date(14, 29), calendar: cal),
                       "Call Mom in 1 min · 2:30 PM")
        XCTAssertEqual(LiveActivityText.nextUpSentence(title: " ", start: date(12, 30), end: date(13), now: date(11, 30), calendar: cal),
                       "Next up in 1 hr · 12:30–1:00 PM")
        XCTAssertEqual(LiveActivityText.minutesUntil(date(14, 30), now: date(14, 29).addingTimeInterval(30)), 1)
        XCTAssertEqual(LiveActivityText.minutesUntil(date(14, 30), now: date(14, 31)), 0)
        XCTAssertEqual(LiveActivityText.inMinutes(0), "now")
        XCTAssertEqual(LiveActivityText.inMinutes(65), "in 1 hr 5 min")
        XCTAssertEqual(LiveActivityText.nextUpTime(start: date(14, 30), end: date(14, 30), calendar: cal), "2:30 PM")
        XCTAssertEqual(LiveActivityText.nextUpStrip(location: "Main St", source: "Home", isReminder: false), "Main St · Home")
        XCTAssertEqual(LiveActivityText.nextUpStrip(location: nil, source: " ", isReminder: true), "Reminder")
        XCTAssertEqual(LiveActivityText.nextUpStrip(location: "", source: "", isReminder: false), "Event")
    }

    // MARK: Settings

    func testNewSwitchDefaults() {
        let d = UserDefaults(suiteName: "LiveActivityHeroTests")!
        d.removePersistentDomain(forName: "LiveActivityHeroTests")
        XCTAssertTrue(LiveActivityPrefs.isOn(.lawnJob, defaults: d))     // the job timer card existed before: stays on
        XCTAssertFalse(LiveActivityPrefs.isOn(.nextEvent, defaults: d))  // Next up is new behavior: off
        XCTAssertFalse(LiveActivityPrefs.lawnJobAutoStart(defaults: d))  // auto-start is new: off
        LiveActivityPrefs.setLawnJobAutoStart(true, defaults: d)
        XCTAssertTrue(LiveActivityPrefs.lawnJobAutoStart(defaults: d))
        XCTAssertEqual(LiveActivityKind.nextEvent.title, "Next up")
        for k in LiveActivityKind.allCases { XCTAssertFalse(k.detail.isEmpty, k.rawValue); XCTAssertFalse(k.symbol.isEmpty, k.rawValue) }
        d.removePersistentDomain(forName: "LiveActivityHeroTests")
    }
}
