import Foundation

/// Lawn Bros social posts (`lb_social_posts`) for the Social tab, the Today row and the assistant's context.
/// Read through PostgREST as the signed-in user (RLS); reloaded on realtime changes to that table
/// (LifeRootView's onTableChange). Until the migration is applied the table is missing: `available` stays
/// false and the tab explains that instead of erroring.
@Observable
@MainActor
final class LBSocialStore {
    static let shared = LBSocialStore()

    private(set) var posts: [LBSocialPost] = []
    private(set) var loaded = false
    /// False while the table doesn't exist yet (migration not applied).
    private(set) var available = true
    private(set) var lastError: String?
    @ObservationIgnored private var repo: LifeRepository?
    @ObservationIgnored private var generation = 0

    static let table = "lb_social_posts"

    /// Loads the last 400 posts (newest first). Pass the LifeStore's repository; nil (signed out) clears.
    func reload(repo: LifeRepository?) async {
        guard let repo else { posts = []; loaded = false; self.repo = nil; return }
        if self.repo?.client !== repo.client { posts = []; loaded = false }
        self.repo = repo
        generation += 1
        let g = generation
        do {
            let rows: [LBSocialPost] = try await repo.get(Self.table, [
                "select": "*", "order": "created_at.desc,id.asc", "limit": "400",
            ])
            guard g == generation, self.repo?.client === repo.client else { return }
            posts = rows
            available = true
            loaded = true
            lastError = nil
        } catch APIError.http(let code, _) where (400..<500).contains(code) && code != 401 {
            guard g == generation else { return }
            available = false
            loaded = true
        } catch where ChatStore.isCancellation(error) {
        } catch {
            guard g == generation else { return }
            lastError = PlainError.message(error)
            loaded = true
        }
    }

    func reload() async { await reload(repo: repo) }

    /// Manual "+": a post or idea typed in the app (the tasks log theirs through MCP).
    func add(platform: LBSocialPlatform, status: LBSocialStatus, title: String, caption: String, postUrl: String,
             scheduledFor: Date?, notes: String, photoIds: [UUID] = []) async -> Bool {
        guard let repo else { return false }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = postUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let row: Row = [
            "platform": .string(platform.rawValue), "status": .string(status.rawValue),
            "title": t.isEmpty ? .null : .string(t), "caption": c.isEmpty ? .null : .string(c),
            "post_url": u.isEmpty ? .null : .string(u), "notes": n.isEmpty ? .null : .string(n),
            "scheduled_for": status == .scheduled ? .of(scheduledFor) : .null,
            "posted_at": status == .posted ? .of(Date()) : .null,
            "task_name": .string("Added in Forge"),
        ]
        do {
            var withPhotos = row
            if !photoIds.isEmpty { withPhotos["photo_ids"] = .array(photoIds.map { .string($0.uuidString.lowercased()) }) }
            let saved: LBSocialPost
            do {
                saved = try await repo.insert(Self.table, withPhotos)
            } catch where !photoIds.isEmpty && !ChatStore.isCancellation(error) {
                // Before migration 39 the table has no photo_ids column: save the post without its pictures.
                saved = try await repo.insert(Self.table, row)
            }
            posts.insert(saved, at: 0)
            return true
        } catch {
            lastError = PlainError.message(error)
            return false
        }
    }

    /// Changes status and/or notes (the only fields edited in the app).
    func update(_ post: LBSocialPost, status: LBSocialStatus, notes: String) async -> Bool {
        guard let repo else { return false }
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        var fields: Row = ["status": .string(status.rawValue), "notes": n.isEmpty ? .null : .string(n)]
        if status == .posted && post.postedAt == nil { fields["posted_at"] = .of(Date()) }
        do {
            try await repo.patch(Self.table, id: post.id, fields)
            if let i = posts.firstIndex(where: { $0.id == post.id }) {
                posts[i].status = status.rawValue
                posts[i].notes = n.isEmpty ? nil : n
                if status == .posted && posts[i].postedAt == nil { posts[i].postedAt = Date() }
            }
            return true
        } catch {
            lastError = PlainError.message(error)
            return false
        }
    }

    /// Deletes the Forge record only (the post itself, if live, stays on the platform).
    func delete(_ post: LBSocialPost) async -> Bool {
        guard let repo else { return false }
        do {
            try await repo.delete(Self.table, id: post.id)
            posts.removeAll { $0.id == post.id }
            return true
        } catch {
            lastError = PlainError.message(error)
            return false
        }
    }

    /// The assistant's line (nil with no posts, or while the Lawn Bros area is locked: the caller checks).
    func contextLine(now: Date = Date()) -> String? {
        LBSocialLogic.contextLine(posts, now: now)
    }
}
