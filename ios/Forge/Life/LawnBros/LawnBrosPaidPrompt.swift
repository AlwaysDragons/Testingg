import SwiftUI

// "Paid?" after a Lawn Bros job is marked completed: Cash / Venmo / Not yet. The answer goes on the
// job's invoice record (LBInvoiceStore's paid flag, this phone only). Income already counts when the
// job is completed; this only tracks whether the money came in. Completed jobs answered "Not yet"
// (or with an unpaid invoice) show an "Unpaid" badge.

/// Pure paid-flag rules (unit-tested).
enum LBPaidLogic {
    enum Method: String, CaseIterable, Sendable { case cash = "Cash", venmo = "Venmo" }

    /// The record after answering: paid with a method (noted once), or left unpaid.
    static func apply(_ method: Method?, to r: LBInvoiceRecord) -> LBInvoiceRecord {
        var n = r
        guard let method else { n.paid = false; return n }
        n.paid = true
        let line = "Paid by \(method.rawValue.lowercased())"
        if !n.note.localizedCaseInsensitiveContains("paid by") {
            n.note = [n.note, line].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        return n
    }

    /// Completed, and its invoice record (if any was made) isn't marked paid. No record: not tracked.
    static func isUnpaid(status: String, record: LBInvoiceRecord?) -> Bool {
        guard status == "completed", let record else { return false }
        return !record.paid
    }

    /// Money still owed: completed jobs answered "Not yet" (or with an unpaid invoice), oldest first.
    struct Owed: Equatable, Sendable {
        var jobs: [LBJob] = []
        var total: Double { jobs.reduce(0) { $0 + $1.price } }
        var isEmpty: Bool { jobs.isEmpty }
    }

    static func owed(_ jobs: [LBJob], record: (String) -> LBInvoiceRecord?) -> Owed {
        let list = jobs.filter { isUnpaid(status: $0.status, record: record($0.id)) }
            .sorted { $0.date != $1.date ? $0.date < $1.date : $0.id < $1.id }
        return Owed(jobs: list)
    }

    /// Ask only when a job moves into completed (not when it was already completed).
    static func shouldAsk(from old: String, to new: String) -> Bool { new == "completed" && old != "completed" }
}

/// Which job is waiting for a "Paid?" answer. The top-most screen with `.lbPaidPrompt()` shows it.
@Observable
@MainActor
final class LBPaidPrompt {
    static let shared = LBPaidPrompt()

    private(set) var jobId: String?
    private(set) var askedAt: Date?
    /// Bumped after an answer so "Unpaid" badges redraw (the invoice store isn't observable).
    private(set) var version = 0
    private var presenters: [UUID] = []

    func ask(_ jobId: String) { self.jobId = jobId; askedAt = Date() }

    /// The question is dropped if no screen showed it within two minutes (e.g. completed from chat).
    func isTop(_ id: UUID, now: Date = Date()) -> Bool {
        guard jobId != nil, presenters.last == id else { return false }
        return now.timeIntervalSince(askedAt ?? now) < 120
    }

    func register(_ id: UUID) { presenters.removeAll { $0 == id }; presenters.append(id) }
    func unregister(_ id: UUID) { presenters.removeAll { $0 == id } }
    func dismiss() { jobId = nil; askedAt = nil }

    func answer(_ method: LBPaidLogic.Method?, job: LBJob, today: String) {
        let store = LBInvoiceStore.shared
        let r = store.record(for: job, today: today)
        store.save(LBPaidLogic.apply(method, to: r), jobId: job.id)
        version += 1
        dismiss()
        if method != nil { DS.Haptics.success() }
    }

    /// Marks a job paid from a list (swipe on "Still owed") without touching a pending question.
    func markPaid(_ method: LBPaidLogic.Method, job: LBJob, today: String) {
        let store = LBInvoiceStore.shared
        store.save(LBPaidLogic.apply(method, to: store.record(for: job, today: today)), jobId: job.id)
        version += 1
        DS.Haptics.success()
    }

    /// Completed jobs still owed (see `LBPaidLogic.owed`).
    func owed(_ jobs: [LBJob]) -> LBPaidLogic.Owed {
        _ = version
        return LBPaidLogic.owed(jobs) { LBInvoiceStore.shared.existingRecord($0) }
    }

    func isUnpaid(_ job: LBJob) -> Bool {
        _ = version
        return LBPaidLogic.isUnpaid(status: job.status, record: LBInvoiceStore.shared.existingRecord(job.id))
    }
}

/// Shows the "Paid?" question for a job just marked completed.
struct LBPaidPromptModifier: ViewModifier {
    @State private var id = UUID()
    @MainActor private var prompt: LBPaidPrompt { LBPaidPrompt.shared }
    @MainActor private var lb: LawnBrosStore { LawnBrosStore.shared }

    func body(content: Content) -> some View {
        let job = prompt.jobId.flatMap { lb.job($0) }
        content
            .onAppear { prompt.register(id) }
            .onDisappear { prompt.unregister(id) }
            .confirmationDialog("Paid?", isPresented: Binding(get: { job != nil && prompt.isTop(id) }, set: { if !$0 { prompt.dismiss() } }),
                                titleVisibility: .visible, presenting: job) { j in
                ForEach(LBPaidLogic.Method.allCases, id: \.self) { m in
                    Button(m.rawValue) { prompt.answer(m, job: j, today: lb.today) }
                }
                Button("Not yet") { prompt.answer(nil, job: j, today: lb.today) }
            } message: { j in
                Text("\(j.customer.nilIfEmpty ?? "This job")\(j.price > 0 ? " · " + LawnBrosLogic.money(j.price) : ""). Not yet shows it as Unpaid.")
            }
    }
}

/// "Unpaid" for a completed job that hasn't been paid.
struct LBUnpaidBadge: View {
    let job: LBJob
    var body: some View {
        if LBPaidPrompt.shared.isUnpaid(job) {
            DSChip("Unpaid", symbol: "dollarsign.circle", color: DS.Palette.warning)
                .accessibilityLabel("Unpaid")
        }
    }
}

extension View {
    /// Asks "Paid? Cash / Venmo / Not yet" after a job is marked completed.
    func lbPaidPrompt() -> some View { modifier(LBPaidPromptModifier()) }
}
