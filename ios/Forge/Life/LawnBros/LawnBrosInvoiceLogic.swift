import Foundation

// Lawn Bros photo invoice / receipt: pure line, total and numbering logic (unit-tested in
// LawnBrosInvoiceTests). Everything about an invoice is kept on this phone only; nothing is
// written back to the job or the sheet, and nothing is sent: the user shares the file themselves.

/// One line on an invoice.
struct LBInvoiceLine: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var qty: Double = 1
    var unitPrice: Double
    var total: Double { (unitPrice * qty * 100).rounded() / 100 }
}

/// What's saved per job: its number, the lines (editable), paid flag and note.
struct LBInvoiceRecord: Codable, Hashable, Sendable {
    var number: String
    /// "YYYY-MM-DD" the invoice was first made.
    var issued: String
    var lines: [LBInvoiceLine]
    var paid: Bool
    var note: String
}

/// Invoice numbers: "LB-2026-0001", counting up per year, one number per job for good.
struct LBInvoiceLedger: Codable, Hashable, Sendable {
    /// Last sequence used per year ("2026" → 12).
    var lastSeq: [String: Int] = [:]
    /// Job id → invoice number already given.
    var numbers: [String: String] = [:]

    static func format(year: Int, seq: Int) -> String {
        String(format: "LB-%04d-%04d", year, seq)
    }

    /// The job's number, giving it the next one for `year` the first time.
    mutating func number(for jobId: String, year: Int) -> String {
        if let n = numbers[jobId] { return n }
        let key = String(year)
        let seq = (lastSeq[key] ?? 0) + 1
        lastSeq[key] = seq
        let n = Self.format(year: year, seq: seq)
        numbers[jobId] = n
        return n
    }
}

/// Everything the renderer draws.
struct LBInvoiceDocument: Hashable, Sendable {
    var number: String
    var issued: String
    var serviceDate: String
    var customer: String
    var address: String
    var phone: String
    var lines: [LBInvoiceLine]
    var paid: Bool
    var note: String

    var total: Double { LBInvoiceLogic.total(lines) }
    /// "Receipt" once paid, else "Invoice".
    var kind: String { paid ? "Receipt" : "Invoice" }
}

enum LBInvoiceLogic {
    /// The job's own line: its service at its price. A job with no price gets a $0 line to fill in
    /// (never a made-up price).
    static func lines(for job: LBJob) -> [LBInvoiceLine] {
        let name = job.service.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? "Service"
        return [LBInvoiceLine(name: name, qty: 1, unitPrice: job.price)]
    }

    /// Lines with a name or an amount (blank rows added in the editor are dropped).
    static func cleaned(_ lines: [LBInvoiceLine]) -> [LBInvoiceLine] {
        lines.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty || $0.unitPrice != 0 }
    }

    static func total(_ lines: [LBInvoiceLine]) -> Double {
        let cents = cleaned(lines).reduce(0) { $0 + ($1.total * 100).rounded() }
        return cents / 100
    }

    /// "$1,250.00" (invoices always show cents).
    static func money(_ n: Double) -> String {
        let r = (n * 100).rounded() / 100
        return "$" + r.formatted(.number.precision(.fractionLength(2)).grouping(.automatic))
    }

    /// "2" or "1.5"
    static func qtyText(_ q: Double) -> String {
        q.rounded() == q ? String(Int(q)) : String(format: "%.2f", q).replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
    }

    /// The record to start from: the saved one, else a new one numbered from the ledger.
    static func record(for job: LBJob, saved: LBInvoiceRecord?, ledger: inout LBInvoiceLedger, today: String) -> LBInvoiceRecord {
        if let saved { return saved }
        let year = Int(today.prefix(4)) ?? Calendar.current.component(.year, from: Date())
        return LBInvoiceRecord(number: ledger.number(for: job.id, year: year), issued: today,
                               lines: lines(for: job), paid: false, note: "")
    }

    static func document(job: LBJob, record r: LBInvoiceRecord) -> LBInvoiceDocument {
        LBInvoiceDocument(number: r.number, issued: r.issued, serviceDate: job.date, customer: job.customer,
                          address: job.address, phone: job.phone, lines: cleaned(r.lines), paid: r.paid, note: r.note)
    }

    /// "Lawn Bros Invoice LB-2026-0001 Smith" → safe file name (no slashes or colons).
    static func fileName(_ d: LBInvoiceDocument, ext: String) -> String {
        let who = d.customer.trimmingCharacters(in: .whitespaces)
        let base = "Lawn Bros \(d.kind) \(d.number)" + (who.isEmpty ? "" : " " + who)
        let safe = base.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        return safe + "." + ext
    }

    /// A job id as a folder name.
    static func folderName(_ jobId: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let s = String(jobId.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return s.isEmpty ? "job" : s
    }
}
