import Foundation

// The steps between Lawn Bros screens (lead → quote → won → job → paid → social post), as pure rules so
// they can be tested: the price you quoted carried into the job, "won but nothing booked", and the
// social post a finished job's photos start. Nothing here sends or posts anything.

enum LBJourney {
    /// The price from the latest "Quoted $X on …" line the quote builder writes into a lead's notes
    /// (as a job price field: "120", "42.50"). Nil when the notes have no quote.
    static func quotedPrice(fromNotes notes: String) -> String? {
        let pattern = #"Quoted \$([0-9][0-9,]*(?:\.[0-9]{1,2})?)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = notes as NSString
        guard let last = re.matches(in: notes, range: NSRange(location: 0, length: ns.length)).last, last.numberOfRanges > 1 else { return nil }
        let raw = ns.substring(with: last.range(at: 1)).replacingOccurrences(of: ",", with: "")
        guard let n = Double(raw), n > 0 else { return nil }
        return LawnBrosLogic.priceField(n)
    }

    /// True when this person already has a job that isn't cancelled, from `sinceDays` ago on (matched by
    /// phone digits when both have one, else by name). A Won lead without one gets a "Book the job" nudge.
    static func hasJob(phone: String, name: String, in jobs: [LBJob], today: String, sinceDays: Int = 60) -> Bool {
        let digits = LawnBrosLogic.digits(phone)
        let who = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !digits.isEmpty || !who.isEmpty else { return false }
        let from = LawnBrosLogic.addDays(today, -sinceDays)
        return jobs.contains { j in
            guard j.status != "cancelled", j.date >= from else { return false }
            let jd = LawnBrosLogic.digits(j.phone)
            if !digits.isEmpty && !jd.isEmpty { return jd == digits }
            return !who.isEmpty && j.customer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == who
        }
    }

    /// Photos for a post about a job: uploaded ones only (the posting task can't see queued ones), no
    /// videos, before/after first (oldest before with newest after), at most `limit`.
    static func socialPhotoIds(_ items: [LBPhotoItem], limit: Int = 4) -> [UUID] {
        let ready = items.filter { !$0.isPending && !$0.kind.isVideo }
        let before = ready.filter { $0.kind == .before }.sorted { $0.takenAt < $1.takenAt }
        let after = ready.filter { $0.kind == .after }.sorted { $0.takenAt > $1.takenAt }
        let rest = ready.filter { $0.kind != .before && $0.kind != .after }.sorted { $0.takenAt > $1.takenAt }
        var out: [UUID] = []
        if let b = before.first { out.append(b.id) }
        if let a = after.first { out.append(a.id) }
        let more: [LBPhotoItem] = Array(before.dropFirst()) + Array(after.dropFirst()) + rest
        for p in more where !out.contains(p.id) { out.append(p.id) }
        return Array(out.prefix(max(0, limit)))
    }

    /// A starting title and caption for a finished job's post. No customer name, address or price
    /// (it's public); you edit it before saving, and nothing is posted from the app.
    static func socialDraft(service: String, hasBeforeAfter: Bool) -> (title: String, caption: String) {
        let svc = service.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank ?? "Yard work"
        let title = (hasBeforeAfter ? "Before & after: " : "Job done: ") + svc
        let caption = (hasBeforeAfter ? "Before and after on this \(svc.lowercased()) job. " : "Another \(svc.lowercased()) job done. ")
            + "Want yours looking like this? Message Lawn Bros for a free quote."
        return (title, caption)
    }
}
