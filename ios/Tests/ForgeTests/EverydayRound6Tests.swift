import XCTest
@testable import Forge

final class EverydayRound6Tests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi))!
    }

    private func doc(_ title: String, category: String? = nil, expires: String? = nil, place: String? = nil) -> LifeDocument {
        LifeDocument(id: UUID(), title: title, category: category, notes: nil, locationNote: place, expiresAt: expires, filePath: nil)
    }

    // MARK: Document expiry

    func testExpiringTodayIsNotExpired() {
        let now = day(2027, 3, 4, 0, 5)   // just after midnight: used to read "Expired"
        let s = DocumentExpiry.status("2027-03-04", now: now, calendar: cal)
        XCTAssertEqual(s, .today)
        XCTAssertFalse(s.isExpired)
        XCTAssertTrue(s.needsAttention)
        XCTAssertEqual(s.chip(calendar: cal), "Today")
        XCTAssertEqual(s.line(calendar: cal), "Expires today")
        XCTAssertEqual(DocumentExpiry.status("2027-03-04", now: day(2027, 3, 4, 23, 59), calendar: cal), .today)
    }

    func testExpiredSoonAndLater() {
        let now = day(2027, 3, 4, 12)
        XCTAssertEqual(DocumentExpiry.status("2027-03-03", now: now, calendar: cal), .expired(daysAgo: 1))
        XCTAssertEqual(DocumentExpiry.status("2027-03-03", now: now, calendar: cal).line(calendar: cal), "Expired yesterday")
        XCTAssertEqual(DocumentExpiry.status("2027-02-25", now: now, calendar: cal).line(calendar: cal), "Expired 7 days ago")
        XCTAssertEqual(DocumentExpiry.status("2027-03-05", now: now, calendar: cal).chip(calendar: cal), "Tomorrow")
        let soon = DocumentExpiry.status("2027-03-16", now: now, calendar: cal)
        XCTAssertEqual(soon.chip(calendar: cal), "In 12 days")
        XCTAssertEqual(soon.line(calendar: cal), "Expires Mar 16")
        XCTAssertTrue(soon.needsAttention)
        let later = DocumentExpiry.status("2028-01-10", now: now, calendar: cal)
        XCTAssertFalse(later.needsAttention)
        XCTAssertEqual(later.chip(calendar: cal), "Jan 2028")
        XCTAssertEqual(later.line(calendar: cal), "Expires Jan 10, 2028")
        XCTAssertEqual(DocumentExpiry.status(nil, now: now, calendar: cal), DocumentExpiry.none)
        XCTAssertEqual(DocumentExpiry.status("garbage", now: now, calendar: cal), DocumentExpiry.none)
        XCTAssertNil(DocumentExpiry.none.chip(calendar: cal))
        // Exactly 30 days is still "soon"; 31 is not.
        XCTAssertTrue(DocumentExpiry.status("2027-04-03", now: now, calendar: cal).needsAttention)
        XCTAssertFalse(DocumentExpiry.status("2027-04-04", now: now, calendar: cal).needsAttention)
    }

    func testAccessibilityLabel() {
        let now = day(2027, 3, 4, 12)
        let s = DocumentExpiry.status("2027-03-16", now: now, calendar: cal)
        XCTAssertEqual(DocumentExpiry.accessibilityLabel(title: "Passport", status: s, place: " Desk drawer ", calendar: cal),
                       "Passport, expires in 12 days, Desk drawer")
        XCTAssertEqual(DocumentExpiry.accessibilityLabel(title: "Lease", status: .today, place: nil, calendar: cal), "Lease, expires today")
        XCTAssertEqual(DocumentExpiry.accessibilityLabel(title: "Card", status: .none, place: "", calendar: cal), "Card")
    }

    func testGroupsPutOtherLastAndUrgentFirst() {
        let now = day(2027, 3, 4, 12)
        let docs = [doc("Zeta"), doc("Lease", category: "home", expires: "2030-01-01"),
                    doc("Alpha", category: " "), doc("Insurance", category: "car", expires: "2027-03-10"),
                    doc("Registration", category: "car", expires: "2027-02-01"), doc("Title", category: "car"),
                    doc("Manual", category: "car", expires: "2029-05-05")]
        let groups = DocumentGroups.groups(docs, now: now, calendar: cal)
        XCTAssertEqual(groups.map(\.category), ["Car", "Home", "Other"])
        XCTAssertEqual(groups[0].documents.map(\.title), ["Registration", "Insurance", "Manual", "Title"])
        XCTAssertEqual(groups[2].documents.map(\.title), ["Alpha", "Zeta"])   // blank category counts as Other
        XCTAssertEqual(DocumentGroups.attentionCount(docs, now: now, calendar: cal), 2)
    }

    func testLongestExpiredSortsFirst() {
        let now = day(2027, 3, 4, 12)
        let groups = DocumentGroups.groups([doc("B", expires: "2027-03-01"), doc("A", expires: "2026-01-01")], now: now, calendar: cal)
        XCTAssertEqual(groups[0].documents.map(\.title), ["A", "B"])
    }

    // MARK: Capture sort text, search query

    func testCaptureSortTextIsCapped() {
        XCTAssertEqual(CaptureSortText.text("  buy milk \n", limit: 100), "buy milk")
        XCTAssertEqual(CaptureSortText.text(String(repeating: "a", count: 50), limit: 10).count, 10)
    }

    func testSearchQueryIgnoresSpaces() {
        XCTAssertFalse(SearchQuery.isSearchable("a "))
        XCTAssertFalse(SearchQuery.isSearchable("   "))
        XCTAssertTrue(SearchQuery.isSearchable(" ab"))
        XCTAssertTrue(SearchQuery.isSearchable("gym"))
    }
}
