import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";
import { type ConfirmAction, DEVICE_ONLY_TOOLS, runTool, TOOL_DEFINITIONS } from "./tools.ts";
import { SYSTEM_PROMPT } from "./agent.ts";
import { MCP_TOOLS } from "../forge-mcp/mcp.ts";

const noDb = () => {
  throw new Error("gmail tools must not call the database");
};
const propose = async (name: string, input: unknown) => {
  const out = await runTool(name, input, noDb);
  if (!out.ok) throw new Error(out.error);
  return { result: out.result as Record<string, unknown>, action: out.deviceAction as ConfirmAction };
};
const rejects = async (name: string, input: unknown) => {
  const out = await runTool(name, input, noDb);
  assert(!out.ok, `${name} should reject ${JSON.stringify(input)}`);
  return out.error;
};

Deno.test("gmail tools: listed for the assistant, device-only, left out of the MCP connector", () => {
  for (const n of ["gmail_create_draft", "gmail_send"]) {
    assert(TOOL_DEFINITIONS.some((t) => t.name === n), n);
    assert(DEVICE_ONLY_TOOLS.has(n), n);
    assert(!MCP_TOOLS.some((t) => t.name === n), n);
  }
  assertEquals([...DEVICE_ONLY_TOOLS].filter((n) => n.startsWith("gmail_")).sort(), ["gmail_create_draft", "gmail_send"]);
});

Deno.test("gmail_create_draft: a confirm card with the exact fields, nothing sent", async () => {
  const { result, action } = await propose("gmail_create_draft", {
    to: ["sam@example.com"], subject: "Quote for Saturday", body: "Hey Sam,\n\nSaturday at 9 works.\n\nThanks,\nRaoul", to_name: "Sam Lee",
  });
  assertEquals(action.type, "gmail.draft.create");
  assertEquals(action.needs_confirmation, true);
  assertEquals(action.summary, 'Save a Gmail draft to "Sam Lee": "Quote for Saturday"');
  assertEquals(action.payload.to, ["sam@example.com"]);
  assertEquals(action.payload.body, "Hey Sam,\n\nSaturday at 9 works.\n\nThanks,\nRaoul");
  assert(!("cc" in action.payload));
  assertMatch(String(result.note), /Not applied yet/);
});

Deno.test("gmail_create_draft: replies need only the message id; new emails need to and subject; addresses checked", async () => {
  const { action } = await propose("gmail_create_draft", { reply_to_message_id: "18c9f2a3b4d5e6f7", body: "Sounds good." });
  assertEquals(action.summary, 'Save a Gmail draft to "the sender"');
  assertEquals(action.payload.reply_to_message_id, "18c9f2a3b4d5e6f7");
  const named = await propose("gmail_create_draft", { to: ["Sam Lee <sam@example.com>"], subject: "Hi", body: "x" });
  assertEquals(named.action.payload.to, ["Sam Lee <sam@example.com>"]);

  assertMatch(await rejects("gmail_create_draft", { to: ["sam@example.com"], body: "no subject" }), /to and subject/);
  assertMatch(await rejects("gmail_create_draft", { subject: "x", body: "no recipient" }), /to and subject/);
  assert(await rejects("gmail_create_draft", { to: ["not-an-email"], subject: "x", body: "y" }));
  assert(await rejects("gmail_create_draft", { to: ["a@b.co\r\nBcc: evil@x.com"], subject: "x", body: "y" }));
  assert(await rejects("gmail_create_draft", { to: ["sam@example.com"], subject: "x", body: "" }));
  assert(await rejects("gmail_create_draft", { reply_to_message_id: "m:18c9f2", body: "y" }));
  assert(await rejects("gmail_create_draft", { to: ["sam@example.com"], subject: "x", body: "y", send: true }));
});

Deno.test("gmail_send: asks first, by draft id or fields; never both", async () => {
  const { action } = await propose("gmail_send", { to: ["sam@example.com"], subject: "Invoice", body: "Attached is nothing.", to_name: "Sam" });
  assertEquals(action.type, "gmail.send");
  assertEquals(action.needs_confirmation, true);
  assertEquals(action.summary, 'Send email to "Sam"?');
  const { action: byDraft } = await propose("gmail_send", { draft_id: "r-4815162342" });
  assertEquals(byDraft.summary, "Send your saved Gmail draft?");
  assertEquals(byDraft.payload, { draft_id: "r-4815162342" });

  assertMatch(await rejects("gmail_send", {}), /draft_id/);
  assertMatch(await rejects("gmail_send", { draft_id: "r-1234", body: "x", to: ["a@b.co"], subject: "s" }), /not both/);
  assert(await rejects("gmail_send", { to: ["a@b.co"], subject: "no body" }));
  assert(await rejects("gmail_send", { draft_id: "../drafts" }));
});

Deno.test("system prompt: drafts in the user's style; never send without Confirm; sent can't be undone", () => {
  for (const s of ["gmail_create_draft", "Email style", "only after they tap Confirm", "never say a sent email can be undone"]) {
    assert(SYSTEM_PROMPT.includes(s), s);
  }
});
