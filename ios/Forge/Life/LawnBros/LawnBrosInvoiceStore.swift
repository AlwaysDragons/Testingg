import Foundation
import UIKit

// Lawn Bros invoices on this phone only: numbering ledger and per-job records in UserDefaults,
// before / after photos as scaled-down JPEGs in Application Support. Nothing here is uploaded.

@MainActor
final class LBInvoiceStore {
    static let shared = LBInvoiceStore()

    enum Slot: String, CaseIterable, Sendable { case before, after }

    private let ledgerKey = "lawnbros.invoice.ledger"
    private let recordsKey = "lawnbros.invoice.records"
    private(set) var ledger: LBInvoiceLedger
    private var records: [String: LBInvoiceRecord]

    init() {
        let d = UserDefaults.standard
        ledger = d.data(forKey: ledgerKey).flatMap { try? JSONDecoder().decode(LBInvoiceLedger.self, from: $0) } ?? LBInvoiceLedger()
        records = d.data(forKey: recordsKey).flatMap { try? JSONDecoder().decode([String: LBInvoiceRecord].self, from: $0) } ?? [:]
    }

    /// The job's invoice record (made and numbered the first time it's opened).
    func record(for job: LBJob, today: String) -> LBInvoiceRecord {
        var l = ledger
        let r = LBInvoiceLogic.record(for: job, saved: records[job.id], ledger: &l, today: today)
        if records[job.id] == nil {
            ledger = l
            records[job.id] = r
            persist()
        }
        return r
    }

    /// The saved record, without making one.
    func existingRecord(_ jobId: String) -> LBInvoiceRecord? { records[jobId] }

    func save(_ r: LBInvoiceRecord, jobId: String) {
        records[jobId] = r
        persist()
    }

    private func persist() {
        let d = UserDefaults.standard
        if let v = try? JSONEncoder().encode(ledger) { d.set(v, forKey: ledgerKey) }
        if let v = try? JSONEncoder().encode(records) { d.set(v, forKey: recordsKey) }
    }

    // MARK: Photos

    private func folder(_ jobId: String) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("LawnBrosInvoices", isDirectory: true)
            .appendingPathComponent(LBInvoiceLogic.folderName(jobId), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func photoURL(_ jobId: String, _ slot: Slot) -> URL? {
        folder(jobId)?.appendingPathComponent(slot.rawValue + ".jpg")
    }

    func photo(_ jobId: String, _ slot: Slot) -> UIImage? {
        guard let u = photoURL(jobId, slot), let data = try? Data(contentsOf: u) else { return nil }
        return UIImage(data: data)
    }

    /// Saves a photo, scaled down to at most 1600 px on the long side.
    @discardableResult
    func setPhoto(_ image: UIImage, jobId: String, slot: Slot) -> Bool {
        guard let u = photoURL(jobId, slot), let data = Self.scaled(image, maxSide: 1600).jpegData(compressionQuality: 0.75) else { return false }
        do {
            try data.write(to: u, options: [.atomic, .completeFileProtection])
            return true
        } catch {
            return false
        }
    }

    func removePhoto(_ jobId: String, _ slot: Slot) {
        if let u = photoURL(jobId, slot) { try? FileManager.default.removeItem(at: u) }
    }

    static func scaled(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let s = image.size
        let longest = max(s.width, s.height)
        guard longest > maxSide, longest > 0 else { return image }
        let k = maxSide / longest
        let size = CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
