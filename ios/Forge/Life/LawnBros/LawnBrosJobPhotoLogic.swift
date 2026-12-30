import Foundation

// Lawn Bros job photos: before / after pictures of jobs and quote photos / a short video of a lead or customer,
// taken with the quick camera (LawnBrosJobPhotoViews). Each one is saved to Photos, queued on this phone, uploaded
// to the PRIVATE bucket `lb-job-photos` ("<user_id>/<job or lead>/<uuid>.jpg") and recorded in `lb_job_photos`
// (migration 20261027000039, not applied yet). The user's Claude tasks pull them to the computer through the
// Forge connector (list_job_photos → mark_job_photos_saved). Pure models and logic here (tested); the store is
// LawnBrosJobPhotoStore, the screens LawnBrosJobPhotoViews.

enum LBPhotoKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case before, after, other, quote
    case quoteVideo = "quote_video"

    var id: String { rawValue }
    /// Unknown kinds (added on the server later) read as Other.
    init(raw: String) { self = LBPhotoKind(rawValue: raw) ?? .other }

    var label: String {
        switch self {
        case .before: return "Before"
        case .after: return "After"
        case .other: return "Other"
        case .quote: return "Quote photo"
        case .quoteVideo: return "Quote video"
        }
    }

    var isVideo: Bool { self == .quoteVideo }
    var isQuote: Bool { self == .quote || self == .quoteVideo }
}

/// What a photo is about: a job, a lead / customer being quoted, or nothing in particular.
struct LBPhotoSubject: Codable, Hashable, Sendable {
    var jobRef: String?
    var leadRef: String?
    var customerRef: String?
    /// "Smith · Lawn Mowing", shown in the app and used for the computer folder's name.
    var label: String?
    /// "YYYY-MM-DD" of the job, when known.
    var date: String?

    static let unassigned = LBPhotoSubject()

    /// The key photos are grouped by: "job:<id>", "lead:<id>", "customer:<key>" or "none".
    var groupKey: String {
        if let j = jobRef?.nilIfBlank { return "job:" + j }
        if let l = leadRef?.nilIfBlank { return "lead:" + l }
        if let c = customerRef?.nilIfBlank { return "customer:" + c }
        return "none"
    }
}

/// One row of `lb_job_photos`.
struct LBJobPhoto: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var jobRef: String?
    var leadRef: String?
    var customerRef: String?
    var jobLabel: String?
    var jobDate: String?
    var kind: String
    var storagePath: String
    var takenAt: Date
    var note: String?
    var savedToComputerAt: Date?
    var savedFolder: String?
    var usedInPostId: UUID?
    var createdAt: Date?

    var kindValue: LBPhotoKind { LBPhotoKind(raw: kind) }
    var subject: LBPhotoSubject { LBPhotoSubject(jobRef: jobRef, leadRef: leadRef, customerRef: customerRef, label: jobLabel, date: jobDate) }
}

/// A photo or video waiting on this phone to be uploaded (the file is in the queue folder).
struct LBPendingPhoto: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var subject: LBPhotoSubject
    var kind: LBPhotoKind
    var takenAt: Date
    var note: String?
    /// File name in the queue folder ("<uuid>.jpg" or "<uuid>.mov").
    var file: String
    var contentType: String
    /// True while its camera session is still open (the note may still change); released when the session
    /// ends, or on the next launch if the app was closed mid-session.
    var held = false
    /// The file is in Storage; only the row is left.
    var uploaded = false
    var attempts = 0
    var lastTry: Date?

    var fileExtension: String { (file as NSString).pathExtension.lowercased().nilIfBlank ?? "jpg" }
}

/// A Before / After pair, side by side.
struct LBPhotoPair: Identifiable, Hashable, Sendable {
    var before: LBPhotoItem?
    var after: LBPhotoItem?
    var id: String { (before?.id.uuidString ?? "-") + "|" + (after?.id.uuidString ?? "-") }
}

/// A photo for the grid: uploaded (row) or still on this phone (pending).
struct LBPhotoItem: Identifiable, Hashable, Sendable {
    var id: UUID
    var subject: LBPhotoSubject
    var kind: LBPhotoKind
    var takenAt: Date
    var note: String?
    var storagePath: String?
    /// Queue file name while not uploaded yet.
    var pendingFile: String?
    var savedToComputer: Bool

    var isPending: Bool { storagePath == nil }

    init(_ p: LBJobPhoto) {
        id = p.id; subject = p.subject; kind = p.kindValue; takenAt = p.takenAt; note = p.note
        storagePath = p.storagePath; pendingFile = nil; savedToComputer = p.savedToComputerAt != nil
    }

    init(_ p: LBPendingPhoto) {
        id = p.id; subject = p.subject; kind = p.kind; takenAt = p.takenAt; note = p.note
        storagePath = nil; pendingFile = p.file; savedToComputer = false
    }
}

/// One job's (or lead's) photos for the grid.
struct LBPhotoGroup: Identifiable, Hashable, Sendable {
    var key: String
    var subject: LBPhotoSubject
    var pairs: [LBPhotoPair]
    /// Kind other, quote photos and videos (not paired).
    var others: [LBPhotoItem]
    var latest: Date
    var count: Int
    var id: String { key }
}

enum LBJobPhotoLogic {
    static let bucket = "lb-job-photos"
    static let table = "lb_job_photos"
    /// Long edge of uploaded photos.
    static let uploadLongEdge: Double = 2000
    /// Quote sessions: photos per session, and the video's length.
    static let maxQuotePhotos = 15
    static let maxVideoSeconds: Double = 60
    /// "Get AI quote": photos sent (best spread), frames pulled from the video, their long edge.
    static let aiPhotoLimit = 8
    static let aiFrameCount = 5
    static let aiLongEdge: Double = 1024

    // MARK: Paths

    /// A safe folder name: "job-<id>", "lead-<id>", "customer-<key>" or "no-job" (letters, digits, - and _ only).
    static func folder(_ s: LBPhotoSubject) -> String {
        func clean(_ v: String) -> String {
            let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
            let mapped = String(v.map { allowed.contains($0) ? $0 : "-" })
            let squeezed = mapped.split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
            return String(squeezed.prefix(60)).nilIfBlank ?? "x"
        }
        if let j = s.jobRef?.nilIfBlank { return "job-" + clean(j) }
        if let l = s.leadRef?.nilIfBlank { return "lead-" + clean(l) }
        if let c = s.customerRef?.nilIfBlank { return "customer-" + clean(c) }
        return "no-job"
    }

    /// "<user_id>/<folder>/<uuid>.<ext>": always inside the user's own folder (the bucket's policies require it).
    static func storagePath(userId: String, _ p: LBPendingPhoto) -> String {
        "\(userId.lowercased())/\(folder(p.subject))/\(p.id.uuidString.lowercased()).\(p.fileExtension)"
    }

    /// The row inserted after the upload (id from the phone, so a retry never makes a second row).
    static func row(_ p: LBPendingPhoto, path: String) -> [String: JSONValue] {
        func trimmed(_ v: String?, _ max: Int) -> String? {
            guard let t = v?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            return String(t.prefix(max))
        }
        return [
            "id": .of(p.id), "job_ref": .of(trimmed(p.subject.jobRef, 200)), "lead_ref": .of(trimmed(p.subject.leadRef, 200)),
            "customer_ref": .of(trimmed(p.subject.customerRef, 200)), "job_label": .of(trimmed(p.subject.label, 300)),
            "job_date": .of(p.subject.date.flatMap { validDay($0) }), "kind": .string(p.kind.rawValue), "storage_path": .string(path),
            "taken_at": .of(p.takenAt), "note": .of(trimmed(p.note, 2000)),
        ]
    }

    /// "2026-12-20" if it is one, else nil (the column is a date).
    static func validDay(_ s: String) -> String? {
        let p = s.split(separator: "-")
        guard p.count == 3, p[0].count == 4, p[1].count == 2, p[2].count == 2, p.allSatisfy({ Int($0) != nil }) else { return nil }
        return s
    }

    /// Width and height scaled so the long edge is at most `maxLong` (never scaled up).
    static func scaledSize(width: Double, height: Double, maxLong: Double) -> (width: Double, height: Double) {
        let long = max(width, height)
        guard long > maxLong, long > 0 else { return (width, height) }
        let k = maxLong / long
        return ((width * k).rounded(), (height * k).rounded())
    }

    // MARK: Which job

    /// "Smith · Lawn Mowing".
    static func label(_ j: LBJob) -> String {
        [j.customer.nilIfBlank, j.service.nilIfBlank].compactMap { $0 }.joined(separator: " · ").nilIfBlank ?? "Job"
    }

    static func subject(_ j: LBJob) -> LBPhotoSubject {
        LBPhotoSubject(jobRef: j.id.nilIfBlank, label: label(j), date: validDay(j.date))
    }

    /// The job the camera starts on: today's job in progress, else today's next open one, else today's last;
    /// else the most recent job of the last 3 days; else none ("No job").
    static func defaultJob(_ jobs: [LBJob], today: String) -> LBJob? {
        let todays = jobs.filter { $0.isActive && $0.date == today }.sorted(by: LawnBrosLogic.byTime)
        if let j = todays.first(where: { $0.status == "in-progress" }) { return j }
        if let j = todays.first(where: { $0.isOpen }) { return j }
        if let j = todays.last { return j }
        let from = LawnBrosLogic.addDays(today, -3)
        return jobs.filter { $0.isActive && $0.date < today && $0.date >= from }.sorted(by: LawnBrosLogic.byTime).last
    }

    /// Jobs to pick from: today's first, then the last week and the next few days, newest first after today.
    static func pickable(_ jobs: [LBJob], today: String, limit: Int = 25) -> [LBJob] {
        let from = LawnBrosLogic.addDays(today, -7), to = LawnBrosLogic.addDays(today, 3)
        let todays = jobs.filter { $0.isActive && $0.date == today }.sorted(by: LawnBrosLogic.byTime)
        let rest = jobs.filter { $0.isActive && $0.date != today && $0.date >= from && $0.date <= to }
            .sorted { LawnBrosLogic.byTime($1, $0) }
        return Array((todays + rest).prefix(limit))
    }

    // MARK: Grid

    /// Pairs the i-th Before with the i-th After (oldest first); the longer side gets empty partners.
    static func pairs(_ items: [LBPhotoItem]) -> [LBPhotoPair] {
        let b = items.filter { $0.kind == .before }.sorted { $0.takenAt < $1.takenAt }
        let a = items.filter { $0.kind == .after }.sorted { $0.takenAt < $1.takenAt }
        return (0..<max(a.count, b.count)).map { i in
            LBPhotoPair(before: i < b.count ? b[i] : nil, after: i < a.count ? a[i] : nil)
        }
    }

    /// Uploaded and pending photos together (the uploaded row wins once it exists), grouped per job / lead,
    /// newest group first.
    static func groups(photos: [LBJobPhoto], pending: [LBPendingPhoto]) -> [LBPhotoGroup] {
        var items: [UUID: LBPhotoItem] = [:]
        for p in photos { items[p.id] = LBPhotoItem(p) }
        for p in pending where items[p.id] == nil { items[p.id] = LBPhotoItem(p) }
        let byKey = Dictionary(grouping: Array(items.values), by: { (i: LBPhotoItem) -> String in i.subject.groupKey })
        var out: [LBPhotoGroup] = []
        for (key, list) in byKey { out.append(group(key: key, list)) }
        return out.sorted { a, b in a.latest != b.latest ? a.latest > b.latest : a.key < b.key }
    }

    private static func group(key: String, _ list: [LBPhotoItem]) -> LBPhotoGroup {
        let newest: LBPhotoItem? = list.max { $0.takenAt < $1.takenAt }
        let labelled: LBPhotoItem? = list.first { ($0.subject.label?.nilIfBlank) != nil }
        let subject: LBPhotoSubject = labelled?.subject ?? newest?.subject ?? LBPhotoSubject.unassigned
        let others: [LBPhotoItem] = list.filter { $0.kind != .before && $0.kind != .after }.sorted { $0.takenAt > $1.takenAt }
        return LBPhotoGroup(key: key, subject: subject, pairs: pairs(list), others: others,
                            latest: newest?.takenAt ?? .distantPast, count: list.count)
    }

    // MARK: Queue

    /// Wait before retrying after `attempts` failures: 5 s, 10 s, 20 s ... at most 10 minutes.
    static func retryDelay(attempts: Int) -> TimeInterval {
        guard attempts > 0 else { return 0 }
        return min(600, 5 * pow(2, Double(min(attempts, 10) - 1)))
    }

    /// Ready to send now: not held by an open camera session, and past its retry wait (unless `ignoringWait`: the
    /// connection just came back, the app opened, or "Upload now"). Oldest first.
    static func due(_ queue: [LBPendingPhoto], now: Date = Date(), ignoringWait: Bool = false) -> [LBPendingPhoto] {
        queue.filter { p in
            !p.held && (ignoringWait || p.lastTry.map { now.timeIntervalSince($0) >= retryDelay(attempts: p.attempts) } ?? true)
        }
        .sorted { $0.takenAt < $1.takenAt }
    }

    /// Seconds until the next queued photo is due for a retry (at least 1); nil when nothing is waiting to be sent.
    static func nextRetry(_ queue: [LBPendingPhoto], now: Date = Date()) -> TimeInterval? {
        let waits = queue.filter { !$0.held }.map { p -> TimeInterval in
            guard let last = p.lastTry else { return 0 }
            return retryDelay(attempts: p.attempts) - now.timeIntervalSince(last)
        }
        return waits.min().map { max(1, $0) }
    }

    /// Items held by a session that never ended (the app was closed): released after 10 minutes.
    static func releasingStale(_ queue: [LBPendingPhoto], now: Date = Date()) -> [LBPendingPhoto] {
        queue.map { p in
            var q = p
            if q.held && now.timeIntervalSince(q.takenAt) > 600 { q.held = false }
            return q
        }
    }

    /// "3 photos uploading" / "… waiting for a connection" / "… saved on this phone, will retry"; nil when nothing
    /// is queued. Videos count as photos here.
    static func queueLine(_ queue: [LBPendingPhoto], online: Bool, available: Bool = true) -> String? {
        guard !queue.isEmpty else { return nil }
        let n = queue.count
        let what = n == 1 ? "1 photo" : "\(n) photos"
        if !available { return "\(what) saved on this phone · they upload once the database update is applied" }
        if !online { return "\(what) waiting for a connection" }
        if queue.allSatisfy({ $0.attempts > 0 }) { return "\(what) saved on this phone · retrying soon" }
        return "\(what) uploading"
    }

    // MARK: Quote sessions

    /// Whether another photo fits this session (quote sessions stop at 15).
    static func canAdd(taken: Int, quote: Bool) -> Bool { !quote || taken < maxQuotePhotos }

    /// "7 of 15" for quote sessions, "7" otherwise.
    static func countLabel(_ taken: Int, quote: Bool) -> String { quote ? "\(taken) of \(maxQuotePhotos)" : "\(taken)" }

    /// Indexes of up to `limit` photos spread across the session (first and last always in).
    static func spreadPicks(count: Int, limit: Int = aiPhotoLimit) -> [Int] {
        guard count > 0, limit > 0 else { return [] }
        guard count > limit else { return Array(0..<count) }
        guard limit > 1 else { return [0] }
        let step = Double(count - 1) / Double(limit - 1)
        var out: [Int] = []
        for i in 0..<limit {
            let v = Int((Double(i) * step).rounded())
            if out.last != v { out.append(v) }
        }
        return out
    }

    /// Times (seconds) to pull frames from a video: evenly spaced, skipping the very start and end.
    static func frameTimes(duration: Double, count: Int = aiFrameCount) -> [Double] {
        guard duration.isFinite, duration > 0, count > 0 else { return [] }
        let d = min(duration, maxVideoSeconds * 2)
        return (1...count).map { (d * Double($0) / Double(count + 1) * 100).rounded() / 100 }
    }
}
