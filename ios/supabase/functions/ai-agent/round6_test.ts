// Round 6: tools that throw, turns that run out of rounds, and failures after something already changed.
import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import { MAX_STEPS_REPLY, runAgent } from "./agent.ts";
import { hasEffects, newTurnLog, partialReply, recordOutcome, wroteSomething } from "./partial.ts";

// deno-lint-ignore no-explicit-any
const msg = (m: any) => Promise.resolve(m as any);

Deno.test("a tool that throws becomes a tool error and the turn goes on", async () => {
  let call = 0;
  const seen: unknown[] = [];
  const out = await runAgent([], { role: "user", content: "x" }, {
    createMessage: (p) => {
      call++;
      if (call === 1) return msg({ stop_reason: "tool_use", content: [{ type: "tool_use", id: "a", name: "create_reminder", input: {} }] });
      seen.push(p.messages[p.messages.length - 1]);
      return msg({ stop_reason: "end_turn", content: [{ type: "text", text: "That didn't work." }] });
    },
    runTool: () => Promise.reject(new Error("connection reset")),
  });
  assertEquals(out.reply, "That didn't work.");
  assertEquals(out.toolCalls[0].ok, false);
  assert(String(out.toolCalls[0].error).startsWith("tool_failed"));
  // deno-lint-ignore no-explicit-any
  assert((seen[0] as any).content[0].is_error);
});

Deno.test("parallel reads that throw never reject unhandled", async () => {
  let call = 0;
  const out = await runAgent([], { role: "user", content: "x" }, {
    createMessage: () => {
      call++;
      if (call === 1) {
        return msg({ stop_reason: "tool_use", content: [
          { type: "tool_use", id: "a", name: "query_area", input: { area: "Gym" } },
          { type: "tool_use", id: "b", name: "query_area", input: { area: "Money" } },
        ] });
      }
      return msg({ stop_reason: "end_turn", content: [{ type: "text", text: "ok" }] });
    },
    runTool: (_n, i) => (i as { area: string }).area === "Gym" ? Promise.reject(new Error("boom")) : Promise.resolve({ ok: true, result: { a: 1 }, deviceAction: null }),
  });
  assertEquals(out.toolCalls.map((c) => c.ok), [false, true]);
});

Deno.test("out of rounds: one last call without tools says what was done", async () => {
  const choices: unknown[] = [];
  const out = await runAgent([], { role: "user", content: "x" }, {
    createMessage: (p) => {
      // deno-lint-ignore no-explicit-any
      const tc = (p as any).tool_choice;
      choices.push(tc);
      if (tc?.type === "none") return msg({ stop_reason: "end_turn", content: [{ type: "text", text: "Logged 8 sets; the rest didn't fit." }] });
      return msg({ stop_reason: "tool_use", content: [{ type: "tool_use", id: "t", name: "get_daily_briefing", input: {} }] });
    },
    runTool: () => Promise.resolve({ ok: true, result: {}, deviceAction: null }),
  });
  assertEquals(out.stopReason, "max_steps");
  assertEquals(out.toolCalls.length, 8);
  assertEquals(out.reply, "Logged 8 sets; the rest didn't fit.");
  assertEquals(choices.length, 9);
  assertEquals(choices.filter((c) => c).length, 1);
});

Deno.test("out of rounds: a failing wrap-up call keeps the plain line; task modes never get it", async () => {
  let n = 0;
  const out = await runAgent([], { role: "user", content: "x" }, {
    createMessage: (p) => {
      // deno-lint-ignore no-explicit-any
      if ((p as any).tool_choice) return Promise.reject(new Error("overloaded"));
      return msg({ stop_reason: "tool_use", content: [{ type: "tool_use", id: "t", name: "get_daily_briefing", input: {} }] });
    },
    runTool: () => Promise.resolve({ ok: true, result: {}, deviceAction: null }),
  });
  assertEquals(out.reply, MAX_STEPS_REPLY);
  const task = await runAgent([], { role: "user", content: "x" }, {
    createMessage: () => { n++; return msg({ stop_reason: "tool_use", content: [{ type: "tool_use", id: "t", name: "get_daily_briefing", input: {} }] }); },
    runTool: () => Promise.resolve({ ok: true, result: {}, deviceAction: null }),
    finish: { definition: { name: "finish", description: "done done", input_schema: { type: "object" } }, validate: () => ({ ok: true, value: 1 }) },
  });
  assertEquals(task.stopReason, "max_steps");
  assertEquals(n, 8);
});

Deno.test("partial turns: only real changes and proposals count", () => {
  const ok = (result: unknown, deviceAction: unknown = null) => ({ ok: true as const, result, deviceAction: deviceAction as null });
  assert(!wroteSomething("query_area", ok({ items: [] })));
  assert(!wroteSomething("list_reminders", ok([])));
  assert(!wroteSomething("show_chart", ok({ chart: 1 })));
  assert(!wroteSomething("delete_item", ok({ action: "proposed" })));
  assert(!wroteSomething("create_reminder", { ok: false, error: "x" }));
  assert(wroteSomething("create_reminder", ok({ action: "created", reminder: { id: "r" } })));
  assert(wroteSomething("log_expense", ok({ action: "logged" })));

  const log = newTurnLog();
  recordOutcome(log, "query_area", ok({ items: [] }));
  assert(!hasEffects(log));
  recordOutcome(log, "create_reminder", ok({ action: "created", reminder: { id: "r", title: "Call" } }, { type: "reminder.upsert", reminder: {} }));
  assert(hasEffects(log));
  assertEquals(log.writes.length, 1);
  assertEquals(log.deviceActions.length, 1);
  assert(partialReply(log).includes("added twice"));
  recordOutcome(log, "calendar_update_event", ok({ action: "proposed" }, { type: "calendar.event.upsert", id: "p", needs_confirmation: true, summary: "Move", payload: {} }));
  assertEquals(log.writes.length, 1);
  assert(partialReply(log).includes("waiting for you"));
  const onlyCard = newTurnLog();
  recordOutcome(onlyCard, "hevy_update_workout", ok({ action: "proposed" }, { type: "hevy.workout.update", id: "p", needs_confirmation: true, summary: "Rename", payload: {} }));
  assert(hasEffects(onlyCard));
  assertEquals(partialReply(onlyCard), "I hit a problem before I could finish. What I prepared is below.");
});
