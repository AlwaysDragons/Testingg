import XCTest
@testable import Forge

/// Check-in day boundaries and the optimistic habit tap.
final class EverydayOvernightTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!
    }

    func testLateNightCheckinIsLastEvening() {
        XCTAssertEqual(EverydayStore.currentType(now: date(24, 1), calendar: cal), "evening")
        XCTAssertEqual(EverydayStore.currentType(now: date(24, 4), calendar: cal), "morning")
        XCTAssertEqual(EverydayStore.currentType(now: date(24, 14, 59), calendar: cal), "morning")
        XCTAssertEqual(EverydayStore.currentType(now: date(24, 15), calendar: cal), "evening")
        let day = EverydayStore.checkinDay(type: "evening", now: date(24, 1, 30), calendar: cal)
        XCTAssertEqual(LifeCoding.dayString(day, calendar: cal), "2026-12-23")
        // Evening check-ins before midnight, and mornings, keep their own day.
        XCTAssertEqual(LifeCoding.dayString(EverydayStore.checkinDay(type: "evening", now: date(23, 22), calendar: cal), calendar: cal), "2026-12-23")
        XCTAssertEqual(LifeCoding.dayString(EverydayStore.checkinDay(type: "morning", now: date(24, 1), calendar: cal), calendar: cal), "2026-12-24")
    }

    func testCheckinSnapshotFindsLastNightsEvening() {
        let c = Checkin(id: UUID(), type: "evening", mood: 4, energy: 3, wins: nil, notes: nil, date: "2026-12-23")
        let s = CheckinSnapshot.build(checkins: [c], now: date(24, 1), calendar: cal)
        XCTAssertEqual(s.type, "evening")
        XCTAssertTrue(s.isDone)
    }

    func testOptimisticHabitTap() {
        let s = HabitStreak(itemId: UUID(), title: "Read", current: 4, longest: 4, doneToday: false, last7: 6, areaId: nil, unit: nil)
        let n = HabitsStore.optimistic(s)
        XCTAssertEqual(n.current, 5)
        XCTAssertEqual(n.longest, 5)
        XCTAssertEqual(n.last7, 7)
        XCTAssertTrue(n.doneToday)
        XCTAssertEqual(HabitsStore.optimistic(n), n)   // a second tap changes nothing
    }
}
