import XCTest
@testable import Forge

/// Lawn Bros → Social: platform mapping, sections, week over week, metric formatting, the assistant line.
final class LawnBrosSocialTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        c.firstWeekday = 1   // weeks start Sunday
        return c
    }()

    /// Fri Dec 26 2026, noon Central.
    private let now = Date(timeIntervalSince1970: 1_798_308_000)

    private func post(_ platform: String = "facebook", _ status: String = "posted", at: Date? = nil, scheduled: Date? = nil,
                      title: String? = nil, caption: String? = nil, metrics: [String: JSONValue]? = nil) -> LBSocialPost {
        LBSocialPost(id: UUID(), platform: platform, status: status, title: title, caption: caption,
                     scheduledFor: scheduled, postedAt: at, metrics: metrics, createdAt: at ?? scheduled ?? now)
    }

    private func daysAgo(_ d: Double) -> Date { now.addingTimeInterval(-d * 86_400) }

    func testPlatformMapping() {
        XCTAssertEqual(LBSocialPlatform(raw: "google_business"), .googleBusiness)
        XCTAssertEqual(LBSocialPlatform(raw: "Instagram"), .instagram)
        XCTAssertEqual(LBSocialPlatform(raw: "pinterest"), .other)
        XCTAssertEqual(LBSocialPlatform.facebook.short, "FB")
        XCTAssertEqual(LBSocialPlatform.instagram.short, "IG")
        XCTAssertEqual(LBSocialPlatform.nextdoor.short, "Nextdoor")
        XCTAssertEqual(LBSocialPlatform.googleBusiness.name, "Google Business")
        for p in LBSocialPlatform.allCases { XCTAssertFalse(p.symbol.isEmpty) }
        XCTAssertEqual(Set(LBSocialPlatform.allCases.map(\.rawValue)),
                       ["facebook", "instagram", "nextdoor", "tiktok", "google_business", "x", "youtube", "other"])   // matches the table's check
        XCTAssertEqual(LBSocialStatus(raw: "weird"), .posted)
    }

    func testDecodesRow() throws {
        let json = """
        [{"id":"6f1c1d2e-1111-4a4a-9999-000000000001","user_id":"6f1c1d2e-1111-4a4a-9999-000000000002","platform":"instagram",
          "status":"posted","title":null,"caption":"Fresh stripes on Oak St\\nBook now","media_urls":["https://x.test/a.jpg"],
          "post_url":"https://instagram.com/p/1","external_id":"1","scheduled_for":null,"posted_at":"2026-12-24T15:00:00+00:00",
          "task_name":"IG daily","campaign":null,"metrics":{"views":1250,"likes":34},"metrics_updated_at":"2026-12-25T15:00:00.123+00:00",
          "notes":null,"created_at":"2026-12-24T15:00:01+00:00","updated_at":"2026-12-25T15:00:00+00:00"}]
        """
        let rows = try LifeCoding.decoder.decode([LBSocialPost].self, from: Data(json.utf8))
        let p = try XCTUnwrap(rows.first)
        XCTAssertEqual(p.platformKind, .instagram)
        XCTAssertEqual(p.headline, "Fresh stripes on Oak St")
        XCTAssertEqual(p.media.count, 1)
        XCTAssertEqual(p.metric("views"), 1250)
        XCTAssertNil(p.metric("leads"))
        XCTAssertEqual(LBSocialLogic.metricsLine(p), "1.3K views · 34 likes")
    }

    func testSectionsAndFilter() {
        let posts = [
            post("facebook", "posted", at: daysAgo(1)),
            post("instagram", "posted", at: daysAgo(3)),
            post("nextdoor", "scheduled", scheduled: now.addingTimeInterval(2 * 86_400)),
            post("facebook", "scheduled", scheduled: now.addingTimeInterval(86_400)),
            post("tiktok", "idea", title: "Before and after leaf cleanup"),
            post("facebook", "draft"),
            post("instagram", "failed", at: daysAgo(2)),
        ]
        let groups = LBSocialLogic.grouped(posts)
        XCTAssertEqual(groups.map(\.section), [.scheduled, .posted, .drafts, .failed])
        XCTAssertEqual(groups[0].posts.map(\.platform), ["facebook", "nextdoor"])   // soonest first
        XCTAssertEqual(groups[1].posts.map(\.platform), ["facebook", "instagram"])  // newest first
        XCTAssertEqual(groups[2].posts.count, 2)

        let fb = LBSocialLogic.grouped(posts, platform: .facebook)
        XCTAssertEqual(fb.flatMap(\.posts).count, 3)
        XCTAssertNil(fb.first { $0.section == .failed })
        XCTAssertEqual(LBSocialLogic.grouped(posts, query: "leaf").flatMap(\.posts).count, 1)
    }

    func testWeekOverWeek() {
        // This week (from Sun Dec 20): two posted, one with views. Last week: one with views and leads.
        let posts = [
            post("facebook", "posted", at: daysAgo(1), metrics: ["views": .int(300), "likes": .int(12)]),
            post("instagram", "posted", at: daysAgo(2)),
            post("nextdoor", "scheduled", scheduled: now.addingTimeInterval(86_400)),
            post("facebook", "posted", at: daysAgo(8), metrics: ["views": .int(100), "leads": .int(2)]),
            post("facebook", "posted", at: daysAgo(20), metrics: ["views": .int(999)]),
        ]
        let w = LBSocialLogic.weeks(posts, now: now, calendar: cal)
        XCTAssertEqual(w.this, .init(posts: 2, views: 300, likes: 12, leads: nil))
        XCTAssertEqual(w.last, .init(posts: 1, views: 100, likes: nil, leads: 2))
        XCTAssertEqual(LBSocialLogic.weeks([], now: now, calendar: cal).this, .init())
    }

    func testFormatting() {
        XCTAssertEqual(LBSocialLogic.formatCount(nil), "—")
        XCTAssertEqual(LBSocialLogic.formatCount(0), "0")
        XCTAssertEqual(LBSocialLogic.formatCount(950), "950")
        XCTAssertEqual(LBSocialLogic.formatCount(999.6), "1K")
        XCTAssertEqual(LBSocialLogic.formatCount(1000), "1K")
        XCTAssertEqual(LBSocialLogic.formatCount(1250), "1.3K")
        XCTAssertEqual(LBSocialLogic.formatCount(3_400_000), "3.4M")
        XCTAssertEqual(LBSocialLogic.metricsLine(post(metrics: ["likes": .int(1), "leads": .int(1)])), "1 like · 1 lead")
        XCTAssertNil(LBSocialLogic.metricsLine(post()))
        let all = LBSocialLogic.allMetrics(post(metrics: ["followers_gained": .int(3), "views": .int(10), "note": .string("x")]))
        XCTAssertEqual(all.map(\.name), ["Views", "Followers Gained"])
        XCTAssertEqual(LBSocialLogic.ago(now.addingTimeInterval(-30), now: now), "just now")
        XCTAssertEqual(LBSocialLogic.ago(now.addingTimeInterval(-7200), now: now), "2h ago")
        XCTAssertEqual(LBSocialLogic.ago(now.addingTimeInterval(-3 * 86_400), now: now), "3d ago")
    }

    func testHeadline() {
        XCTAssertEqual(post(title: " Spring promo ", caption: "x").headline, "Spring promo")
        XCTAssertEqual(post(caption: "\nFirst line\nsecond").headline, "First line")
        XCTAssertEqual(post("nextdoor").headline, "Nextdoor post")
    }

    func testContextLine() {
        XCTAssertNil(LBSocialLogic.contextLine([], now: now, calendar: cal))
        let posts = [
            post("facebook", "posted", at: daysAgo(1)),
            post("facebook", "posted", at: daysAgo(2)),
            post("instagram", "posted", at: daysAgo(3)),
            post("nextdoor", "posted", at: daysAgo(4)),
            post("facebook", "scheduled", scheduled: now.addingTimeInterval(86_400)),
        ]
        let line = LBSocialLogic.contextLine(posts, now: now, calendar: cal) ?? ""
        XCTAssertTrue(line.hasPrefix("Lawn Bros social: 4 posts this week (FB 2, IG 1, Nextdoor 1), 1 scheduled tomorrow"), line)
        XCTAssertFalse(line.contains("views"))   // nothing reported, nothing claimed
    }
}
