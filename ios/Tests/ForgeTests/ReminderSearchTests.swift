import XCTest
@testable import Forge

final class ReminderSearchTests: XCTestCase {
    private func reminder(_ title: String, notes: String? = nil) -> Reminder {
        Reminder(id: UUID(), itemId: nil, areaId: nil, title: title, notes: notes, remindAt: Date(), repeatRule: nil,
                 notifyMode: "app", appleReminderId: nil, syncStatus: "synced", completedAt: nil, sourceModifiedAt: nil, updatedAt: Date())
    }

    func testTitleNotesAndEveryWord() {
        let r = reminder("Call the dentist", notes: "Ask about Friday")
        XCTAssertTrue(ReminderSearch.matches(r, query: ""))
        XCTAssertTrue(ReminderSearch.matches(r, query: "DENTIST"))
        XCTAssertTrue(ReminderSearch.matches(r, query: "call friday"))
        XCTAssertFalse(ReminderSearch.matches(r, query: "call monday"))
    }
}
