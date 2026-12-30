// AI round 4: live progress lines, open_screen buttons, deletes that wait for Confirm, planning rules in the prompt.
import { assert, assertEquals } from "jsr:@std/assert@1";
import { CHAT_ONLY_TOOLS, DEVICE_ONLY_TOOLS, runTool, TOOL_DEFINITIONS } from "./tools.ts";
import { runAgent, SYSTEM_PROMPT } from "./agent.ts";
import { progressLabel, roundLabels, streamLine } from "./progress.ts";
import { linkFor, linksFrom, MAX_LINKS } from "./screen_tool.ts";
import { CONFIRMED_DELETES, DELETE_ACTION, deleteSummary, proposeDelete, rowTitle } from "./confirm_deletes.ts";
import { changeCards } from "./results.ts";
import { createdRows, taskFor } from "./tasks.ts";
import { MCP_TOOLS } from "../forge-mcp/mcp.ts";

const noDb = () => {
  throw new Error("must not call the database");
};
const ID = "3f2a9c1e-1111-4222-8333-444455556666";

// ---- Progress ----

Deno.test("progress labels: plain words, area and person names kept, ids never shown", () => {
  assertEquals(progressLabel("query_area", { area: "Gym" }), "Checking Gym");
  assertEquals(progressLabel("query_area", { area: ID }), "Checking an area");
  assertEquals(progressLabel("person_history", { person: "Sam" }), "Checking Sam");
  assertEquals(progressLabel("list_reminders", {}), "Checking reminders");
  assertEquals(progressLabel("web_search", { query: "jeff state grades" }), "Searching the web");
  assertEquals(progressLabel("hevy_update_workout", { workout_id: "last" }), "Preparing a Hevy change");
  assertEquals(progressLabel("calendar_create_event"), "Preparing a calendar change");
  assertEquals(progressLabel("lawnbros_save_job"), "Preparing a Lawn Bros change");
  assertEquals(progressLabel("something_new"), "Working on it");
  assertEquals(progressLabel("query_area", { area: "x".repeat(80) }), "Checking an area");
  // One line per distinct step, in order.
  assertEquals(roundLabels([{ name: "query_area", input: { area: "Gym" } }, { name: "query_area", input: { area: "Gym" } },
    { name: "list_reminders" }]), ["Checking Gym", "Checking reminders"]);
});

Deno.test("stream lines are one JSON object per line", () => {
  const text = new TextDecoder().decode(streamLine({ type: "progress", labels: ["Checking reminders"] }));
  assert(text.endsWith("\n"));
  assertEquals(JSON.parse(text), { type: "progress", labels: ["Checking reminders"] });
});

Deno.test("runAgent reports progress before each tool round, including web search; nothing when not asked", async () => {
  let step = 0;
  // deno-lint-ignore no-explicit-any
  const createMessage = (): Promise<any> => {
    step++;
    if (step === 1) {
      return Promise.resolve({ stop_reason: "tool_use", content: [
        { type: "tool_use", id: "a", name: "query_area", input: { area: "Gym" } },
        { type: "tool_use", id: "b", name: "list_reminders", input: {} },
      ] });
    }
    if (step === 2) {
      return Promise.resolve({ stop_reason: "pause_turn", content: [{ type: "server_tool_use", id: "s", name: "web_search", input: { query: "x" } }] });
    }
    return Promise.resolve({ stop_reason: "end_turn", content: [{ type: "text", text: "Two workouts left this week." }] });
  };
  const seen: string[][] = [];
  const order: string[] = [];
  const r = await runAgent([], { role: "user", content: "how's my week" }, {
    createMessage,
    runTool: (n) => {
      order.push(`run:${n}`);
      return Promise.resolve({ ok: true, result: {}, deviceAction: null });
    },
    onProgress: (labels) => {
      seen.push(labels);
      order.push("progress");
    },
  });
  assertEquals(r.reply, "Two workouts left this week.");
  assertEquals(seen, [["Checking Gym", "Checking reminders"], ["Searching the web"]]);
  assertEquals(order[0], "progress"); // the labels go out before the tools run
  // A throwing progress callback never breaks the turn.
  step = 0;
  const r2 = await runAgent([], { role: "user", content: "x" }, {
    createMessage, runTool: () => Promise.resolve({ ok: true, result: {}, deviceAction: null }),
    onProgress: () => {
      throw new Error("phone went away");
    },
  });
  assertEquals(r2.reply, "Two workouts left this week.");
});

// ---- open_screen ----

Deno.test("open_screen: chat-only button, validated, forge:// links the app already handles", async () => {
  assert(TOOL_DEFINITIONS.some((t) => t.name === "open_screen"));
  assert(CHAT_ONLY_TOOLS.has("open_screen"));
  assert(!DEVICE_ONLY_TOOLS.has("open_screen"));
  assert(!MCP_TOOLS.some((t) => t.name === "open_screen"));
  for (const mode of ["briefing", "capture", "weekly_review", "plan_day", "journal"]) {
    const task = taskFor(mode);
    if (task) assert(!(task.tools as string[]).includes("open_screen"), mode);
  }
  const out = await runTool("open_screen", { screen: "reminders" }, noDb);
  assert(out.ok);
  if (!out.ok) return;
  assertEquals(out.deviceAction, null);
  assertEquals(out.result, { action: "linked", link: { label: "Open Reminders", url: "forge://reminders" } });
  assertEquals(changeCards([{ name: "open_screen", result: out.result }]), []);
  assertEquals(createdRows([{ name: "open_screen", result: out.result }]), []);

  assertEquals(linkFor({ screen: "area", id: ID.toUpperCase() }).url, `forge://area/${ID}`);
  assertEquals(linkFor({ screen: "lawn_bros_leads" }).url, "forge://lawnbros/leads");
  assertEquals(linkFor({ screen: "gym", label: "See your gym" }).label, "See your gym");
  // area and task need an id; unknown screens, extra keys and bad ids are refused.
  for (const bad of [{ screen: "area" }, { screen: "task" }, { screen: "settings" }, { screen: "gym", x: 1 }, { screen: "area", id: "abc" }]) {
    assert(!(await runTool("open_screen", bad, noDb)).ok, JSON.stringify(bad));
  }
});

Deno.test("linksFrom: open_screen results only, deduped, capped", () => {
  const r = (screen: "gym" | "reminders" | "money" | "pay") => ({ name: "open_screen", result: { action: "linked", link: linkFor({ screen }) } });
  const links = linksFrom([{ name: "query_area", result: {} }, r("gym"), r("gym"), r("reminders"), r("money"), { name: "open_screen", result: null }]);
  assertEquals(links.length, MAX_LINKS);
  assertEquals(links.map((l) => l.url), ["forge://gym", "forge://reminders"]);
  assertEquals(linksFrom([]), []);
});

// ---- Deletes wait for Confirm ----

Deno.test("confirmed deletes: every listed tool exists, calls a database function, and isn't already a proposal", () => {
  for (const name of Object.keys(CONFIRMED_DELETES)) {
    assert(TOOL_DEFINITIONS.some((t) => t.name === name), name);
    assert(!DEVICE_ONLY_TOOLS.has(name), name);
  }
});

Deno.test("proposeDelete: a Confirm card with the row's title and the exact database call; nothing deleted", async () => {
  const looked: string[] = [];
  const out = await proposeDelete("delete_reminder", { id: ID }, (table, id) => {
    looked.push(`${table}:${id}`);
    return Promise.resolve({ data: { id, title: "Dentist  appointment" }, error: null });
  });
  assertEquals(looked, [`reminders:${ID}`]);
  assert(out.ok);
  if (!out.ok) return;
  const a = out.deviceAction as { type: string; needs_confirmation: boolean; summary: string; payload: Record<string, unknown>; id: string };
  assertEquals(a.type, DELETE_ACTION);
  assertEquals(a.needs_confirmation, true);
  assertEquals(a.summary, 'Delete reminder "Dentist appointment"?');
  assertEquals(a.payload, { tool: "delete_reminder", fn: "ai_delete_reminder", args: { p_id: ID }, title: "Dentist appointment" });
  assert(a.id.length > 10);
  assertEquals((out.result as { action: string }).action, "proposed");
  // The model's history shows no change was made.
  assertEquals(changeCards([{ name: "delete_reminder", result: out.result }]), []);
});

Deno.test("proposeDelete: unknown id refused, failed lookup still proposes, bad args refused, no-id tools", async () => {
  const missing = await proposeDelete("delete_item", { id: ID }, () => Promise.resolve({ data: null, error: null }));
  assert(!missing.ok && missing.error.startsWith("not_found"));
  const failed = await proposeDelete("delete_item", { id: ID }, () => Promise.resolve({ data: null, error: { message: "boom" } }));
  assert(failed.ok);
  if (failed.ok) assertEquals((failed.deviceAction as { summary: string }).summary, "Delete this item?");
  const threw = await proposeDelete("delete_log", { id: ID }, () => Promise.reject(new Error("offline")));
  assert(threw.ok);
  assert(!(await proposeDelete("delete_item", { id: "nope" }, noDb)).ok);
  assert(!(await proposeDelete("upsert_item", { title: "x" }, noDb)).ok);
  const person = await proposeDelete("delete_person", { person: "Sam" }, noDb);
  assert(person.ok);
  if (person.ok) {
    const a = person.deviceAction as { summary: string; payload: Record<string, unknown> };
    assertEquals(a.summary, "Remove Sam and their history?");
    assertEquals(a.payload, { tool: "delete_person", fn: "ai_remove_person", args: { p_person: "Sam" } });
  }
  const metric = await proposeDelete("delete_metric", { name: "weight", date: "2026-12-29" }, noDb);
  assert(metric.ok);
  if (metric.ok) assertEquals((metric.deviceAction as { summary: string }).summary, "Delete the latest weight entry from 2026-12-29?");
});

Deno.test("rowTitle and deleteSummary", () => {
  assertEquals(rowTitle({ title: "  A  b " }), "A b");
  assertEquals(rowTitle({ name: "Netflix" }), "Netflix");
  assertEquals(rowTitle({ note: "x".repeat(100) })?.length, 60);
  assertEquals(rowTitle({ id: 1 }), null);
  assertEquals(rowTitle(null), null);
  assertEquals(deleteSummary("delete_subscription", {}, "Netflix"), 'Delete subscription "Netflix"?');
  assertEquals(deleteSummary("delete_interaction", {}, null), "Delete this hangout?");
});

// ---- Prompt ----

Deno.test("prompt: plans multi-part requests, routes to the narrowest tool, uses the 3-week look-ahead, short replies", () => {
  for (const phrase of ["Plan before the first tool call", "do every part in this turn", "Pick the narrowest tool",
    "Never call the same lookup twice", "\"Next 3 weeks\" lines", "fix the arguments once", "Never claim a change that failed",
    "may come back as \"proposed\"", "open_screen", "Shape of a reply", "Don't list what you checked"]) {
    assert(SYSTEM_PROMPT.includes(phrase), phrase);
  }
  // Every tool the routing line names exists.
  const routed = ["create_reminder", "upsert_item", "log_expense", "log_measurement", "record_metric", "log_habit", "search_all",
    "search_workouts", "query_area", "get_daily_briefing", "get_weekly_review", "person_history", "list_reminders"];
  for (const t of routed) assert(TOOL_DEFINITIONS.some((d) => d.name === t), t);
});
