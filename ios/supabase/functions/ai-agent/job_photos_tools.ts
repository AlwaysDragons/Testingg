// Lawn Bros job photos: before / after pictures (and quote photos / videos) the user takes in Forge. They sit in
// the PRIVATE bucket lb-job-photos under "<user_id>/<job or lead>/<uuid>.jpg"; table lb_job_photos
// (migrations/20261027000039_lb_job_photos.sql). The user's Claude tasks list the ones not on the computer yet,
// download them through short-lived signed URLs, then mark them saved.
// Signed URLs are made here, server-side, only for paths the RLS-scoped database call returned and only inside the
// user's own folder; the bucket is never public. Spread into TOOLS in tools.ts (no import from tools.ts).
import { z } from "npm:zod@4.6.7";

export const JOB_PHOTO_BUCKET = "lb-job-photos";
/** Signed URLs last an hour: long enough to download a batch, short enough not to linger in a transcript. */
export const SIGNED_URL_SECONDS = 3600;
export const PHOTO_KINDS = ["before", "after", "other", "quote", "quote_video"] as const;

/** path → signed URL (null when that one couldn't be signed). */
export type SignUrls = (bucket: string, paths: string[], expiresIn: number) => Promise<Record<string, string | null>>;
/** What a tool may need beyond the database call. Missing → photos come back without URLs (and say so). */
export type ToolExtras = { signUrls?: SignUrls; userId?: string } & import("./food_log.ts").FoodToolExtras;

/** Paths a signer may sign for this user: inside their own folder, no traversal, nothing odd. */
export function ownedPaths(userId: string | undefined, paths: string[]): string[] {
  return [...new Set(paths)].filter((p) =>
    typeof p === "string" && p.length <= 500 && !p.includes("..") && !p.startsWith("/") &&
    /^[A-Za-z0-9._\/-]+$/.test(p) && (!userId || p.startsWith(`${userId}/`))
  );
}

/**
 * Signs paths through the Storage REST API (POST /storage/v1/object/sign/<bucket> with {expiresIn, paths}).
 * `headers` carry who signs: the user's own JWT in ai-agent (Storage applies the bucket's per-user policies),
 * the connector's narrow signer in forge-mcp (see forge-mcp/index.ts).
 */
export function storageSigner(baseUrl: string, headers: Record<string, string>, fetcher: typeof fetch = fetch, userId?: string): SignUrls {
  const base = baseUrl.replace(/\/$/, "");
  return async (bucket, paths, expiresIn) => {
    const out: Record<string, string | null> = Object.fromEntries(paths.map((p) => [p, null]));
    const allowed = ownedPaths(userId, paths);
    if (allowed.length === 0 || bucket !== JOB_PHOTO_BUCKET) return out;
    const res = await fetcher(`${base}/storage/v1/object/sign/${bucket}`, {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify({ expiresIn, paths: allowed }),
    });
    if (!res.ok) return out;
    const rows = await res.json().catch(() => []) as { path?: string; signedURL?: string | null; error?: string | null }[];
    for (const r of Array.isArray(rows) ? rows : []) {
      if (r?.path && r.signedURL && !r.error && allowed.includes(r.path)) {
        out[r.path] = /^https?:\/\//.test(r.signedURL) ? r.signedURL : `${base}/storage/v1${r.signedURL}`;
      }
    }
    return out;
  };
}

type PhotoRow = Record<string, unknown> & { storage_path?: unknown };

/** Swaps each photo's storage_path for signed_url (+ when it expires). Never returns the raw path. */
async function signRows(rows: PhotoRow[], extras: ToolExtras, now: number): Promise<{ rows: Record<string, unknown>[]; signed: boolean }> {
  const paths = rows.map((r) => r.storage_path).filter((p): p is string => typeof p === "string");
  let urls: Record<string, string | null> = {};
  let signed = false;
  if (paths.length && extras.signUrls) {
    try {
      urls = await extras.signUrls(JOB_PHOTO_BUCKET, ownedPaths(extras.userId, paths), SIGNED_URL_SECONDS);
      signed = true;
    } catch {
      urls = {};
    }
  }
  const expires = new Date(now + SIGNED_URL_SECONDS * 1000).toISOString();
  return {
    signed,
    rows: rows.map(({ storage_path, ...rest }) => {
      const url = typeof storage_path === "string" ? urls[storage_path] ?? null : null;
      return { ...rest, signed_url: url, url_expires_at: url ? expires : null };
    }),
  };
}

/** list_job_photos result: {photos, count, url_note}. */
export async function signJobPhotos(data: unknown, extras: ToolExtras, now = Date.now()) {
  const rows = Array.isArray(data) ? data as PhotoRow[] : [];
  const { rows: photos, signed } = await signRows(rows, extras, now);
  const anyUrl = photos.some((p) => p.signed_url);
  return {
    photos,
    count: photos.length,
    url_note: photos.length === 0
      ? "No photos match."
      : signed && anyUrl
      ? `Download links work for ${SIGNED_URL_SECONDS / 60} minutes. Save each into its suggested_folder as file_name, then call mark_job_photos_saved with the ids you saved.`
      : "Download links aren't available right now; try again later. Don't mark these saved.",
  };
}

/** list_social_posts result: each post's `photos` get signed URLs the same way. */
export async function signPostPhotos(data: unknown, extras: ToolExtras, now = Date.now()) {
  if (!Array.isArray(data)) return data;
  const posts = data as Record<string, unknown>[];
  const all = posts.flatMap((p) => Array.isArray(p.photos) ? p.photos as PhotoRow[] : []);
  if (all.length === 0) return posts;
  const { rows } = await signRows(all, extras, now);
  let i = 0;
  return posts.map((p) => Array.isArray(p.photos) ? { ...p, photos: (p.photos as unknown[]).map(() => rows[i++]) } : p);
}

const isoDateTime = z.iso.datetime({ offset: true });
const normalizeTime = (v: string) =>
  v.replace(/^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2})(?=Z|[+-])/i, "$1:00")
    .replace(/([+-]\d{2})(\d{2})$/, "$1:$2")
    .replace(/(T[\d:.]+[+-]\d{2})$/, "$1:00");
const since = z.string().refine((v) => /^\d{4}-\d{2}-\d{2}$/.test(v) || isoDateTime.safeParse(normalizeTime(v)).success, {
  message: "Use YYYY-MM-DD or ISO 8601 with an offset",
}).describe("YYYY-MM-DD or ISO 8601 date-time");

type PhotoSpec<S extends z.ZodType> = {
  description: string;
  schema: S;
  toRpc: (input: z.infer<S>) => { fn: string; args: Record<string, unknown> };
  after?: (result: unknown, extras: ToolExtras) => Promise<unknown>;
};
const tool = <S extends z.ZodType>(spec: PhotoSpec<S>) => spec;

export const JOB_PHOTO_TOOLS = {
  list_job_photos: tool({
    description: "Lawn Bros job photos the user took in Forge (before / after pictures of jobs, and quote photos / videos of leads), newest first, with a download link for each (signed_url, valid 1 hour), suggested_folder (\"Lawn Bros/Before and After/<YYYY-MM-DD> <job>/before|after\") and file_name. Use not_saved_only: true to get the ones not copied to the computer yet; after saving them call mark_job_photos_saved. Prefer these real photos for Lawn Bros posts (before / after kinds).",
    schema: z.strictObject({
      job: z.string().trim().min(1).max(200).optional().describe("Job or lead id, or part of the label (customer / service)"),
      kind: z.enum(PHOTO_KINDS).optional(),
      since: since.optional(),
      not_saved_only: z.boolean().optional().describe("Only photos not marked saved to the computer yet"),
      limit: z.int().min(1).max(200).optional().describe("Default 50"),
    }),
    toRpc: (i) => ({
      fn: "ai_list_job_photos",
      args: { p_job: i.job ?? null, p_kind: i.kind ?? null, p_since: i.since ? normalizeTime(i.since) : null, p_not_saved_only: i.not_saved_only ?? false, p_limit: i.limit ?? 50 },
    }),
    after: signJobPhotos,
  }),

  mark_job_photos_saved: tool({
    description: "Lawn Bros job photos: record that these photos are saved on the user's computer (call after downloading them from list_job_photos). Returns {updated, not_found}.",
    schema: z.strictObject({
      ids: z.array(z.uuid()).min(1).max(200),
      folder_note: z.string().trim().min(1).max(500).optional().describe("Where they were saved, e.g. the folder path"),
    }),
    toRpc: (i) => ({ fn: "ai_mark_job_photos_saved", args: { p_ids: [...new Set(i.ids)], p_folder_note: i.folder_note ?? null } }),
  }),
};
