import XCTest
@testable import Forge

final class LawnBrosPaidTests: XCTestCase {
    private let blank = LBInvoiceRecord(number: "LB-2026-0001", issued: "2026-12-25", lines: [], paid: false, note: "")

    func testCashMarksPaidAndNotesMethodOnce() {
        let r = LBPaidLogic.apply(.cash, to: blank)
        XCTAssertTrue(r.paid)
        XCTAssertEqual(r.note, "Paid by cash")
        XCTAssertEqual(LBPaidLogic.apply(.venmo, to: r).note, "Paid by cash")   // not repeated
    }

    func testNotYetLeavesUnpaid() {
        let r = LBPaidLogic.apply(nil, to: blank)
        XCTAssertFalse(r.paid)
        XCTAssertTrue(LBPaidLogic.isUnpaid(status: "completed", record: r))
    }

    func testUnpaidOnlyForCompletedJobsWithARecord() {
        XCTAssertFalse(LBPaidLogic.isUnpaid(status: "completed", record: nil))
        XCTAssertFalse(LBPaidLogic.isUnpaid(status: "scheduled", record: blank))
        XCTAssertFalse(LBPaidLogic.isUnpaid(status: "completed", record: LBPaidLogic.apply(.venmo, to: blank)))
    }

    func testAskOnlyWhenMovingIntoCompleted() {
        XCTAssertTrue(LBPaidLogic.shouldAsk(from: "scheduled", to: "completed"))
        XCTAssertFalse(LBPaidLogic.shouldAsk(from: "completed", to: "completed"))
        XCTAssertFalse(LBPaidLogic.shouldAsk(from: "scheduled", to: "cancelled"))
    }
}
