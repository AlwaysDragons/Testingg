// Lawn Bros social tools: the user's automated posting tasks (Claude scheduled tasks that write Facebook,
// Instagram, Nextdoor, TikTok, Google Business posts) report what they made through the Forge MCP connector,
// and the in-app assistant reads it back ("how did my posts do"). Forge only records: nothing here posts.
// Spread into TOOLS in tools.ts. Self-contained (no import from tools.ts, which imports this file).
// Tables and functions: migrations/20261027000037_lawnbros_social.sql.
import { z } from "npm:zod@4.6.7";
import { signPostPhotos, type ToolExtras } from "./job_photos_tools.ts";

export const SOCIAL_PLATFORMS = ["facebook", "instagram", "nextdoor", "tiktok", "google_business", "x", "youtube", "other"] as const;
export type SocialPlatform = typeof SOCIAL_PLATFORMS[number];
const ALIASES: Record<string, SocialPlatform> = {
  fb: "facebook", meta: "facebook", ig: "instagram", insta: "instagram", tik_tok: "tiktok", tt: "tiktok",
  google: "google_business", gbp: "google_business", google_business_profile: "google_business", gmb: "google_business",
  google_my_business: "google_business", twitter: "x", yt: "youtube", youtube_shorts: "youtube",
};
/** "Facebook", "IG", "Google Business Profile" → the stored platform name; null when unknown. */
export function normalizePlatform(v: string): SocialPlatform | null {
  const k = v.trim().toLowerCase().replace(/[\s-]+/g, "_");
  if ((SOCIAL_PLATFORMS as readonly string[]).includes(k)) return k as SocialPlatform;
  return ALIASES[k] ?? null;
}
const platform = z.string().trim().min(1).max(40)
  .refine((v) => normalizePlatform(v) !== null, { message: `Use one of ${SOCIAL_PLATFORMS.join(", ")}` })
  .describe(`One of ${SOCIAL_PLATFORMS.join(", ")} (use other for anything else and say which in notes)`);

const status = z.enum(["idea", "draft", "scheduled", "posted", "failed"]);

// Same rule as tools.ts dateTime: ISO 8601 with an offset; seconds and the offset colon optional.
const isoDateTime = z.iso.datetime({ offset: true });
const normalizeTime = (v: string) =>
  v.replace(/^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2})(?=Z|[+-])/i, "$1:00")
    .replace(/([+-]\d{2})(\d{2})$/, "$1:$2")
    .replace(/(T[\d:.]+[+-]\d{2})$/, "$1:00");
const dateTime = z.string()
  .refine((v) => isoDateTime.safeParse(normalizeTime(v)).success, { message: "Use ISO 8601 with a timezone offset" })
  .meta({ format: "date-time" })
  .describe("ISO 8601 with timezone offset, e.g. 2026-10-27T09:00:00-05:00");
const since = z.string().refine((v) => /^\d{4}-\d{2}-\d{2}$/.test(v) || isoDateTime.safeParse(normalizeTime(v)).success, {
  message: "Use YYYY-MM-DD or ISO 8601 with an offset",
}).describe("YYYY-MM-DD or ISO 8601 date-time");

// Metrics: counts only (likes, comments, shares, views, reach, clicks, leads, saves, ...); snake_case keys.
export const METRIC_KEYS = ["views", "likes", "comments", "shares", "reach", "clicks", "leads", "saves"] as const;
const metrics = z.record(
  z.string().regex(/^[a-z][a-z0-9_]{0,39}$/, { message: "snake_case metric names, e.g. views, likes, leads" }),
  z.number().finite().nonnegative().max(1e12),
).refine((m) => Object.keys(m).length <= 20, { message: "At most 20 metrics" })
  .describe("Counts as the platform reports them: views, likes, comments, shares, reach, clicks, leads, saves (only numbers you read; leave out what you don't know)");

/**
 * Platforms name the same counter differently (Nextdoor: "reactions" / hearts and "impressions"). Aliases land on
 * the shared names the app and summaries read; several aliases of one name keep the largest. Mirrors
 * lb_social_canonical_metrics (migration 39) and LBSocialLogic.metricAliases in the app.
 */
export const METRIC_ALIASES: Record<string, string> = {
  reactions: "likes", reaction_count: "likes", reactions_count: "likes", hearts: "likes", heart_count: "likes", loves: "likes",
  like_count: "likes", likes_count: "likes", thanks: "likes",
  impressions: "views", impression_count: "views", view_count: "views", views_count: "views", video_views: "views", plays: "views", seen: "views",
  comment_count: "comments", comments_count: "comments", replies: "comments",
  share_count: "shares", shares_count: "shares", reposts: "shares",
};
export function canonicalMetrics(m: Record<string, number | null | undefined>): Record<string, number> {
  const out: Record<string, number> = {};
  for (const [k, v] of Object.entries(m)) {
    if (typeof v !== "number" || !Number.isFinite(v)) continue;
    const key = METRIC_ALIASES[k.toLowerCase()] ?? k;
    out[key] = key in out ? Math.max(out[key], v) : v;
  }
  return out;
}

const text = (max: number) => z.string().trim().max(max);
const url = z.string().trim().max(2000).refine((v) => /^https?:\/\/\S+$/i.test(v), { message: "Use a full http(s) URL" });
const externalId = z.string().trim().min(1).max(200);

const post = z.strictObject({
  platform,
  status: status.optional().describe("Default posted. idea/draft/scheduled/posted/failed; a posted post never goes back to scheduled"),
  title: text(300).optional().describe("Short topic, e.g. 'Fall leaf cleanup special'"),
  caption: text(10000).optional(),
  media_urls: z.array(url).max(10).optional().describe("Public image/video links"),
  post_url: url.optional().describe("Link to the live post (de-dupe key when there's no external_id)"),
  external_id: externalId.optional().describe("The platform's post id (best de-dupe key)"),
  scheduled_for: dateTime.optional(),
  posted_at: dateTime.optional().describe("Defaults to now when status is posted"),
  task_name: text(120).optional().describe("Which automated task made it, e.g. 'Lawn Bros FB daily'"),
  campaign: text(120).optional(),
  metrics: metrics.optional(),
  notes: text(4000).optional(),
  photo_ids: z.array(z.uuid()).max(10).optional().describe("Ids from list_job_photos of the job photos used in this post (the picture is logged with the caption)"),
  image_url: url.optional().describe("Link to the picture used, when it isn't a Forge job photo"),
  image_note: text(1000).optional().describe("What the picture shows, e.g. 'Before/after of a front lawn edge on Oak St' or 'AI poster: fall cleanup special'"),
});

const metricsUpdate = z.strictObject({
  id: z.uuid().optional().describe("Post id from log_social_posts or list_social_posts"),
  platform: platform.optional(),
  external_id: externalId.optional(),
  post_url: url.optional(),
  metrics,
  as_of: dateTime.optional().describe("When you read the numbers; defaults to now"),
}).refine((u) => u.id || u.post_url || (u.external_id && u.platform), { message: "Pass id, platform + external_id, or post_url" });

/** Drops undefined, normalizes platform and times: exactly what the database function reads. */
const clean = (o: Record<string, unknown>) =>
  Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined).map(([k, v]) => [
    k,
    k === "platform" && typeof v === "string" ? normalizePlatform(v)
      : (k === "scheduled_for" || k === "posted_at" || k === "as_of") && typeof v === "string" ? normalizeTime(v)
      : k === "metrics" && v && typeof v === "object" ? canonicalMetrics(v as Record<string, number>)
      : k === "photo_ids" && Array.isArray(v) ? [...new Set(v)]
      : v,
  ]));

/**
 * The metrics merge rule, as ai_log_social_posts / ai_update_social_metrics apply it (lb_social_merge_metrics):
 * a number keeps the larger of old and new (counters only grow), keys only in the old object stay.
 */
export function mergeMetrics(old: Record<string, number>, incoming: Record<string, number>): Record<string, number> {
  const out = canonicalMetrics(old);
  for (const [k, v] of Object.entries(canonicalMetrics(incoming))) {
    if (v === null || v === undefined) continue;
    out[k] = typeof out[k] === "number" ? Math.max(out[k], v) : v;
  }
  return out;
}

// Same shape as tools.ts ToolSpec (database tools only).
type SocialSpec<S extends z.ZodType> = {
  description: string;
  schema: S;
  toRpc: (input: z.infer<S>) => { fn: string; args: Record<string, unknown> };
  after?: (result: unknown, extras: ToolExtras) => Promise<unknown>;
};
const tool = <S extends z.ZodType>(spec: SocialSpec<S>) => spec;

export const SOCIAL_TOOLS = {
  log_social_posts: tool({
    description: "Lawn Bros social media: record posts the user's posting tasks created, scheduled or posted (Facebook, Instagram, Nextdoor, TikTok, Google Business ...). Forge only records them, it never posts. One call per run with every post (max 50). Log the picture with the caption: photo_ids (Forge job photos from list_job_photos) and/or image_url, plus image_note describing what the picture shows. Upserts by platform + external_id, else post_url, so re-sending a post updates it; fields you leave out keep their saved value and metrics only grow. Returns {inserted, updated, ids}.",
    schema: z.strictObject({ posts: z.array(post).min(1).max(50) }),
    toRpc: (i) => ({ fn: "ai_log_social_posts", args: { p_posts: i.posts.map((p) => clean(p)) } }),
  }),

  update_social_metrics: tool({
    description: "Lawn Bros social media: update the numbers of logged posts (views, likes, comments, shares, reach, clicks, leads). Nextdoor reactions / hearts count as likes and impressions as views (either name works). Find each post by id, platform + external_id, or post_url. Numbers only grow (a smaller number than saved is ignored). Returns {updated, not_found: [indexes]}.",
    schema: z.strictObject({ updates: z.array(metricsUpdate).min(1).max(100) }),
    toRpc: (i) => ({ fn: "ai_update_social_metrics", args: { p_updates: i.updates.map((u) => clean(u)) } }),
  }),

  list_social_posts: tool({
    description: "Lawn Bros social media: logged posts, newest first (captions cut to 300 characters), with each post's picture: photo_ids, image_url, image_note and photos (signed_url valid 1 hour). Posting tasks call it with since = 30 days ago before picking topics so they don't repeat; use it for \"how did my posts do\".",
    schema: z.strictObject({
      platform: platform.optional(),
      status: status.optional(),
      since: since.optional(),
      limit: z.int().min(1).max(100).optional().describe("Default 30"),
    }),
    toRpc: (i) => ({
      fn: "ai_list_social_posts",
      args: { p_platform: i.platform ? normalizePlatform(i.platform) : null, p_status: i.status ?? null, p_since: i.since ? normalizeTime(i.since) : null, p_limit: i.limit ?? 30 },
    }),
    after: signPostPhotos,
  }),

  get_social_summary: tool({
    description: "Lawn Bros social media over the last N days (default 7): posts per platform and status, totals of the reported metrics (metrics no post reported are left out), and how many posts are scheduled ahead.",
    schema: z.strictObject({ days: z.int().min(1).max(365).optional() }),
    toRpc: (i) => ({ fn: "ai_social_summary", args: { p_days: i.days ?? 7 } }),
  }),
};
