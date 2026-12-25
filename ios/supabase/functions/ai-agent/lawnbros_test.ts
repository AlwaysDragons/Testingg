import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";
import { type ConfirmAction, DEVICE_ONLY_TOOLS, runTool, TOOL_DEFINITIONS } from "./tools.ts";
import { runAgent } from "./agent.ts";
import { MCP_TOOLS } from "../forge-mcp/mcp.ts";
import { taskFor } from "./tasks.ts";

// Lawn Bros proposals: validated here, run on the phone (Lawn Bros sheet backend) after Confirm. Never the database.
const noDb = () => {
  throw new Error("Lawn Bros tools must not call the database");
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

const LB_TOOLS: Record<string, string> = {
  lawnbros_save_job: "lawnbros.job.upsert",
  lawnbros_set_job_status: "lawnbros.job.status",
  lawnbros_delete_job: "lawnbros.job.delete",
  lawnbros_repeat_job: "lawnbros.job.repeat",
  lawnbros_mark_past_jobs_done: "lawnbros.jobs.mark_past_done",
  lawnbros_add_website_lead: "lawnbros.quote.add",
  lawnbros_update_website_lead: "lawnbros.quote.update",
  lawnbros_delete_website_lead: "lawnbros.quote.delete",
  lawnbros_update_nextdoor_lead: "lawnbros.lead.stage",
  lawnbros_delete_nextdoor_lead: "lawnbros.lead.delete",
  lawnbros_mark_test_lead: "lawnbros.lead.test",
  lawnbros_set_customer_one_time: "lawnbros.customer.one_time",
  lawnbros_save_review: "lawnbros.review.upsert",
  lawnbros_delete_review: "lawnbros.review.delete",
  lawnbros_set_goal: "lawnbros.goal.set",
  lawnbros_draft_message: "lawnbros.draft_message",
};

Deno.test("lawnbros tools: listed for chat, device-only, left out of task modes and the MCP connector", () => {
  for (const n of Object.keys(LB_TOOLS)) {
    assert(TOOL_DEFINITIONS.some((t) => t.name === n), n);
    assert(DEVICE_ONLY_TOOLS.has(n), n);
    assert(!MCP_TOOLS.some((t) => t.name === n), `MCP: ${n}`);
  }
  assertEquals([...DEVICE_ONLY_TOOLS].filter((n) => n.startsWith("lawnbros_")).sort(), Object.keys(LB_TOOLS).sort());
  for (const mode of ["briefing", "capture", "weekly_review", "plan_day"]) {
    const task = taskFor(mode);
    if (!task) continue;
    for (const n of task.tools as string[]) assert(!n.startsWith("lawnbros_"), `${mode}: ${n}`);
  }
});

Deno.test("lawnbros tools: every one proposes a confirm card of its own type with a one-line summary", async () => {
  const samples: Record<string, unknown> = {
    lawnbros_save_job: { customer: "Linda Moore", date: "2026-12-27", time: "09:30", service: "Leaf Removal", price: 85 },
    lawnbros_set_job_status: { job_id: "job_1734567890123", status: "completed", current_customer: "Linda Moore" },
    lawnbros_delete_job: { job_id: "job_1734567890123" },
    lawnbros_repeat_job: { job_id: "job_1734567890123", every_days: 14, count: 4 },
    lawnbros_mark_past_jobs_done: {},
    lawnbros_add_website_lead: { name: "Andrew Patterson", services: "Monthly Total Care" },
    lawnbros_update_website_lead: { quote_id: "q:1766600000000", stage: "contacted", current_name: "Daniel Lowe" },
    lawnbros_delete_website_lead: { quote_id: "1766600000000" },
    lawnbros_update_nextdoor_lead: { lead_key: "nd:7429113", stage: "lost" },
    lawnbros_delete_nextdoor_lead: { lead_key: "7429113" },
    lawnbros_mark_test_lead: { quote_id: "q:abc", is_test: true },
    lawnbros_set_customer_one_time: { customer: "Linda Moore", one_time: true },
    lawnbros_save_review: { name: "Pat", text: "Great work", rating: 5 },
    lawnbros_delete_review: { review_id: "rev_1734" },
    lawnbros_set_goal: { year: 2027, amount: 15000 },
    lawnbros_draft_message: { channel: "text", body: "Hi Daniel, Raoul with Lawn Bros.", quote_id: "q:1766600000000", to_name: "Daniel Lowe" },
  };
  for (const [name, type] of Object.entries(LB_TOOLS)) {
    const { result, action } = await propose(name, samples[name]);
    assertEquals(action.type, type, name);
    assertEquals(action.needs_confirmation, true, name);
    assertMatch(action.id, /^[0-9a-f-]{36}$/);
    assert(action.summary.length > 5 && !action.summary.includes("\n") && !action.summary.includes("undefined"), `${name}: ${action.summary}`);
    assertEquals(result.action, "proposed");
    assertMatch(String(result.note), /Not applied yet/);
  }
});

Deno.test("lawnbros_save_job: new job needs customer and date; edits need a change; times and prices validated", async () => {
  const { action } = await propose("lawnbros_save_job", { customer: "Linda Moore", date: "2026-12-27", time: "14:30", service: "Leaf Removal", price: 85 });
  assertEquals(action.summary, 'Add Lawn Bros job: "Linda Moore" Leaf Removal on Sun, Dec 27 2:30 PM ($85)');
  assertEquals(action.payload, { customer: "Linda Moore", date: "2026-12-27", time: "14:30", service: "Leaf Removal", price: 85 });

  const move = await propose("lawnbros_save_job", { job_id: "job_1734567890123", current_customer: "Christie", date: "2026-12-29", time: "09:00" });
  assertEquals(move.action.summary, 'Move the Lawn Bros job for "Christie" to Tue, Dec 29 9 AM');

  assertMatch(await rejects("lawnbros_save_job", { customer: "Linda" }), /customer and date/);
  assertMatch(await rejects("lawnbros_save_job", { job_id: "job_1" }), /at least one change/);
  assertMatch(await rejects("lawnbros_save_job", { customer: "x", date: "2026-12-27", time: "2:30 PM" }), /HH:mm/);
  assert(await rejects("lawnbros_save_job", { customer: "x", date: "12/27/2026" }));
  assert(await rejects("lawnbros_save_job", { customer: "x", date: "2026-12-27", price: -5 }));
  assert(await rejects("lawnbros_save_job", { job_id: "../jobs", notes: "x" }));
  assert(await rejects("lawnbros_save_job", { customer: "x", date: "2026-12-27", assigned: ["bob"] }));
});

Deno.test("lawnbros leads: stage words, notes rules, ids with or without prefix, bad keys refused", async () => {
  const q = await propose("lawnbros_update_website_lead", { quote_id: "q:1766600000000", stage: "won", add_note: "Booked for Jan 3", current_name: "Daniel Lowe" });
  assertEquals(q.action.summary, 'Move Lawn Bros lead "Daniel Lowe" to Won (booked) and update notes');
  assertEquals(q.action.payload.quote_id, "q:1766600000000");
  const notes = await propose("lawnbros_update_website_lead", { quote_id: "1766600000000", add_note: "Called, no answer" });
  assertEquals(notes.action.summary, "Update notes on a Lawn Bros website lead");
  assertMatch(await rejects("lawnbros_update_website_lead", { quote_id: "q:1" }), /stage, add_note or admin_notes/);
  assertMatch(await rejects("lawnbros_update_website_lead", { quote_id: "q:1", add_note: "a", admin_notes: "b" }), /not both/);
  assert(await rejects("lawnbros_update_website_lead", { quote_id: "q:1", stage: "booked" }));
  assert(await rejects("lawnbros_update_website_lead", { quote_id: "q 1 2", stage: "new" }));

  const nd = await propose("lawnbros_update_nextdoor_lead", { lead_key: "nd:Sam Neighbor|2026-12-24", stage: "contacted", current_name: "Sam Neighbor" });
  assertEquals(nd.action.summary, 'Move Nextdoor lead "Sam Neighbor" to Contacted');
  assertMatch(await rejects("lawnbros_mark_test_lead", { is_test: true }), /one/);
  assertMatch(await rejects("lawnbros_mark_test_lead", { quote_id: "q:1", lead_key: "nd:2", is_test: true }), /one/);
});

Deno.test("lawnbros_draft_message: never sends; Nextdoor needs the lead; email validated", async () => {
  const { action } = await propose("lawnbros_draft_message", { channel: "nextdoor", lead_key: "nd:7429113", body: "Hi Sam, we can help.", to_name: "Sam" });
  assertEquals(action.summary, 'Open a Nextdoor reply to "Sam" with your draft (you press send)');
  assertMatch(await rejects("lawnbros_draft_message", { channel: "nextdoor", body: "hi" }), /lead_key/);
  assert(await rejects("lawnbros_draft_message", { channel: "email", email: "not-an-email", body: "hi" }));
  assert(await rejects("lawnbros_draft_message", { channel: "text", body: "" }));
  assert(await rejects("lawnbros_draft_message", { channel: "sms", body: "hi" }));
  // No "send" flag exists: unknown keys are refused.
  assert(await rejects("lawnbros_draft_message", { channel: "text", body: "hi", send: true }));
});

Deno.test("lawnbros review, goal, repeat and customer validation", async () => {
  assertMatch(await rejects("lawnbros_save_review", { name: "Pat" }), /name and text/);
  assert(await rejects("lawnbros_save_review", { name: "Pat", text: "ok", rating: 6 }));
  assertMatch(await rejects("lawnbros_save_review", { review_id: "rev_1" }), /at least one change/);
  const goal = await propose("lawnbros_set_goal", { year: 2027, amount: 0 });
  assertEquals(goal.action.summary, "Clear the Lawn Bros 2027 goal");
  assertEquals((await propose("lawnbros_set_goal", { year: 2027, amount: 15000 })).action.summary, "Set the Lawn Bros 2027 goal to $15,000");
  assert(await rejects("lawnbros_repeat_job", { job_id: "job_1", every_days: 0, count: 3 }));
  assert(await rejects("lawnbros_repeat_job", { job_id: "job_1", every_days: 7, count: 100 }));
  assertEquals((await propose("lawnbros_repeat_job", { job_id: "job_1", every_days: 7, count: 1, current_customer: "Pat" })).action.summary,
    'Repeat the Lawn Bros job for "Pat" every 7 days, 1 more visit');
  assert(await rejects("lawnbros_set_customer_one_time", { customer: "", one_time: true }));
});

Deno.test("agent loop: a Lawn Bros proposal comes back as a confirm device action", async () => {
  let step = 0;
  // deno-lint-ignore no-explicit-any
  const createMessage = (): Promise<any> => {
    step++;
    if (step === 1) {
      return Promise.resolve({ stop_reason: "tool_use", content: [{ type: "tool_use", id: "t1", name: "lawnbros_update_website_lead",
        input: { quote_id: "q:1766600000000", stage: "contacted", current_name: "Daniel Lowe" } }] });
    }
    return Promise.resolve({ stop_reason: "end_turn", content: [{ type: "text", text: "Proposed moving Daniel Lowe to Contacted. Tap Confirm to apply." }] });
  };
  const r = await runAgent([], { role: "user", content: "mark daniel lowe contacted" }, { createMessage, runTool: (name, input) => runTool(name, input, noDb) });
  assertEquals(r.deviceActions.length, 1);
  assertEquals(r.deviceActions[0].type, "lawnbros.quote.update");
});
