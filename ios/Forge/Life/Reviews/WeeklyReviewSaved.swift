import Foundation

/// One week's saved review.
struct SavedWeeklyReview: Equatable, Sendable {
    var itemId: UUID?
    /// Monday, "yyyy-MM-dd" (`EverydayStore.weekStart`). The upsert key: one saved review per week.
    var weekStart: String
    var review: WeeklyReview
    var generatedAt: Date?
    var edited: Bool
}

/// Weekly reviews saved to your account, so every week stays browsable (like the journal) on any device.
///
/// No new table: each review is an item in a hidden "Weekly reviews" area with
/// `data = {kind: "weekly_review", week_start, content: <the review>, generated_at, edited}`.
/// The item is status "done" with no `completed_at`, so it never shows up in task lists, Today, widgets,
/// the day digest or the weekly review's own counts (LifeStore only loads open items and items completed
/// recently, and hidden areas are left out of summaries). The phone's `WeeklyReviewArchive` stays as the offline copy.
enum WeeklyReviewSaved {
    static let kind = "weekly_review"
    static let areaName = "Weekly reviews"
    static let areaIcon = "calendar"

    // MARK: Encoding (pure, unit-tested)

    static func data(_ r: SavedWeeklyReview) -> JSONValue {
        let content = (try? JSONEncoder().encode(r.review)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) } ?? .null
        return .object(["kind": .string(kind), "week_start": .string(r.weekStart), "content": content,
                        "generated_at": .of(r.generatedAt), "edited": .bool(r.edited)])
    }

    static func decode(itemId: UUID?, data: JSONValue) -> SavedWeeklyReview? {
        guard data["kind"]?.string == kind, let week = data["week_start"]?.string, let content = data["content"],
              let bytes = try? JSONEncoder().encode(content),
              let review = try? JSONDecoder().decode(WeeklyReview.self, from: bytes) else { return nil }
        return SavedWeeklyReview(itemId: itemId, weekStart: week, review: review,
                                 generatedAt: data["generated_at"]?.string.flatMap(LifeCoding.parse), edited: data["edited"]?.bool ?? false)
    }

    /// One review per week. If two devices ever saved the same week, the newest `generated_at` wins.
    static func byWeek(_ list: [SavedWeeklyReview]) -> [String: SavedWeeklyReview] {
        var out: [String: SavedWeeklyReview] = [:]
        for r in list {
            if let have = out[r.weekStart], (have.generatedAt ?? .distantPast) >= (r.generatedAt ?? .distantPast) { continue }
            out[r.weekStart] = r
        }
        return out
    }

    /// The item to update for `week` (nil → insert a new one).
    static func upsertId(week: String, in saved: [String: SavedWeeklyReview]) -> UUID? { saved[week]?.itemId }

    // MARK: Weeks and labels (pure, unit-tested)

    /// "2026-12-21" → that day at midnight in `calendar`'s timezone.
    static func date(_ week: String, calendar: Calendar = .current) -> Date? {
        let p = week.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        return g.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    /// "Dec 21 – 27", "Dec 28 – Jan 3", and the year when it isn't this one ("Dec 22 – 28, 2025").
    static func weekLabel(_ week: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        guard let start = date(week, calendar: calendar), let end = g.date(byAdding: .day, value: 6, to: start) else { return "Week of " + week }
        let f = DateFormatter()
        f.calendar = g
        f.timeZone = g.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d"
        let sameMonth = g.component(.month, from: start) == g.component(.month, from: end)
        var label = f.string(from: start) + " – " + (sameMonth ? String(g.component(.day, from: end)) : f.string(from: end))
        let year = g.component(.year, from: end)
        if year != g.component(.year, from: now) { label += ", \(year)" }
        return label
    }

    /// The item title, so the review reads well in search: "Weekly review · Dec 21 – 27".
    static func title(week: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        "Weekly review · " + weekLabel(week, now: now, calendar: calendar)
    }

    /// Past weeks to list, newest first: the last `recent` weeks before this one (saved or not, so a missing one
    /// can be created) plus every older week that has a saved review. This week is shown on its own above.
    static func pastWeeks(saved: Set<String>, currentWeek: String, recent: Int = 8, calendar: Calendar = .current) -> [String] {
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        var weeks = Set(saved.filter { $0 < currentWeek })
        if let start = date(currentWeek, calendar: calendar), recent > 0 {
            for i in 1...recent {
                if let d = g.date(byAdding: .day, value: -7 * i, to: start) { weeks.insert(LifeCoding.dayString(d, calendar: g)) }
            }
        }
        return weeks.sorted(by: >)
    }
}

extension EverydayStore {
    // MARK: Saved reviews (your account)

    private static func findReviewsArea(_ repo: LifeRepository) async throws -> Area? {
        let rows: [Area] = try await repo.get("areas", ["select": "*", "name": "eq.\(WeeklyReviewSaved.areaName)", "limit": "1"])
        return rows.first
    }

    /// The hidden "Weekly reviews" area, made (hidden, not on Home) the first time a review is saved.
    private static func ensureReviewsArea(_ repo: LifeRepository) async throws -> Area {
        if let a = try await findReviewsArea(repo) { return a }
        return try await repo.insert("areas", ["name": .string(WeeklyReviewSaved.areaName), "kind": .string("custom"),
                                               "icon": .string(WeeklyReviewSaved.areaIcon), "pinned": .bool(false),
                                               "hidden": .bool(true), "sort_order": .int(999)])
    }

    /// Reads every saved review. Reviews that were only on this phone (from before they were saved to the
    /// account) are uploaded once; nothing is made up for weeks that never had one.
    func loadSavedReviews() async {
        guard let client else { return }
        let repo = LifeRepository(client: client)
        do {
            var cloud: [String: SavedWeeklyReview] = [:]
            if let area = try await Self.findReviewsArea(repo) {
                let items: [Item] = try await repo.getAll("items", ["select": "*", "area_id": "eq.\(area.id.uuidString.lowercased())",
                                                                   "order": "updated_at.desc,id.asc"], max: 1000)
                cloud = WeeklyReviewSaved.byWeek(items.compactMap { WeeklyReviewSaved.decode(itemId: $0.id, data: $0.data) })
            }
            guard self.client === client else { return }
            savedReviews = cloud
            for (week, e) in WeeklyReviewArchive.all().sorted(by: { $0.key < $1.key }) where cloud[week] == nil {
                await saveReview(e.review, week: week, edited: e.edited)
            }
        } catch {
            // Offline: the phone's copies still show (WeeklyReviewView reads WeeklyReviewArchive too).
        }
    }

    /// Saves (upserts by week) one review, on this phone and in your account. False when the cloud save failed;
    /// the phone copy is kept either way.
    @discardableResult
    func saveReview(_ review: WeeklyReview, week: String, edited: Bool, now: Date = Date()) async -> Bool {
        WeeklyReviewArchive.save(review, week: week, edited: edited)
        let previous = savedReviews[week]
        var entry = SavedWeeklyReview(itemId: WeeklyReviewSaved.upsertId(week: week, in: savedReviews), weekStart: week, review: review,
                                      generatedAt: edited ? (previous?.generatedAt ?? now) : now, edited: edited)
        savedReviews[week] = entry
        guard let client else { return false }
        let repo = LifeRepository(client: client)
        let fields: Row = ["title": .string(WeeklyReviewSaved.title(week: week, now: now)), "data": WeeklyReviewSaved.data(entry)]
        do {
            if let id = entry.itemId {
                try await repo.patch("items", id: id, fields)
            } else {
                let area = try await Self.ensureReviewsArea(repo)
                // Another device may have saved this week already: update that one instead of adding a second.
                let existing: [Item] = try await repo.get("items", ["select": "*", "area_id": "eq.\(area.id.uuidString.lowercased())",
                                                                    "data->>week_start": "eq.\(week)", "limit": "1"])
                if let id = existing.first?.id {
                    try await repo.patch("items", id: id, fields)
                    entry.itemId = id
                } else {
                    var row = fields
                    row["area_id"] = .of(area.id)
                    row["status"] = .string("done")   // done without completed_at: never listed as a task or a completion
                    row["progress"] = .int(100)
                    row["tags"] = .of([WeeklyReviewSaved.kind])
                    let item: Item = try await repo.insert("items", row)
                    entry.itemId = item.id
                }
            }
            if self.client === client { savedReviews[week] = entry }
            return true
        } catch {
            return false
        }
    }

    /// Writes (or rewrites) the review for any week. This week goes through `generateReview()` as before.
    func generateReview(week: String) async {
        if week == LifeCoding.dayString(Self.weekStart()) { await generateReview(); return }
        guard let client, !generatingWeeks.contains(week) else { return }
        generatingWeeks.insert(week)
        defer { generatingWeeks.remove(week) }
        do {
            let r = try await AgentClient(supabase: client).task("weekly_review", params: ["week_start": .string(week)], as: WeeklyReview.self).result
            lastError = nil
            await saveReview(r, week: week, edited: false)
        } catch {
            lastError = ChatStore.friendly(error)
        }
    }
}
