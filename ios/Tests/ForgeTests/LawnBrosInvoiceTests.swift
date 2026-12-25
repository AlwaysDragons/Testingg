import XCTest
@testable import Forge

/// Lawn Bros photo invoice: lines from a job, totals, numbering.
final class LawnBrosInvoiceTests: XCTestCase {
    private func job(_ id: String = "job_1", service: String = "Lawn Mowing", price: String = "55") -> LBJob {
        var j = LBJob.new(customer: "Dana Smith", phone: "2055551234", address: "12 Oak St, Hoover", service: service,
                          date: "2026-12-24", price: price, assigned: ["raoul"])
        j.id = id
        return j
    }

    func testLinesFromJob() {
        let l = LBInvoiceLogic.lines(for: job())
        XCTAssertEqual(l.count, 1)
        XCTAssertEqual(l[0].name, "Lawn Mowing")
        XCTAssertEqual(l[0].unitPrice, 55)
        // No price: a $0 line, never a guess. No service: "Service".
        let empty = LBInvoiceLogic.lines(for: job(service: " ", price: ""))
        XCTAssertEqual(empty[0].name, "Service")
        XCTAssertEqual(empty[0].unitPrice, 0)
        XCTAssertEqual(LBInvoiceLogic.lines(for: job(price: "$1,200.50"))[0].unitPrice, 1200.5)
    }

    func testTotals() {
        let lines = [LBInvoiceLine(name: "Mow", unitPrice: 55),
                     LBInvoiceLine(name: "Pine straw", qty: 12, unitPrice: 12.5),
                     LBInvoiceLine(name: "", unitPrice: 0),            // blank row: dropped
                     LBInvoiceLine(name: "Tip", qty: 1, unitPrice: 0.1),
                     LBInvoiceLine(name: "Tip2", qty: 1, unitPrice: 0.2)]
        XCTAssertEqual(LBInvoiceLogic.cleaned(lines).count, 4)
        XCTAssertEqual(LBInvoiceLogic.total(lines), 205.3, accuracy: 0.0001)
        XCTAssertEqual(LBInvoiceLogic.total([]), 0)
        XCTAssertEqual(LBInvoiceLogic.money(1250), "$1,250.00")
        XCTAssertEqual(LBInvoiceLogic.money(12.5), "$12.50")
        XCTAssertEqual(LBInvoiceLogic.qtyText(2), "2")
        XCTAssertEqual(LBInvoiceLogic.qtyText(1.5), "1.5")
    }

    func testNumbering() {
        var ledger = LBInvoiceLedger()
        XCTAssertEqual(ledger.number(for: "a", year: 2026), "LB-2026-0001")
        XCTAssertEqual(ledger.number(for: "b", year: 2026), "LB-2026-0002")
        XCTAssertEqual(ledger.number(for: "a", year: 2026), "LB-2026-0001")   // same job keeps its number
        XCTAssertEqual(ledger.number(for: "c", year: 2027), "LB-2027-0001")   // counts restart each year
        XCTAssertEqual(ledger.number(for: "d", year: 2026), "LB-2026-0003")
        // Survives a save and load.
        let data = try! JSONEncoder().encode(ledger)
        var back = try! JSONDecoder().decode(LBInvoiceLedger.self, from: data)
        XCTAssertEqual(back.number(for: "e", year: 2026), "LB-2026-0004")
    }

    func testRecordAndDocument() {
        var ledger = LBInvoiceLedger()
        let j = job()
        let r = LBInvoiceLogic.record(for: j, saved: nil, ledger: &ledger, today: "2026-12-25")
        XCTAssertEqual(r.number, "LB-2026-0001")
        XCTAssertEqual(r.issued, "2026-12-25")
        XCTAssertFalse(r.paid)
        // A saved record is used as is and doesn't use up a number.
        var saved = r
        saved.paid = true
        let again = LBInvoiceLogic.record(for: j, saved: saved, ledger: &ledger, today: "2026-12-30")
        XCTAssertTrue(again.paid)
        XCTAssertEqual(ledger.lastSeq["2026"], 1)

        let d = LBInvoiceLogic.document(job: j, record: again)
        XCTAssertEqual(d.kind, "Receipt")
        XCTAssertEqual(d.customer, "Dana Smith")
        XCTAssertEqual(d.serviceDate, "2026-12-24")
        XCTAssertEqual(d.total, 55)
        XCTAssertEqual(LBInvoiceLogic.fileName(d, ext: "pdf"), "Lawn Bros Receipt LB-2026-0001 Dana Smith.pdf")
    }

    func testSafeNames() {
        XCTAssertEqual(LBInvoiceLogic.folderName("job_17/../x"), "job_17____x")
        XCTAssertEqual(LBInvoiceLogic.folderName(""), "job")
        let d = LBInvoiceDocument(number: "LB-2026-0002", issued: "2026-12-25", serviceDate: "", customer: "A/B: C", address: "",
                                  phone: "", lines: [], paid: false, note: "")
        XCTAssertEqual(LBInvoiceLogic.fileName(d, ext: "jpg"), "Lawn Bros Invoice LB-2026-0002 A-B- C.jpg")
    }
}
