# Lawn Bros social → Forge (for the automated posting tasks)

Your Claude scheduled tasks that make Lawn Bros posts (Facebook, Instagram, Nextdoor, TikTok, Google Business, ...)
can report each post into Forge. They then show up in the app under **Lawn Bros → Social**, and the in-app assistant
can answer "how did my posts do this week".

Before this works (once):
1. Apply migration `supabase/migrations/20261027000037_lawnbros_social.sql` and redeploy the `ai-agent` and
   `forge-mcp` Edge Functions.
2. Each task must have the **Forge** connector turned on (the same custom connector set up in the app under
   Settings → Connect Claude). No new key or URL is needed.

Then paste the block below at the end of each posting task's prompt.

---

```
FORGE REPORTING (do this every run, after your normal work)

You have the Forge MCP connector. Forge only records what you did; it never posts anything.
Never put the Lawn Bros PIN, passwords, API keys or any other secret in anything you send to Forge.

1. Before choosing topics: call get_context (for today's date and UTC offset), then
   list_social_posts { "since": "<date 30 days ago, YYYY-MM-DD>" }
   and don't repeat a topic, photo or offer already posted in that window on the same platform.

2. After you create, schedule or publish content: make ONE log_social_posts call for the whole run with every
   piece of content (max 50), including ideas and drafts you saved and anything that failed. Example:

   log_social_posts {
     "posts": [
       {
         "platform": "facebook",
         "status": "posted",
         "title": "Leaf cleanup special",
         "caption": "Leaves piling up? Lawn Bros will clear your yard this week...",
         "media_urls": ["https://example.com/photos/leaf-before-after.jpg"],
         "post_url": "https://www.facebook.com/lawnbros/posts/123456789",
         "external_id": "123456789",
         "posted_at": "2026-12-26T10:15:00-06:00",
         "task_name": "Lawn Bros FB daily",
         "campaign": "Fall cleanup"
       },
       {
         "platform": "nextdoor",
         "status": "scheduled",
         "title": "Holiday yard tidy-up",
         "caption": "Hosting family this week? ...",
         "scheduled_for": "2026-12-27T08:00:00-06:00",
         "task_name": "Lawn Bros Nextdoor"
       },
       {
         "platform": "instagram",
         "status": "failed",
         "title": "Mulch reel",
         "notes": "Upload failed: video too long",
         "task_name": "Lawn Bros IG reels"
       }
     ]
   }

   Rules:
   - platform: facebook, instagram, nextdoor, tiktok, google_business, x, youtube or other (say which in notes).
   - status: idea, draft, scheduled, posted or failed (default posted).
   - Times are ISO 8601 with the offset from get_context.
   - Always send external_id (the platform's post id) or post_url when you have them: re-sending the same
     post then updates it instead of making a duplicate (e.g. send it again as "posted" once a scheduled post goes out).
   - Fields you leave out keep their saved value. Leave out anything you don't know; never guess numbers.

3. When you check how posts are doing: call update_social_metrics with only the numbers you actually read:

   update_social_metrics {
     "updates": [
       { "platform": "facebook", "external_id": "123456789",
         "metrics": { "views": 840, "likes": 31, "comments": 4, "shares": 2, "clicks": 9, "leads": 1 },
         "as_of": "2026-12-27T18:00:00-06:00" },
       { "post_url": "https://www.instagram.com/p/AbC123/", "metrics": { "views": 1250, "likes": 64 } }
     ]
   }

   Metric names are snake_case counts (views, likes, comments, shares, reach, clicks, leads, saves, ...).
   Numbers only grow: a smaller number than the saved one is ignored. Use the id from list_social_posts if easier.

4. Follower counts: record them with record_metric { "area": "Lawn Bros", "name": "followers_instagram",
   "value": 412 } (one per platform), only when you read the real number.
```

---

## Tool reference

| Tool | Input | Returns |
| --- | --- | --- |
| `log_social_posts` | `{ posts: [{ platform, status?, title?, caption?, media_urls?, photo_ids?: uuid[] (≤10), image_url?, image_note?, post_url?, external_id?, scheduled_for?, posted_at?, task_name?, campaign?, metrics?, notes? }] }` (1-50) | `{ inserted, updated, ids }` |
| `update_social_metrics` | `{ updates: [{ id? \| platform + external_id? \| post_url?, metrics, as_of? }] }` (1-100) | `{ updated, not_found: [indexes] }` |
| `list_social_posts` | `{ platform?, status?, since?: YYYY-MM-DD or date-time, limit?: 1-100 (30) }` | posts, newest first, captions cut to 300 chars, with photo_ids / image_url / image_note and `photos` (signed URLs, 1 h) |
| `list_job_photos` | `{ job?, kind?: before\|after\|other\|quote\|quote_video, since?, not_saved_only?, limit? }` | `{ photos: [{ id, kind, job_label, job_date, taken_at, note, file_name, suggested_folder, signed_url, url_expires_at }], count }` |
| `mark_job_photos_saved` | `{ ids: uuid[], folder_note? }` | `{ updated, not_found }` |
| `get_social_summary` | `{ days?: 1-365 (7) }` | `{ posted, by_platform: {platform: {status: n}}, metric_totals, scheduled_upcoming }` |

Upsert key: `platform + external_id`, else `platform + post_url`, else a new row. On update, empty fields never
blank saved ones, metrics keep the larger number per key, and a posted post never goes back to scheduled/draft/idea.

## Job photos (migration 39)

Before / after and quote photos taken in the app (Lawn Bros → camera) go to the private `lb-job-photos` bucket and
the `lb_job_photos` table. `list_job_photos` returns them with signed URLs made on the server (1 hour; the bucket is
never public). A posting task can download them to "Lawn Bros/Before and After/<date> <job>/before|after" on the
computer, then call `mark_job_photos_saved`. Logging a post with `photo_ids` links the photos to it, and the app
shows that picture on the post. Nextdoor hearts / reactions are stored as `likes`, impressions as `views`; numbers
never go down and a null or missing number never replaces a saved one.

The copy-paste add-on for an existing posting task is in `build-out/forge-claude-kit/scheduled-tasks/lawn-bros-posting.md`
("ADD-ON PROMPT FOR AN EXISTING POSTING TASK").
