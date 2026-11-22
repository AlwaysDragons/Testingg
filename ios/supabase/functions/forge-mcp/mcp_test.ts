import { assert, assertEquals } from "jsr:@std/assert@1";
import { handleMessage, keyFrom, MCP_TOOLS, sha256Hex } from "./mcp.ts";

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
