import XCTest
@testable import Forge

final class PeopleScreenDedupeTests: XCTestCase {
    private func friend(_ name: String, due: Bool) -> Friend {
        Friend(id: UUID(), name: name, lastContacted: nil, daysSince: 20, contactEveryDays: 7, due: due, last: nil)
    }

    func testPersonInCatchUpIsLeftOutOfReachOut() {
        let jake = friend("Jake", due: true), sam = friend("Sam", due: true), amy = friend("Amy", due: false)
        let out = PeopleScreenDedupe.reachOut([jake, sam, amy], shownInCatchUp: [jake.id])
        XCTAssertEqual(out.map(\.name), ["Sam"])
    }

    func testNothingInCatchUpKeepsEveryDueFriend() {
        let jake = friend("Jake", due: true), sam = friend("Sam", due: true)
        XCTAssertEqual(PeopleScreenDedupe.reachOut([jake, sam], shownInCatchUp: []).count, 2)
    }
}
