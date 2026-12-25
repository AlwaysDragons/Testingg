import XCTest
@testable import Forge

final class ConflictCheckerTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }
    /// Sat Dec 26 2026 at `h`:`m` Central.
    private func at(_ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: h, minute: m))!
    }
    private func reminder(_ title: String, _ date: Date) -> Reminder {
        Reminder(id: UUID(), itemId: nil, areaId: nil, title: title, notes: nil, remindAt: date, repeatRule: nil,
                 notifyMode: "app", appleReminderId: nil, syncStatus: "synced", completedAt: nil, sourceModifiedAt: nil, updatedAt: Date())
    }
    private var shift: ConflictBlock { ConflictBlock(id: "ymca", title: "YMCA", start: at(8), end: at(12), kind: .shift) }

    func testOverlapIsHalfOpen() {
        XCTAssertTrue(ConflictChecker.overlaps(at(9), at(9, 15), at(8), at(12)))
        XCTAssertFalse(ConflictChecker.overlaps(at(12), at(12, 15), at(8), at(12)))   // back-to-back
        XCTAssertFalse(ConflictChecker.overlaps(at(7, 45), at(8), at(8), at(12)))     // ends as the shift starts
        XCTAssertTrue(ConflictChecker.overlaps(at(7, 50), at(8, 5), at(8), at(12)))
    }

    func testFourRemindersDuringShift() {
        let rs = (0..<4).map { reminder("R\($0)", at(9)) } + [reminder("After", at(12)), reminder("Before", at(7, 45))]
        let items = rs.compactMap(ConflictChecker.candidate(reminder:))
        let c = ConflictChecker.conflicts(items: items, events: [shift])
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].reminderIds.count, 4)
        XCTAssertEqual(ConflictChecker.summary(c[0], calendar: cal), "4 reminders during YMCA shift (Sat 8 AM–12 PM)")
    }

    func testDoneRemindersAndAllDayEventsIgnored() {
        var done = reminder("Done", at(9))
        done.completedAt = Date()
        XCTAssertNil(ConflictChecker.candidate(reminder: done))
        let allDay = CalEvent(id: "x", title: "Holiday", start: at(0), end: at(23), isAllDay: true, calendarTitle: "", colorHex: nil)
        XCTAssertNil(ConflictChecker.block(allDay, isShift: false))
    }

    func testJobUsesItsDurationAtLeastAnHour() {
        let job = ConflictChecker.candidate(jobId: "j", title: "Smith", start: at(11, 30), minutes: 30)!
        XCTAssertEqual(job.end, at(12, 30))
        XCTAssertEqual(ConflictChecker.blocks(overlapping: job, in: [shift]).map(\.id), ["ymca"])
        let late = ConflictChecker.candidate(jobId: "k", title: "Jones", start: at(12), minutes: 90)!
        XCTAssertTrue(ConflictChecker.blocks(overlapping: late, in: [shift]).isEmpty)
    }

    func testMovePlanGoesToFirstFreeSlotAfter() {
        let lunch = ConflictBlock(id: "lunch", title: "Lunch with Jake", start: at(12), end: at(13), kind: .event)
        let rs = [reminder("A", at(9)), reminder("B", at(10, 30))]
        let c = ConflictChecker.conflicts(items: rs.compactMap(ConflictChecker.candidate(reminder:)), events: [shift, lunch])[0]
        let plan = ConflictChecker.movePlan(c, blocks: [shift, lunch])
        XCTAssertEqual(plan.count, 2)
        XCTAssertTrue(plan.allSatisfy { $0.to == at(13) })   // 12 is taken by lunch, so 1 PM
        XCTAssertEqual(ConflictChecker.whenText(at(13), sameDayAs: at(8), calendar: cal), "1 PM")
    }

    func testUndoRestoresOldTimes() {
        let rs = [reminder("A", at(9)), reminder("B", at(10, 30))]
        let c = ConflictChecker.conflicts(items: rs.compactMap(ConflictChecker.candidate(reminder:)), events: [shift])[0]
        let plan = ConflictChecker.movePlan(c, blocks: [shift])
        let back = ConflictChecker.undoPlan(plan)
        XCTAssertEqual(back.map(\.to), [at(9), at(10, 30)])
        XCTAssertEqual(back.map(\.reminderId), rs.map(\.id))
    }

    func testKindsAndLabels() {
        XCTAssertEqual(ConflictChecker.kind(title: "ENG 101", isShift: false), .classSession)
        XCTAssertEqual(ConflictChecker.kind(title: "Dentist", isShift: false), .event)
        XCTAssertEqual(ConflictChecker.blockLabel(shift), "YMCA shift")
        XCTAssertEqual(ConflictChecker.blockLabel(ConflictBlock(id: "s", title: "Lifeguard shift", start: at(8), end: at(9), kind: .shift)), "Lifeguard shift")
    }
}
