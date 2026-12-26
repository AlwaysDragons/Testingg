import XCTest
@testable import Forge

final class DocumentSearchTests: XCTestCase {
    private func doc(_ title: String, category: String? = nil, location: String? = nil, notes: String? = nil) -> LifeDocument {
        LifeDocument(id: UUID(), title: title, category: category, notes: notes, locationNote: location, expiresAt: nil, filePath: nil)
    }

    func testMatchesAnyFieldAndEveryWord() {
        let docs = [doc("Passport", category: "travel", location: "Desk drawer"),
                    doc("Car title", category: "car", location: "Safe"),
                    doc("Lease", notes: "Renew in March")]
        XCTAssertEqual(DocumentSearch.filter(docs, query: "").count, 3)
        XCTAssertEqual(DocumentSearch.filter(docs, query: "drawer").map(\.title), ["Passport"])
        XCTAssertEqual(DocumentSearch.filter(docs, query: "CAR safe").map(\.title), ["Car title"])
        XCTAssertEqual(DocumentSearch.filter(docs, query: "march").map(\.title), ["Lease"])
        XCTAssertTrue(DocumentSearch.filter(docs, query: "passport safe").isEmpty)
    }
}
