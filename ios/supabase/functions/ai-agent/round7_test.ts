// Round 7: documents can be deleted from chat (Confirm card only), and the prompt knows about YMCA pay.
import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import { SYSTEM_PROMPT } from "./agent.ts";
import { proposeDelete } from "./confirm_deletes.ts";
import { APP_CONFIRM_ONLY_TOOLS, DEVICE_ONLY_TOOLS, runTool, TOOLS } from "./tools.ts";
import { MCP_TOOLS } from "../forge-mcp/mcp.ts";

const ID = "6f1c1d7e-2b9a-4c56-9a1e-5d2f3b4c5d6e";

Deno.test("delete_document: a Confirm card with the document's title and the exact database call", async () => {
  const seen: string[] = [];
  const out = await proposeDelete("delete_document", { id: ID }, (table, id) => {
    seen.push(`${table}:${id}`);
    return Promise.resolve({ data: { id, title: "Passport", file_path: "u/passport.pdf" }, error: null });
  });
  assertEquals(seen, [`documents:${ID}`]);
  assert(out.ok);
  if (!out.ok) return;
  // deno-lint-ignore no-explicit-any
  const a = out.deviceAction as any;
  assertEquals(a.type, "dashboard.delete");
  assertEquals(a.summary, 'Delete document "Passport"?');
  assertEquals(a.payload, { tool: "delete_document", fn: "ai_delete_document", args: { p_id: ID }, title: "Passport" });
});

Deno.test("delete_document: an unknown id gets no card; bad ids are refused", async () => {
  const none = await proposeDelete("delete_document", { id: ID }, () => Promise.resolve({ data: null, error: null }));
  assert(!none.ok);
  const bad = await proposeDelete("delete_document", { id: "passport" }, () => Promise.resolve({ data: null, error: null }));
  assertEquals(bad, { ok: false, error: "invalid_arguments" });
});

Deno.test("delete_document is never on the connector (it can't remove the stored file)", () => {
  assert("delete_document" in TOOLS);
  assert(APP_CONFIRM_ONLY_TOOLS.has("delete_document"));
  assert(!DEVICE_ONLY_TOOLS.has("delete_document"));
  assert(!MCP_TOOLS.some((t) => t.name === "delete_document"));
  // Other deletes stay on the connector as before.
  assert(MCP_TOOLS.some((t) => t.name === "delete_reminder"));
});

Deno.test("delete_document calls ai_delete_document with the id only", async () => {
  const calls: unknown[] = [];
  const out = await runTool("delete_document", { id: ID }, (fn, args) => {
    calls.push({ fn, args });
    return Promise.resolve({ data: { action: "deleted", title: "Passport" }, error: null });
  });
  assert(out.ok);
  assertEquals(calls, [{ fn: "ai_delete_document", args: { p_id: ID } }]);
});

Deno.test("prompt: answers pay from the phone and routes documents", () => {
  assert(SYSTEM_PROMPT.includes("YMCA pay"));
  assert(SYSTEM_PROMPT.includes("delete_document"));
});
