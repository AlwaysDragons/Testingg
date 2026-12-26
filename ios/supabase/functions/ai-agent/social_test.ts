import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";
import { DEVICE_ONLY_TOOLS, runTool, TOOL_DEFINITIONS } from "./tools.ts";
import { mergeMetrics, normalizePlatform } from "./social_tools.ts";
import { MCP_TOOLS, toolAnnotations } from "../forge-mcp/mcp.ts";

const SOCIAL = ["log_social_posts", "update_social_metrics", "list_social_posts", "get_social_summary"];

/** Runs a tool with a fake database and returns the one call it made. */
const call = async (name: string, input: unknown) => {
  const calls: { fn: string; args: Record<string, unknown> }[] = [];
  const out = await runTool(name, input, async (fn, args) => {
    calls.push({ fn, args });
    return { data: { ok: true }, error: null };
  });
  if (!out.ok) throw new Error(out.error);
  assertEquals(calls.length, 1);
  return calls[0];
};
const rejects = async (name: string, input: unknown) => {
  const out = await runTool(name, input, () => {
    throw new Error("must not reach the database");
  });
  assert(!out.ok, `${name} should reject ${JSON.stringify(input)}`);
  return out.error;
};

Deno.test("social tools reach the MCP connector and the in-app assistant", () => {
  for (const name of SOCIAL) {
    assert(TOOL_DEFINITIONS.some((t) => t.name === name), name);
    assert(MCP_TOOLS.some((t) => t.name === name), name);
    assert(!DEVICE_ONLY_TOOLS.has(name), name);
  }
  assertEquals(toolAnnotations("list_social_posts"), { readOnlyHint: true });
  assertEquals(toolAnnotations("get_social_summary"), { readOnlyHint: true });
  assertEquals(toolAnnotations("log_social_posts"), { readOnlyHint: false, destructiveHint: false });
  const schema = TOOL_DEFINITIONS.find((t) => t.name === "log_social_posts")!.input_schema as unknown as { properties: Record<string, unknown> };
  assert("posts" in schema.properties);
});

Deno.test("platform names and aliases", () => {
  assertEquals(normalizePlatform("Facebook"), "facebook");
  assertEquals(normalizePlatform("IG"), "instagram");
  assertEquals(normalizePlatform("Google Business Profile"), "google_business");
  assertEquals(normalizePlatform("google-business"), "google_business");
  assertEquals(normalizePlatform("Twitter"), "x");
  assertEquals(normalizePlatform("other"), "other");
  assertEquals(normalizePlatform("myspace"), null);
});

Deno.test("log_social_posts: normalized args, undefined left out", async () => {
  const c = await call("log_social_posts", {
    posts: [
      { platform: "FB", title: " Leaf cleanup ", posted_at: "2026-12-20T09:00-0600", metrics: { likes: 4 }, external_id: "123_456" },
      { platform: "nextdoor", status: "scheduled", scheduled_for: "2026-12-27T08:00:00-06:00" },
    ],
  });
  assertEquals(c.fn, "ai_log_social_posts");
  assertEquals(c.args.p_posts, [
    { platform: "facebook", title: "Leaf cleanup", posted_at: "2026-12-20T09:00:00-06:00", metrics: { likes: 4 }, external_id: "123_456" },
    { platform: "nextdoor", status: "scheduled", scheduled_for: "2026-12-27T08:00:00-06:00" },
  ]);
});

Deno.test("log_social_posts validation", async () => {
  assertMatch(await rejects("log_social_posts", { posts: [] }), /invalid_arguments/);
  assertMatch(await rejects("log_social_posts", { posts: [{ platform: "myspace" }] }), /Use one of/);
  assertMatch(await rejects("log_social_posts", { posts: [{ platform: "facebook", status: "live" }] }), /invalid_arguments/);
  assertMatch(await rejects("log_social_posts", { posts: [{ platform: "facebook", posted_at: "2026-12-20T09:00:00" }] }), /offset/);
  assertMatch(await rejects("log_social_posts", { posts: [{ platform: "facebook", metrics: { likes: -1 } }] }), /invalid_arguments/);
  assertMatch(await rejects("log_social_posts", { posts: [{ platform: "facebook", metrics: { Likes: 1 } }] }), /metrics\.Likes/);
  assertMatch(await rejects("log_social_posts", { posts: [{ platform: "facebook", post_url: "facebook.com/x" }] }), /http/);
  assertMatch(await rejects("log_social_posts", { posts: [{ platform: "facebook", pin: "1234" }] }), /invalid_arguments/);
  const many = Array.from({ length: 51 }, () => ({ platform: "facebook" }));
  assertMatch(await rejects("log_social_posts", { posts: many }), /invalid_arguments/);
});

Deno.test("update_social_metrics needs a way to find the post", async () => {
  assertMatch(await rejects("update_social_metrics", { updates: [{ metrics: { views: 10 } }] }), /Pass id/);
  assertMatch(await rejects("update_social_metrics", { updates: [{ external_id: "1", metrics: { views: 10 } }] }), /Pass id/);
  const c = await call("update_social_metrics", {
    updates: [
      { platform: "Instagram", external_id: "abc", metrics: { views: 120, likes: 9 }, as_of: "2026-12-26T10:00:00Z" },
      { post_url: "https://www.facebook.com/lawnbros/posts/1", metrics: { leads: 1 } },
    ],
  });
  assertEquals(c.fn, "ai_update_social_metrics");
  assertEquals((c.args.p_updates as unknown[])[0], { platform: "instagram", external_id: "abc", metrics: { views: 120, likes: 9 }, as_of: "2026-12-26T10:00:00Z" });
});

Deno.test("list_social_posts and get_social_summary args", async () => {
  const l = await call("list_social_posts", { since: "2026-11-26", platform: "TikTok" });
  assertEquals(l, { fn: "ai_list_social_posts", args: { p_platform: "tiktok", p_status: null, p_since: "2026-11-26", p_limit: 30 } });
  assertMatch(await rejects("list_social_posts", { limit: 101 }), /invalid_arguments/);
  assertMatch(await rejects("list_social_posts", { since: "last month" }), /YYYY-MM-DD/);
  assertEquals(await call("get_social_summary", {}), { fn: "ai_social_summary", args: { p_days: 7 } });
  assertEquals(await call("get_social_summary", { days: 30 }), { fn: "ai_social_summary", args: { p_days: 30 } });
});

Deno.test("metrics merge: numbers keep the larger value, old keys stay", () => {
  assertEquals(mergeMetrics({ views: 100, likes: 5 }, { views: 80, likes: 7, leads: 1 }), { views: 100, likes: 7, leads: 1 });
  assertEquals(mergeMetrics({}, { views: 3 }), { views: 3 });
  assertEquals(mergeMetrics({ views: 3 }, {}), { views: 3 });
});
