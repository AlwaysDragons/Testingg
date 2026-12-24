import XCTest
@testable import Forge

/// Logic tests for spec items 51-100 (wording, reference lines, matching).
final class PolishTests: XCTestCase {
    // Item 51: "Push" names the split (Push day); effort never says "push".
    func testEffortVerdictAvoidsPushWord() {
        for score in [0, 49, 50, 69, 70, 100] {
            let label = SkipOrPush.verdict(score)?.label ?? ""
            XCTAssertFalse(label.lowercased().contains("push"), "\(score): \(label)")
        }
        XCTAssertEqual(SkipOrPush.verdict(85)?.label, "Go hard today")
        XCTAssertNil(SkipOrPush.verdict(nil))
    }
}
