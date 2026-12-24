import XCTest
@testable import Forge

/// Likely duplicates between reminders and to-dos / season-plan tasks, and how links finish together (Phase 1 item 6).
final class DuplicateTests: XCTestCase {
    private let lawnBros = UUID(), gym = UUID()

    private func reminder(_ title: String, area: UUID? = nil, itemId: UUID? = nil, repeatRule: String? = nil, done: Bool = false) -> Reminder {
        Reminder(id: UUID(), itemId: itemId, areaId: area, title: title, notes: nil, remindAt: Date(), repeatRule: repeatRule,
                 notifyMode: "none", appleReminderId: nil, syncStatus: "synced", completedAt: done ? Date() : nil,
                 sourceModifiedAt: nil, updatedAt: Date())
    }

    private func item(_ title: String, area: UUID, done: Bool = false, recurrence: String? = nil) -> Item {
        Item(id: UUID(), areaId: area, parentId: nil, title: title, status: done ? "done" : "not_started", progress: 0, priority: 0,
             dueDate: Date(), recurrence: recurrence, tags: [], data: .object([:]), completedAt: nil, createdAt: Date(), updatedAt: Date())
    }

    func testSameWorkInTheSameAreaIsFound() {
        let r = reminder("Test booking on 3 sites", area: lawnBros)
        let i = item("Test the booking flow on all sites", area: lawnBros)
        let pairs = DuplicateFinder.pairs(items: [i], reminders: [r], lawnBrosAreaId: lawnBros)
        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs.first?.target, .item(i.id))
    }

    func testBrosPrefixCountsAsLawnBros() {
        let r = reminder("Bros: Poo Crew offer")
        let i = item("Send Poo Crew offer", area: lawnBros)
        XCTAssertEqual(DuplicateFinder.pairs(items: [i], reminders: [r], lawnBrosAreaId: lawnBros).count, 1)
        XCTAssertEqual(DuplicateFinder.normalized("Bros: Poo Crew offer"), "Poo Crew offer")
    }

    func testDifferentAreasOrDifferentWorkAreNotDuplicates() {
        let r = reminder("Poo Crew offer", area: gym)
        XCTAssertTrue(DuplicateFinder.pairs(items: [item("Poo Crew offer", area: lawnBros)], reminders: [r]).isEmpty)
        let r2 = reminder("Call Sam", area: lawnBros)
        XCTAssertTrue(DuplicateFinder.pairs(items: [item("Mow Sam's lawn", area: lawnBros)], reminders: [r2]).isEmpty)
        // One shared word isn't enough without a known area.
        XCTAssertFalse(DuplicateFinder.isLikelyDuplicate("Facebook", "Facebook ads budget", sameArea: false))
        XCTAssertTrue(DuplicateFinder.isLikelyDuplicate("IONOS/Facebook sign-in", "Sign in to IONOS and Facebook", sameArea: false))
    }

    func testAlreadyLinkedDoneRepeatingAndDismissedAreSkipped() {
        let i = item("Poo Crew offer", area: lawnBros)
        XCTAssertTrue(DuplicateFinder.pairs(items: [i], reminders: [reminder("Poo Crew offer", area: lawnBros, itemId: i.id)]).isEmpty)
        XCTAssertTrue(DuplicateFinder.pairs(items: [i], reminders: [reminder("Poo Crew offer", area: lawnBros, done: true)]).isEmpty)
        XCTAssertTrue(DuplicateFinder.pairs(items: [i], reminders: [reminder("Poo Crew offer", area: lawnBros, repeatRule: "weekly")]).isEmpty)
        XCTAssertTrue(DuplicateFinder.pairs(items: [item("Poo Crew offer", area: lawnBros, recurrence: "daily")],
                                            reminders: [reminder("Poo Crew offer", area: lawnBros)]).isEmpty)
        let r = reminder("Poo Crew offer", area: lawnBros)
        let pair = DuplicateFinder.pairs(items: [i], reminders: [r]).first!
        XCTAssertTrue(DuplicateFinder.pairs(items: [i], reminders: [r], dismissed: [pair.id]).isEmpty)
    }

    func testSeasonPlanTaskMatchesLawnBrosReminder() {
        let r = reminder("Bros: Test booking on 3 sites")
        let task = DuplicateFinder.SeasonTask(key: "2026-11-20Test booking", title: "Test booking on all 3 sites", date: nil)
        let pairs = DuplicateFinder.pairs(items: [], reminders: [r], seasonTasks: [task], lawnBrosAreaId: lawnBros)
        XCTAssertEqual(pairs.first?.target, .season(task.key))
        XCTAssertTrue(DuplicateFinder.pairs(items: [], reminders: [r], seasonTasks: [task], lawnBrosAreaId: lawnBros,
                                            linkedSeasonReminders: [r.id]).isEmpty)
    }

    func testOneTargetPerReminderBestMatchWins() {
        let r = reminder("Renew IONOS domain", area: lawnBros)
        let weak = item("IONOS domain", area: lawnBros)
        let strong = item("Renew the IONOS domain", area: lawnBros)
        XCTAssertEqual(DuplicateFinder.pairs(items: [weak, strong], reminders: [r]).first?.target, .item(strong.id))
    }

    func testCompletingALinkedOneFinishesTheOtherOnce() {
        XCTAssertEqual(DuplicateFinder.seasonSync(reminderDone: true, taskDone: false, alreadySynced: false), .completeTask)
        XCTAssertEqual(DuplicateFinder.seasonSync(reminderDone: false, taskDone: true, alreadySynced: false), .completeReminder)
        XCTAssertEqual(DuplicateFinder.seasonSync(reminderDone: true, taskDone: true, alreadySynced: false), .none)
        // Reopening one later isn't undone by the other.
        XCTAssertEqual(DuplicateFinder.seasonSync(reminderDone: false, taskDone: true, alreadySynced: true), .none)
    }

    func testLinksArePersisted() {
        let d = UserDefaults(suiteName: "DuplicateTests")!
        let id = UUID()
        DuplicateLinks.linkSeason(id, to: "k", d)
        XCTAssertEqual(DuplicateLinks.seasonLinks(d)[id], "k")
        XCTAssertFalse(DuplicateLinks.isSynced(id, d))
        DuplicateLinks.markSynced(id, d)
        XCTAssertTrue(DuplicateLinks.isSynced(id, d))
        DuplicateLinks.clear(d)
        XCTAssertTrue(DuplicateLinks.seasonLinks(d).isEmpty)
        d.removePersistentDomain(forName: "DuplicateTests")
    }
}
