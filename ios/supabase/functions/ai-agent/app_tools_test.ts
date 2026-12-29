// AI round 3: show_chart, follow-up chips, concerts / packages / journal tools, prompt rules, 3-week context cap.
import { assert, assertEquals } from "jsr:@std/assert@1";
import { CHAT_ONLY_TOOLS, type ConfirmAction, DEVICE_ONLY_TOOLS, runTool, TOOL_DEFINITIONS } from "./tools.ts";
import { chartsFrom, MAX_CHART_POINTS, splitFollowUps } from "./chart_tool.ts";
import { APP_DEVICE_TOOLS } from "./app_tools.ts";
import { deviceBlock, MAX_DEVICE_CONTEXT_CHARS, runAgent, SYSTEM_PROMPT } from "./agent.ts";
import { changeCards } from "./results.ts";
import { createdRows, taskFor } from "./tasks.ts";
import { MCP_TOOLS } from "../forge-mcp/mcp.ts";

const noDb = () => {
  throw new Error("must not call the database");
};
const pts = (ys: number[]) => ys.map((y, i) => ({ x: `2026-12-${String(i + 1).padStart(2, "0")}`, y }));
const bench = { title: "Bench press", kind: "line", unit: "lb", series: [{ name: "Top set", points: pts([185, 190, 190, 195]) }] };

Deno.test("show_chart: listed for the chat, validated, no database call, result carries the spec", async () => {
  assert(TOOL_DEFINITIONS.some((t) => t.name === "show_chart"));
  assert(CHAT_ONLY_TOOLS.has("show_chart"));
  assert(!DEVICE_ONLY_TOOLS.has("show_chart"));
  const out = await runTool("show_chart", bench, noDb);
  assert(out.ok);
  if (!out.ok) return;
  assertEquals(out.deviceAction, null);
  assertEquals(out.result, { action: "shown", chart: bench });
});

Deno.test("show_chart: refuses bad specs", async () => {
  const bad: unknown[] = [
    { ...bench, kind: "pie" },
    { ...bench, series: [] },
    { ...bench, series: [1, 2, 3, 4].map((n) => ({ name: `s${n}`, points: pts([1, 2]) })) }, // 4 series
    { ...bench, series: [{ name: "x", points: pts(Array.from({ length: MAX_CHART_POINTS + 1 }, (_, i) => i)) }] },
    { ...bench, series: [{ name: "x", points: [{ x: "a", y: Number.NaN }, { x: "b", y: 1 }] }] },
    { ...bench, series: [{ name: "x", points: [{ x: "a", y: "12" }, { x: "b", y: 1 }] }] },
    { ...bench, series: [{ name: "x", points: [{ x: "a", y: 1 }] }] }, // a line needs 2 points
    { title: "Water", kind: "ring", series: [{ name: "Today", points: [{ x: "Today", y: 1200 }] }] }, // ring without goal
    { ...bench, extra: true },
    { ...bench, title: "" },
  ];
  for (const b of bad) {
    const out = await runTool("show_chart", b, noDb);
    assert(!out.ok, JSON.stringify(b).slice(0, 120));
  }
  // A ring with a goal and a single stat are fine.
  assert((await runTool("show_chart", { title: "Water", kind: "ring", unit: "ml", goal: 3000, series: [{ name: "Today", points: [{ x: "Today", y: 1200 }] }] }, noDb)).ok);
  assert((await runTool("show_chart", { title: "Steps", kind: "stat", series: [{ name: "Today", points: [{ x: "Today", y: 8421 }] }] }, noDb)).ok);
});

Deno.test("show_chart: left out of the MCP connector and task modes; no change cards or undo rows", async () => {
  assert(!MCP_TOOLS.some((t) => t.name === "show_chart"));
  for (const mode of ["briefing", "capture", "weekly_review", "plan_day", "journal"]) {
    const task = taskFor(mode);
    if (task) assert(!(task.tools as string[]).includes("show_chart"), mode);
  }
  const out = await runTool("show_chart", bench, noDb);
  if (!out.ok) throw new Error("rejected");
  assertEquals(changeCards([{ name: "show_chart", result: out.result }]), []);
  assertEquals(createdRows([{ name: "show_chart", result: out.result }]), []);
});

Deno.test("chartsFrom: only show_chart results, in order, at most 3", () => {
  const r = (title: string) => ({ name: "show_chart", result: { action: "shown", chart: { ...bench, title } } });
  const list = chartsFrom([{ name: "query_area", result: { items: [] } }, r("a"), r("b"), r("c"), r("d"), { name: "show_chart", result: null }]);
  assertEquals(list.map((c) => c.title), ["a", "b", "c"]);
  assertEquals(chartsFrom([]), []);
});

Deno.test("charts reach the reply: the agent loop keeps the chart result for the payload", async () => {
  let step = 0;
  // deno-lint-ignore no-explicit-any
  const createMessage = (): Promise<any> => {
    step++;
    if (step === 1) {
      return Promise.resolve({ stop_reason: "tool_use", content: [{ type: "tool_use", id: "t1", name: "show_chart", input: bench }] });
    }
    return Promise.resolve({ stop_reason: "end_turn", content: [{ type: "text", text: "Up 10 lb this month.\n[[follow-ups: Show last 3 months | Log today's bench]]" }] });
  };
  const r = await runAgent([], { role: "user", content: "show my bench progress" }, {
    createMessage, runTool: (n, i) => runTool(n, i, noDb),
  });
  const charts = chartsFrom(r.toolResults ?? []);
  assertEquals(charts.length, 1);
  assertEquals(charts[0].series[0].points.length, 4);
  const { reply, followUps } = splitFollowUps(r.reply);
  assertEquals(reply, "Up 10 lb this month.");
  assertEquals(followUps, ["Show last 3 months", "Log today's bench"]);
});

Deno.test("splitFollowUps: last line only, trimmed, deduped, at most 3; More stays last", () => {
  assertEquals(splitFollowUps("Hi."), { reply: "Hi.", followUps: [] });
  assertEquals(splitFollowUps("A.\n[[follow-ups: a | b | A | c | d]]").followUps, ["a", "b", "c"]);
  assertEquals(splitFollowUps("A.\n- x\nMore\n[[Follow-ups:  Next week  ]]"), { reply: "A.\n- x\nMore", followUps: ["Next week"] });
  // Not on the last line: left alone.
  const mid = "See [[follow-ups: a]] and more text.";
  assertEquals(splitFollowUps(mid).reply, mid);
  // Too long ones are dropped; an empty list still removes the line.
  assertEquals(splitFollowUps(`A.\n[[follow-ups: ${"x".repeat(80)}]]`), { reply: "A.", followUps: [] });
});

Deno.test("concert_decide / package_update / package_add: device-only proposals with short summaries", async () => {
  for (const n of APP_DEVICE_TOOLS) {
    assert(DEVICE_ONLY_TOOLS.has(n), n);
    assert(!MCP_TOOLS.some((t) => t.name === n), n);
  }
  const cases: [string, unknown, string, string][] = [
    ["concert_decide", { artist: "Hozier", show_date: "2027-01-09", decision: "yes" }, "concert.decide", "Going to Hozier on Sat, Jan 9"],
    ["concert_decide", { artist: "Hozier", show_date: "2027-01-09", decision: "pending" }, "concert.decide", "Move Hozier (Sat, Jan 9) back to pending"],
    ["package_update", { match: "Amazon", action: "delivered" }, "orders.update", "Mark delivered: Amazon"],
    ["package_update", { match: "Nike shoes", action: "delete" }, "orders.update", "Delete: Nike shoes"],
    ["package_add", { tracking_or_order: "9400111899223197428490", merchant: "Etsy" }, "orders.add", "Track Etsy package 9400111899223197428490"],
  ];
  for (const [name, input, type, summary] of cases) {
    const out = await runTool(name, input, noDb);
    assert(out.ok, name);
    if (!out.ok) continue;
    const a = out.deviceAction as ConfirmAction;
    assertEquals(a.type, type);
    assertEquals(a.needs_confirmation, true);
    assertEquals(a.summary, summary);
    assertEquals((out.result as { action: string }).action, "proposed");
  }
  for (const [name, input] of [
    ["concert_decide", { artist: "Hozier", show_date: "2027-02-30", decision: "yes" }],
    ["concert_decide", { artist: "Hozier", show_date: "2027-01-09", decision: "maybe" }],
    ["concert_decide", { artist: "", show_date: "2027-01-09", decision: "no" }],
    ["package_update", { match: "Amazon", action: "return" }],
    ["package_add", { tracking_or_order: " " }],
  ] as [string, unknown][]) {
    assert(!(await runTool(name, input, noDb)).ok, `${name} ${JSON.stringify(input)}`);
  }
});

Deno.test("save_journal: the existing ai_save_journal function, available over MCP too", async () => {
  const calls: unknown[] = [];
  const rpc = (fn: string, args: Record<string, unknown>) => {
    calls.push([fn, args]);
    return Promise.resolve({ data: { action: "saved", journal: { id: "j1" } }, error: null });
  };
  assert((await runTool("save_journal", { content: "Gym, then studied." }, rpc)).ok);
  assert((await runTool("save_journal", { date: "2026-12-28", content: "x" }, rpc)).ok);
  assert(!(await runTool("save_journal", { content: "  " }, rpc)).ok);
  assertEquals(calls, [
    ["ai_save_journal", { p_date: null, p_content: "Gym, then studied." }],
    ["ai_save_journal", { p_date: "2026-12-28", p_content: "x" }],
  ]);
  assert(MCP_TOOLS.some((t) => t.name === "save_journal"));
});

Deno.test("system prompt: charts, 3 weeks ahead, follow-ups, new tools, tone", () => {
  for (const phrase of ["show_chart", "4+ data points", "Only chart numbers from tool results", "One chart per reply unless asked",
    "next 3 weeks", "3 weeks ahead", "check both the calendar and the reminders", "[[follow-ups:", "concert_decide",
    "package_update", "save_journal", "warm, direct and short", "No filler", "first name rarely", "at most 2 sentences"]) {
    assert(SYSTEM_PROMPT.includes(phrase), phrase);
  }
});

Deno.test("device context: 12,000-character cap", () => {
  assertEquals(MAX_DEVICE_CONTEXT_CHARS, 12000);
  const b = deviceBlock("x".repeat(13000));
  assert(b.length <= 12000 + 20);
  assert(deviceBlock("Next 3 weeks: Tue Dec 30: 8:00 AM-12:00 PM YMCA [ev-1a2b3c]").includes("Next 3 weeks"));
});
