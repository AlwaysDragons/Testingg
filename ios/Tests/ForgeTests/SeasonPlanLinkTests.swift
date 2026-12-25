import XCTest
@testable import Forge

/// Season plan ↔ reminder matching, the date pick, and the one-record mirror.
final class SeasonPlanLinkTests: XCTestCase {
    private let lawnBros = UUID()
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }
    private func day(_ m: Int, _ d: Int, _ h: Int = 0) -> Date { cal.date(from: DateComponents(year: 2027, month: m, day: d, hour: h))! }

    private func reminder(_ title: String, _ at: Date, area: UUID? = nil) -> Reminder {
        Reminder(id: UUID(), itemId: nil, areaId: area, title: title, notes: nil, remindAt: at, repeatRule: nil,
                 notifyMode: "app", appleReminderId: nil, syncStatus: "synced", completedAt: nil, sourceModifiedAt: nil, updatedAt: Date())
    }
    private func item(_ title: String, area: UUID) -> Item {
        Item(id: UUID(), areaId: area, parentId: nil, title: title, status: "not_started", progress: 0, priority: 0,
             dueDate: Date(), recurrence: nil, tags: [], data: .object([:]), completedAt: nil, createdAt: Date(), updatedAt: Date())
    }
    private func task(_ date: String, _ title: String) -> DuplicateFinder.SeasonTask {
        DuplicateFinder.SeasonTask(key: date + title, title: title, date: LawnBrosLogic.date(fromDay: date, calendar: cal))
    }

    func testMatchesRealSeasonTasksToTheirReminders() {
        let lock = reminder("Bros: 'Lock in your 2027 spot' text to mowing customers", day(1, 12), area: lawnBros)
        let realtor = reminder("Bros: Realtor outreach emails (10 agents)", day(1, 19), area: lawnBros)
        let prices = reminder("Bros: Set 2027 mowing prices", day(1, 4), area: lawnBros)
        let other = reminder("Jeff State: order final transcript", day(1, 5))
        let realtorItem = item("Realtor outreach", area: lawnBros)
        let tasks = [task("2027-01-11", "\"Lock in your 2027 spot\" text"), task("2027-01-13", "Realtor outreach"), task("2027-01-04", "Set 2027 prices")]
        let ps = SeasonPlanMatcher.proposals(tasks: tasks, reminders: [lock, realtor, prices, other], items: [realtorItem],
                                             lawnBrosAreaId: lawnBros, linked: [:])
        XCTAssertEqual(ps.count, 3)
        XCTAssertEqual(ps.first { $0.taskTitle == "Realtor outreach" }?.reminder.id, realtor.id)
        XCTAssertEqual(ps.first { $0.taskTitle == "Realtor outreach" }?.extraItems.map(\.id), [realtorItem.id])
        XCTAssertEqual(ps.first { $0.taskTitle.contains("Lock in") }?.reminder.id, lock.id)
        XCTAssertTrue(ps.first { $0.taskTitle.contains("Lock in") }!.datesDiffer)
        XCTAssertFalse(ps.contains { $0.reminder.id == other.id })
    }

    func testLinkedTasksAndRemindersAreNotProposedAgain() {
        let r = reminder("Bros: Realtor outreach emails", day(1, 19), area: lawnBros)
        let t = task("2027-01-13", "Realtor outreach")
        XCTAssertTrue(SeasonPlanMatcher.proposals(tasks: [t], reminders: [r], items: [], lawnBrosAreaId: lawnBros, linked: [r.id: t.key]).isEmpty)
    }

    func testEachReminderUsedOnce() {
        let r = reminder("Bros: Review backlog text + order magnets/shirts/gear", day(1, 5), area: lawnBros)
        let ps = SeasonPlanMatcher.proposals(tasks: [task("2026-11-23", "Review backlog text"), task("2026-11-23", "Order gear, magnets, shirts")],
                                             reminders: [r], items: [], lawnBrosAreaId: lawnBros, linked: [:])
        XCTAssertEqual(ps.count, 1)
    }

    func testApplyPlanDateChoices() {
        let r = reminder("Bros: Realtor outreach emails", day(1, 19, 9), area: lawnBros)
        let p = SeasonPlanMatcher.Proposal(taskKey: "k", taskTitle: "Realtor outreach", taskDate: day(1, 13), reminder: r,
                                           extraReminders: [reminder("Bros: realtor outreach", day(1, 12), area: lawnBros)], extraItems: [])
        XCTAssertNil(SeasonPlanMatcher.plan(p, choice: .reminder, deleteExtras: false, calendar: cal).newRemindAt)
        XCTAssertEqual(SeasonPlanMatcher.plan(p, choice: .season, deleteExtras: false, calendar: cal).newRemindAt, day(1, 13, 9))   // keeps 9 AM
        XCTAssertEqual(SeasonPlanMatcher.plan(p, choice: .custom(day(1, 15, 14)), deleteExtras: false, calendar: cal).newRemindAt, day(1, 15, 14))
        XCTAssertTrue(SeasonPlanMatcher.plan(p, choice: .reminder, deleteExtras: false, calendar: cal).deleteReminderIds.isEmpty)   // never without asking
        XCTAssertEqual(SeasonPlanMatcher.plan(p, choice: .reminder, deleteExtras: true, calendar: cal).deleteReminderIds, p.extraReminders.map(\.id))
    }

    func testLinkedTaskTakesReminderDateButKeepsItsKey() {
        let plan = [LBSeasonTask(date: "2027-01-11", brand: "lb", title: "Lock in", detail: ""),
                    LBSeasonTask(date: "2027-01-12", brand: "lb", title: "Other", detail: "")]
        let key = plan[0].key
        let out = SeasonLinkDates.applied(plan, overrides: [key: "2027-01-14"])
        XCTAssertEqual(out.map(\.title), ["Other", "Lock in"])
        XCTAssertEqual(out[1].date, "2027-01-14")
        XCTAssertEqual(out[1].key, key)
        XCTAssertEqual(SeasonLinkDates.applied(plan, overrides: [:]), plan)
    }

    func testMirrorDoneState() {
        XCTAssertEqual(SeasonPlanMatcher.mirror(reminderDone: true, taskDone: false, last: nil), .completeTask)
        XCTAssertEqual(SeasonPlanMatcher.mirror(reminderDone: false, taskDone: true, last: nil), .completeReminder)
        XCTAssertEqual(SeasonPlanMatcher.mirror(reminderDone: false, taskDone: true, last: true), .reopenTask)       // reminder reopened
        XCTAssertEqual(SeasonPlanMatcher.mirror(reminderDone: false, taskDone: true, last: false), .completeReminder) // task checked off
        XCTAssertEqual(SeasonPlanMatcher.mirror(reminderDone: true, taskDone: false, last: true), .reopenReminder)   // task unchecked
        XCTAssertEqual(SeasonPlanMatcher.mirror(reminderDone: true, taskDone: true, last: false), .none)
    }

    func testCloudCopyRoundTrips() {
        let links = [UUID(): "2027-01-13Realtor outreach"]
        XCTAssertEqual(SeasonPlanMatcher.decode(SeasonPlanMatcher.encode(links)), links)
        XCTAssertTrue(SeasonPlanMatcher.decode(nil).isEmpty)
    }
}
