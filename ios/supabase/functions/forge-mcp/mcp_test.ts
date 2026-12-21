import { assert, assertEquals } from "jsr:@std/assert@1";
import { dbErrorMessage, handleBody, handleMessage, keyFrom, MAX_BATCH, MCP_TOOLS, sha256Hex } from "./mcp.ts";

const noTools = () => Promise.resolve({ ok: false as const, error: "unused" });

Deno.test("initialize echoes a supported protocol version", async () => {
  const r = await handleMessage({ jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-03-26" } }, noTools);
  // deno-lint-ignore no-explicit-any
  const res = (r as any).result;
  assertEquals(res.protocolVersion, "2025-03-26");
  assertEquals(res.serverInfo.name, "forge");
  assert(res.capabilities.tools);
  // deno-lint-ignore no-explicit-any
  assertEquals(((await handleMessage({ id: 2, method: "initialize", params: { protocolVersion: "1999" } }, noTools)) as any).result.protocolVersion, "2025-06-18");
});

Deno.test("notifications get no response", async () => {
  assertEquals(await handleMessage({ jsonrpc: "2.0", method: "notifications/initialized" }, noTools), null);
});

Deno.test("tools/list has get_context and the assistant's tools with schemas", async () => {
  // deno-lint-ignore no-explicit-any
  const tools = ((await handleMessage({ id: 1, method: "tools/list" }, noTools)) as any).result.tools;
  const names = tools.map((t: { name: string }) => t.name);
  for (const n of ["get_context", "create_reminder", "update_reminder", "upsert_item", "query_area", "search_all"]) assert(names.includes(n), n);
  assert(tools.every((t: { inputSchema: { type: string } }) => t.inputSchema.type === "object"));
  assertEquals(new Set(names).size, names.length);
});

Deno.test("tools/call returns text content, errors as isError", async () => {
  const call = (name: string) => name === "list_reminders"
    ? Promise.resolve({ ok: true as const, result: [{ title: "Dentist" }], deviceAction: null })
    : Promise.resolve({ ok: false as const, error: "invalid_arguments: id" });
  // deno-lint-ignore no-explicit-any
  const good = ((await handleMessage({ id: 1, method: "tools/call", params: { name: "list_reminders", arguments: {} } }, call)) as any).result;
  assertEquals(JSON.parse(good.content[0].text)[0].title, "Dentist");
  assertEquals(good.isError, undefined);
  // deno-lint-ignore no-explicit-any
  const bad = ((await handleMessage({ id: 2, method: "tools/call", params: { name: "update_reminder", arguments: {} } }, call)) as any).result;
  assertEquals(bad.isError, true);
  // deno-lint-ignore no-explicit-any
  const unknown = (await handleMessage({ id: 3, method: "tools/call", params: { name: "drop_tables" } }, call)) as any;
  assertEquals(unknown.error.code, -32602);
});

Deno.test("a throwing tool becomes a generic error", async () => {
  // deno-lint-ignore no-explicit-any
  const r = ((await handleMessage({ id: 1, method: "tools/call", params: { name: "get_context" } }, () => Promise.reject(new Error("secret db detail")))) as any).result;
  assertEquals(r.isError, true);
  assertEquals(r.content[0].text, "internal_error");
});

Deno.test("unknown method and bad requests", async () => {
  // deno-lint-ignore no-explicit-any
  assertEquals(((await handleMessage({ id: 1, method: "resources/list" }, noTools)) as any).error.code, -32601);
  // deno-lint-ignore no-explicit-any
  assertEquals(((await handleMessage([1], noTools)) as any).error.code, -32600);
});

Deno.test("key from header, path or query", () => {
  const k = "fk_" + "a".repeat(64);
  assertEquals(keyFrom(new Request("https://x/functions/v1/forge-mcp", { headers: { Authorization: `Bearer ${k}` } })), k);
  assertEquals(keyFrom(new Request(`https://x/functions/v1/forge-mcp/k/${k}`)), k);
  assertEquals(keyFrom(new Request(`https://x/functions/v1/forge-mcp?key=${k}`)), k);
  assertEquals(keyFrom(new Request("https://x/functions/v1/forge-mcp", { headers: { Authorization: "Bearer eyJhbGc" } })), null);
});

Deno.test("sha256 matches Postgres encode(sha256(...), 'hex')", async () => {
  assertEquals(await sha256Hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
  assert(MCP_TOOLS.length > 30);
});

Deno.test("notifications and client responses never get a response body", async () => {
  // A request method sent without an id is a notification: no response, and it is not executed.
  let called = false;
  const spy = () => { called = true; return Promise.resolve({ ok: true as const, result: {}, deviceAction: null }); };
  assertEquals(await handleMessage({ jsonrpc: "2.0", method: "tools/list" }, spy), null);
  assertEquals(await handleMessage({ jsonrpc: "2.0", method: "initialize", params: {} }, spy), null);
  assertEquals(await handleMessage({ jsonrpc: "2.0", method: "tools/call", params: { name: "get_context" } }, spy), null);
  assertEquals(await handleMessage({ jsonrpc: "2.0", method: "notifications/cancelled", params: { requestId: 1 } }, spy), null);
  assert(!called);
  // JSON-RPC responses from the client are accepted (202), not answered with an error.
  assertEquals(await handleMessage({ jsonrpc: "2.0", id: 7, result: {} }, spy), null);
  assertEquals(await handleMessage({ jsonrpc: "2.0", id: 7, error: { code: -1, message: "x" } }, spy), null);
});

Deno.test("request ids must be strings or numbers", async () => {
  // deno-lint-ignore no-explicit-any
  const r = (await handleMessage({ jsonrpc: "2.0", id: null, method: "ping" }, noTools)) as any;
  assertEquals(r.error.code, -32600);
  assertEquals(r.id, null);
  // deno-lint-ignore no-explicit-any
  assertEquals(((await handleMessage({ jsonrpc: "2.0", id: "a", method: "ping" }, noTools)) as any).result, {});
});

Deno.test("bearer scheme is case-insensitive", () => {
  const k = "fk_" + "b".repeat(64);
  assertEquals(keyFrom(new Request("https://x/f", { headers: { Authorization: `bearer ${k}` } })), k);
  assertEquals(keyFrom(new Request("https://x/f", { headers: { Authorization: `BEARER  ${k}` } })), k);
});

Deno.test("database errors: function errors pass, internals don't", () => {
  const orig = console.error;
  console.error = () => {};
  try {
    assertEquals(dbErrorMessage({ code: "P0001", message: "area_not_found: Gym" }), "area_not_found: Gym");
    assertEquals(dbErrorMessage({ code: "22P02", message: "invalid input syntax for type uuid: \"x\"" }), "invalid input syntax for type uuid: \"x\"");
    assertEquals(dbErrorMessage({ code: "23502", message: "null value in column \"amount\"" }), "null value in column \"amount\"");
    assertEquals(dbErrorMessage({ code: "ECONNREFUSED", message: "connect ECONNREFUSED 10.0.0.5:5432" }), "database_error");
    assertEquals(dbErrorMessage({ code: "42501", message: "permission denied for table connector_keys" }), "database_error");
    assertEquals(dbErrorMessage(new Error("password authentication failed for user \"postgres\"")), "database_error");
  } finally {
    console.error = orig;
  }
});

Deno.test("rate limiter: per key, sliding window, idle keys pruned", async () => {
  const { RateLimiter } = await import("./mcp.ts");
  const rl = new RateLimiter(2, 1000);
  assert(rl.allowed("a", 0) && rl.allowed("a", 10));
  assert(!rl.allowed("a", 20));
  assert(rl.allowed("b", 20));
  assert(rl.allowed("a", 1500));          // window passed
  for (let i = 0; i < 1100; i++) rl.allowed("k" + i, 2000);
  rl.allowed("x", 10_000);                // all others idle → pruned
  assert(rl.size < 10);
});

Deno.test("tool annotations mark lookups read-only and deletes destructive", () => {
  const by = (n: string) => MCP_TOOLS.find((t) => t.name === n)!.annotations;
  assertEquals(by("list_friends"), { readOnlyHint: true });
  assertEquals(by("get_context"), { readOnlyHint: true });
  assertEquals(by("delete_person"), { readOnlyHint: false, destructiveHint: true });
  assertEquals(by("forget"), { readOnlyHint: false, destructiveHint: true });
  assertEquals(by("log_interaction"), { readOnlyHint: false, destructiveHint: false });
});

Deno.test("batches: responses for requests only, in order; empty, oversized and nested batches are invalid", async () => {
  const order: string[] = [];
  const call = (name: string) => { order.push(name); return Promise.resolve({ ok: true as const, result: name, deviceAction: null }); };
  const res = (await handleBody([
    { jsonrpc: "2.0", id: 1, method: "ping" },
    { jsonrpc: "2.0", method: "notifications/initialized" },
    { jsonrpc: "2.0", id: "b", method: "tools/call", params: { name: "list_reminders", arguments: {} } },
    { jsonrpc: "2.0", id: 3, method: "tools/call", params: { name: "query_area", arguments: {} } },
    [{ id: 9, method: "ping" }],
  ], call)) as { id: unknown; error?: { code: number } }[];
  assertEquals(res.map((r) => r.id), [1, "b", 3, null]);
  assertEquals(res[3].error?.code, -32600);
  assertEquals(order, ["list_reminders", "query_area"]);
  assertEquals(await handleBody([{ jsonrpc: "2.0", method: "notifications/initialized" }], noTools), null);
  // deno-lint-ignore no-explicit-any
  assertEquals(((await handleBody([], noTools)) as any).error.code, -32600);
  const big = Array.from({ length: MAX_BATCH + 1 }, (_, i) => ({ id: i, method: "tools/call", params: { name: "list_reminders" } }));
  order.length = 0;
  // deno-lint-ignore no-explicit-any
  assertEquals(((await handleBody(big, call)) as any).error.code, -32600);
  assertEquals(order, []);
  // A single message still gets a single response.
  // deno-lint-ignore no-explicit-any
  assertEquals(((await handleBody({ id: 7, method: "ping" }, noTools)) as any).id, 7);
});
