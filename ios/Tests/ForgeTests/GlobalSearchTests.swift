import XCTest
@testable import Forge

/// Search everything: on-device matches (offline too), ranking by title, merge with server rows, section order.
final class GlobalSearchTests: XCTestCase {
    private func item(_ title: String, done: Bool = false, tags: [String] = []) -> Item {
        Item(id: UUID(), areaId: UUID(), parentId: nil, title: title, status: done ? "done" : "not_started", progress: 0, priority: 0,
             dueDate: nil, recurrence: nil, tags: tags, data: .emptyObject, completedAt: nil, createdAt: Date(), updatedAt: Date())
    }

    private func reminder(_ title: String, notes: String? = nil, status: String = "synced") -> Reminder {
        Reminder(id: UUID(), itemId: nil, areaId: nil, title: title, notes: notes, remindAt: nil, repeatRule: nil,
                 notifyMode: "app", appleReminderId: nil, syncStatus: status, completedAt: nil, sourceModifiedAt: nil, updatedAt: Date())
    }

    func testFoldIgnoresCaseAccentsAndPunctuation() {
        XCTAssertEqual(GlobalSearch.fold("Café-Run!  Now"), "cafe run now")
    }

    func testScoreOrder() {
        let q = "pass"
        let exact = GlobalSearch.score(title: "Pass", query: q)!
        let prefix = GlobalSearch.score(title: "Passport renewal", query: q)!
        let wordStart = GlobalSearch.score(title: "Renew passport", query: q)!
        let inside = GlobalSearch.score(title: "Bypass road", query: q)!
        let detail = GlobalSearch.score(title: "Documents", other: "passport in drawer", query: q)!
        XCTAssertGreaterThan(exact, prefix)
        XCTAssertGreaterThan(prefix, wordStart)
        XCTAssertGreaterThan(wordStart, inside)
        XCTAssertGreaterThan(inside, detail)
        XCTAssertNil(GlobalSearch.score(title: "Gym", query: q))
    }

    func testEveryWordMustMatch() {
        XCTAssertNotNil(GlobalSearch.score(title: "Call Sam about lawn", query: "sam lawn"))
        XCTAssertNil(GlobalSearch.score(title: "Call Sam", query: "sam lawn"))
        XCTAssertNotNil(GlobalSearch.score(title: "Call Sam", other: "about the lawn", query: "sam lawn"))
    }

    func testLocalFindsTasksRemindersAndSkipsDeleted() {
        let a = item("Renew passport")
        let b = item("Passport photos", done: true)
        let r = reminder("Passport appointment")
        let gone = reminder("Passport old", status: "pending_delete")
        let hits = GlobalSearch.local("passport", items: [a, b], reminders: [r, gone])
        XCTAssertEqual(Set(hits.map(\.result.id)), Set([a.id, b.id, r.id]))
        // The open prefix match outranks the done one.
        XCTAssertEqual(hits.first?.result.id, r.id)
        XCTAssertLessThan(hits.first { $0.result.id == b.id }!.score, hits.first { $0.result.id == r.id }!.score)
    }

    func testTooShortQueryFindsNothing() {
        XCTAssertTrue(GlobalSearch.local("a", items: [item("Apples")]).isEmpty)
    }

    func testMergeDedupesAndKeepsLocalCopy() {
        let a = item("Buy milk")
        let local = GlobalSearch.local("milk", items: [a])
        let serverSame = SearchResult(type: "item", id: a.id, title: "Buy milk (old)", snippet: nil, date: nil, areaId: nil)
        let serverLog = SearchResult(type: "log", id: UUID(), title: "Bought milk and eggs", snippet: nil, date: nil, areaId: nil)
        let serverOdd = SearchResult(type: "journal", id: UUID(), title: "Tuesday", snippet: "nothing obvious", date: nil, areaId: nil)
        let merged = GlobalSearch.merged(server: [serverSame, serverLog, serverOdd], local: local, query: "milk")
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged.first { $0.result.id == a.id }?.result.title, "Buy milk")
        XCTAssertEqual(merged.first { $0.result.type == "journal" }?.score, 1)
    }

    func testSectionsFollowBestHit() {
        let rows = [
            GlobalSearch.Ranked(result: SearchResult(type: "log", id: UUID(), title: "Gym notes", snippet: nil, date: nil, areaId: nil), score: 80),
            GlobalSearch.Ranked(result: SearchResult(type: "item", id: UUID(), title: "Gym bag", snippet: nil, date: nil, areaId: nil), score: 40),
            GlobalSearch.Ranked(result: SearchResult(type: "item", id: UUID(), title: "Gym", snippet: nil, date: nil, areaId: nil), score: 1000),
            GlobalSearch.Ranked(result: SearchResult(type: "reminder", id: UUID(), title: "Gym at 6", snippet: nil, date: nil, areaId: nil), score: 80),
        ]
        let s = GlobalSearch.sections(rows)
        XCTAssertEqual(s.map(\.type), ["item", "reminder", "log"])   // reminder beats log on a tie
        XCTAssertEqual(s[0].results.map(\.title), ["Gym", "Gym bag"])
    }

    func testScreenSearchesIgnoreAccents() {
        XCTAssertTrue(GlobalSearch.matchesAll("Lunch at Café Rio", query: "cafe rio"))
        XCTAssertTrue(GlobalSearch.matchesAll("anything", query: "  "))
        XCTAssertFalse(GlobalSearch.matchesAll("Lunch", query: "lunch dinner"))
        XCTAssertTrue(ReminderSearch.matches(reminder("Pay José", notes: "rent"), query: "jose RENT"))
        let doc = LifeDocument(id: UUID(), title: "Résumé", category: nil, notes: nil, locationNote: "Drive", expiresAt: nil, filePath: nil)
        XCTAssertEqual(DocumentSearch.filter([doc], query: "resume").count, 1)
    }
}
