import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";
import { DEVICE_ONLY_TOOLS, runTool, TOOL_DEFINITIONS } from "./tools.ts";
import { JOB_PHOTO_BUCKET, ownedPaths, signJobPhotos, signPostPhotos, storageSigner, type ToolExtras } from "./job_photos_tools.ts";
import { canonicalMetrics, mergeMetrics } from "./social_tools.ts";
import { MCP_TOOLS, toolAnnotations } from "../forge-mcp/mcp.ts";
import { progressLabel } from "./progress.ts";

const UID = "11111111-1111-1111-1111-111111111111";
const P1 = `${UID}/job-J1/a.jpg`;
const P2 = `${UID}/job-J1/b.jpg`;
const NOW = Date.parse("2026-12-30T12:00:00Z");

const fakeSigner = (calls: { bucket: string; paths: string[]; exp: number }[] = []): ToolExtras => ({
  userId: UID,
  signUrls: async (bucket, paths, exp) => {
    calls.push({ bucket, paths, exp });
    return Object.fromEntries(paths.map((p) => [p, `https://x.test/sign/${p}?token=t`]));
  },
});

Deno.test("job photo tools reach the connector and the assistant", () => {
  for (const name of ["list_job_photos", "mark_job_photos_saved"]) {
    assert(TOOL_DEFINITIONS.some((t) => t.name === name), name);
    assert(MCP_TOOLS.some((t) => t.name === name), name);
    assert(!DEVICE_ONLY_TOOLS.has(name), name);
  }
  assertEquals(toolAnnotations("list_job_photos"), { readOnlyHint: true });
  assertEquals(toolAnnotations("mark_job_photos_saved"), { readOnlyHint: false, destructiveHint: false });
});

Deno.test("list_job_photos: args, then signed URLs replace storage paths", async () => {
  const calls: { bucket: string; paths: string[]; exp: number }[] = [];
  let rpcArgs: unknown;
  const out = await runTool("list_job_photos", { not_saved_only: true, kind: "before", since: "2026-12-01" }, async (fn, args) => {
    rpcArgs = { fn, args };
    return { data: [{ id: "a", kind: "before", storage_path: P1 }, { id: "b", kind: "before", storage_path: P2 }], error: null };
  }, fakeSigner(calls));
  assert(out.ok);
  assertEquals(rpcArgs, { fn: "ai_list_job_photos", args: { p_job: null, p_kind: "before", p_since: "2026-12-01", p_not_saved_only: true, p_limit: 50 } });
  assertEquals(calls, [{ bucket: JOB_PHOTO_BUCKET, paths: [P1, P2], exp: 3600 }]);
  // deno-lint-ignore no-explicit-any
  const r = out.result as any;
  assertEquals(r.count, 2);
  assertEquals(r.photos[0].signed_url, `https://x.test/sign/${P1}?token=t`);
  assert(!("storage_path" in r.photos[0]), "raw path never returned");
  assertMatch(r.url_note, /mark_job_photos_saved/);
});

Deno.test("list_job_photos without a signer: no links, and says not to mark them saved", async () => {
  const r = await signJobPhotos([{ id: "a", storage_path: P1 }], {}, NOW);
  assertEquals(r.photos, [{ id: "a", signed_url: null, url_expires_at: null }]);
  assertMatch(r.url_note, /Don't mark/);
  assertEquals((await signJobPhotos([], fakeSigner(), NOW)).url_note, "No photos match.");
  const failing: ToolExtras = { signUrls: () => Promise.reject(new Error("down")) };
  assertEquals((await signJobPhotos([{ id: "a", storage_path: P1 }], failing, NOW)).photos[0].signed_url, null);
});

Deno.test("list_job_photos validation", async () => {
  const bad = (input: unknown) => runTool("list_job_photos", input, () => { throw new Error("must not reach the database"); });
  assert(!(await bad({ kind: "selfie" })).ok);
  assert(!(await bad({ limit: 201 })).ok);
  assert(!(await bad({ since: "last week" })).ok);
  assert(!(await bad({ bucket: "photos" })).ok);
});

Deno.test("mark_job_photos_saved: uuids only, de-duplicated", async () => {
  let rpc: unknown;
  const id = "aaaaaaaa-0000-4000-8000-000000000001";
  const out = await runTool("mark_job_photos_saved", { ids: [id, id], folder_note: "Lawn Bros/Before and After/2026-12-20 Smith" }, async (fn, args) => {
    rpc = { fn, args };
    return { data: { updated: 1, not_found: [] }, error: null };
  });
  assert(out.ok);
  assertEquals(rpc, { fn: "ai_mark_job_photos_saved", args: { p_ids: [id], p_folder_note: "Lawn Bros/Before and After/2026-12-20 Smith" } });
  assert(!(await runTool("mark_job_photos_saved", { ids: ["nope"] }, () => { throw new Error("no"); })).ok);
  assert(!(await runTool("mark_job_photos_saved", { ids: [] }, () => { throw new Error("no"); })).ok);
});

Deno.test("ownedPaths: only the user's folder, no traversal", () => {
  assertEquals(ownedPaths(UID, [P1, P1, `22222222-2222-2222-2222-222222222222/x.jpg`, `${UID}/../x.jpg`, `/${UID}/x.jpg`, `${UID}/a b.jpg`]), [P1]);
  assertEquals(ownedPaths(undefined, [P1, "x/../y"]), [P1]);
});

Deno.test("storageSigner: one sign call, relative links made absolute, foreign paths never sent", async () => {
  const sent: { url: string; init: RequestInit }[] = [];
  const fakeFetch = (async (url: string, init: RequestInit) => {
    sent.push({ url, init });
    return new Response(JSON.stringify([
      { path: P1, signedURL: `/object/sign/${JOB_PHOTO_BUCKET}/${P1}?token=abc`, error: null },
      { path: P2, signedURL: null, error: "not found" },
    ]), { status: 200 });
  }) as unknown as typeof fetch;
  const sign = storageSigner("https://proj.supabase.co/", { Authorization: "Bearer jwt", apikey: "anon" }, fakeFetch, UID);
  const out = await sign(JOB_PHOTO_BUCKET, [P1, P2, "33333333-3333-3333-3333-333333333333/x.jpg"], 3600);
  assertEquals(sent.length, 1);
  assertEquals(sent[0].url, `https://proj.supabase.co/storage/v1/object/sign/${JOB_PHOTO_BUCKET}`);
  assertEquals(JSON.parse(sent[0].init.body as string), { expiresIn: 3600, paths: [P1, P2] });
  assertEquals(out[P1], `https://proj.supabase.co/storage/v1/object/sign/${JOB_PHOTO_BUCKET}/${P1}?token=abc`);
  assertEquals(out[P2], null);
  assertEquals(out["33333333-3333-3333-3333-333333333333/x.jpg"], null);
  // Other buckets are never signed here.
  assertEquals(await sign("documents", [P1], 60), { [P1]: null });
  assertEquals(sent.length, 1);
});

Deno.test("list_social_posts: each post's photos get signed links in order", async () => {
  const posts = [
    { id: "p1", photos: [{ id: "a", kind: "before", storage_path: P1 }, { id: "b", kind: "after", storage_path: P2 }], image_note: "Before/after" },
    { id: "p2", photos: [], image_url: "https://x.test/poster.jpg" },
  ];
  // deno-lint-ignore no-explicit-any
  const out = await signPostPhotos(posts, fakeSigner(), NOW) as any[];
  assertEquals(out[0].photos.map((p: { id: string }) => p.id), ["a", "b"]);
  assertEquals(out[0].photos[1].signed_url, `https://x.test/sign/${P2}?token=t`);
  assertEquals(out[0].image_note, "Before/after");
  assertEquals(out[1], posts[1]);
  const r = await runTool("list_social_posts", {}, async () => ({ data: posts, error: null }), fakeSigner());
  assert(r.ok);
});

Deno.test("log_social_posts records the picture with the caption", async () => {
  let args: unknown;
  const id = "aaaaaaaa-0000-4000-8000-000000000002";
  const out = await runTool("log_social_posts", {
    posts: [{ platform: "Nextdoor", caption: "Fresh edges on Oak St", photo_ids: [id, id], image_note: "Before/after of the front edge", image_url: "https://x.test/a.jpg" }],
  }, async (_fn, a) => {
    args = a;
    return { data: { inserted: 1 }, error: null };
  });
  assert(out.ok);
  assertEquals(args, { p_posts: [{ platform: "nextdoor", caption: "Fresh edges on Oak St", photo_ids: [id], image_note: "Before/after of the front edge", image_url: "https://x.test/a.jpg" }] });
  assert(!(await runTool("log_social_posts", { posts: [{ platform: "nextdoor", photo_ids: ["x"] }] }, () => { throw new Error("no"); })).ok);
});

Deno.test("Nextdoor metric names: reactions / hearts are likes, impressions are views", async () => {
  assertEquals(canonicalMetrics({ reactions: 5, hearts: 7, impressions: 120, views: 100, leads: 1 }), { likes: 7, views: 120, leads: 1 });
  assertEquals(canonicalMetrics({ comment_count: 2, reposts: 1, likes: null }), { comments: 2, shares: 1 });
  assertEquals(mergeMetrics({ reactions: 9, views: 50 } as Record<string, number>, { likes: 4, impressions: 0 }), { likes: 9, views: 50 });
  let args: unknown;
  await runTool("update_social_metrics", { updates: [{ platform: "nextdoor", external_id: "nd1", metrics: { reactions: 12, impressions: 340 } }] }, async (_fn, a) => {
    args = a;
    return { data: {}, error: null };
  });
  assertEquals(args, { p_updates: [{ platform: "nextdoor", external_id: "nd1", metrics: { likes: 12, views: 340 } }] });
});

Deno.test("progress labels for job photo tools", () => {
  assertEquals(progressLabel("list_job_photos", {}), "Checking job photos");
});
