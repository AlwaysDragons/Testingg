import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";
import { type ConfirmAction, DEVICE_ONLY_TOOLS, runTool, TOOL_DEFINITIONS } from "./tools.ts";
import { runAgent, SYSTEM_PROMPT } from "./agent.ts";
import { APP_DEVICE_TOOLS } from "./app_tools.ts";
import { changeCards } from "./results.ts";
import { createdRows, taskFor } from "./tasks.ts";
import { MCP_TOOLS } from "../forge-mcp/mcp.ts";

// Device-only tools never touch the database.
const noDb = () => {
  throw new Error("device tools must not call the database");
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

const bench = { title: "Bench Press (Barbell)", sets: [{ type: "normal", weight_kg: 80, reps: 8 }, { weight_kg: 80, reps: 7, rpe: 8.5 }] };

Deno.test("device tools: listed for the assistant, all proposals", () => {
  const names = ["hevy_update_workout", "hevy_create_workout", "hevy_create_routine", "hevy_update_routine",
    "calendar_create_event", "calendar_update_event", "calendar_delete_event"];
  for (const n of names) {
    assert(TOOL_DEFINITIONS.some((t) => t.name === n), n);
    assert(DEVICE_ONLY_TOOLS.has(n), n);
  }
  // Plus the Lawn Bros proposals (lawnbros_test.ts).
  // Plus the Gmail proposals (gmail_test.ts).
  // Plus the concert / package proposals (app_tools_test.ts).
  assertEquals([...DEVICE_ONLY_TOOLS].filter((n) => !n.startsWith("lawnbros_") && !n.startsWith("gmail_")
    && !(APP_DEVICE_TOOLS as readonly string[]).includes(n)).length, names.length);
  // Reminder tools stay database tools (they apply right away and sync to Apple Reminders).
  for (const n of ["create_reminder", "update_reminder", "complete_reminder", "delete_reminder"]) assert(!DEVICE_ONLY_TOOLS.has(n), n);
});

Deno.test("hevy_update_workout: rename the last workout proposes a confirm card, no DB write", async () => {
  const { result, action } = await propose("hevy_update_workout", { workout_id: "last", title: "Onelife day 31" });
  assertEquals(action.type, "hevy.workout.update");
  assertEquals(action.needs_confirmation, true);
  assertMatch(action.id, /^[0-9a-f-]{36}$/);
  assertEquals(action.summary, 'Rename your last Hevy workout to "Onelife day 31"');
  assertEquals(action.payload, { workout_id: "last", title: "Onelife day 31" });
  assertEquals(result.action, "proposed");
  assertEquals(result.needs_confirmation, true);
  assertMatch(String(result.note), /Not applied yet/);
});

Deno.test("hevy_update_workout: by hevy_id with title on the card; times normalized; at least one change", async () => {
  const { action } = await propose("hevy_update_workout", {
    workout_id: "b459cba5-cd6d-463c-abd6-54f8eafcadcb", current_title: "Push", start_time: "2026-12-23T18:00-05:00", end_time: "2026-12-23T19:10-05:00",
  });
  assertEquals(action.summary, 'Update Hevy workout "Push": times');
  assertEquals(action.payload.start_time, "2026-12-23T18:00:00-05:00");
  assertEquals(action.payload.end_time, "2026-12-23T19:10:00-05:00");
  assert(!("title" in action.payload));

  assertMatch(await rejects("hevy_update_workout", { workout_id: "last" }), /at least one change/);
  assertMatch(await rejects("hevy_update_workout", { workout_id: "../workouts", title: "x" }), /hevy_id/);
  assertMatch(await rejects("hevy_update_workout", { workout_id: "last", start_time: "2026-12-23T19:00:00Z", end_time: "2026-12-23T18:00:00Z" }), /after/);
  // Exercises replace the list; each needs a template id or title and at least one set.
  await rejects("hevy_update_workout", { workout_id: "last", exercises: [{ sets: [{ reps: 5 }] }] });
  await rejects("hevy_update_workout", { workout_id: "last", exercises: [{ title: "Squat", sets: [] }] });
  await rejects("hevy_update_workout", { workout_id: "last", exercises: [{ title: "Squat", sets: [{ reps: 5, rpe: 8.3 }] }] });
  const { action: full } = await propose("hevy_update_workout", { workout_id: "last", title: "Push A", exercises: [bench] });
  assertEquals(full.summary, 'Rename your last Hevy workout to "Push A" and update 1 exercise');
  assertEquals((full.payload.exercises as { sets: { type: string }[] }[])[0].sets[1].type, "normal");   // default set type
});

Deno.test("hevy_create_workout and routines: validated, summarized, never written server-side", async () => {
  const { action } = await propose("hevy_create_workout", {
    title: "Pull", start_time: "2026-12-24T07:00:00-05:00", end_time: "2026-12-24T08:00:00-05:00", exercises: [bench, { exercise_template_id: "79D0BB3A", sets: [{ reps: 10 }] }],
  });
  assertEquals(action.type, "hevy.workout.create");
  assertEquals(action.summary, 'Log Hevy workout "Pull" (2 exercises)');
  await rejects("hevy_create_workout", { title: "Pull", start_time: "2026-12-24T07:00:00-05:00", exercises: [bench] });   // end_time required
  await rejects("hevy_create_workout", { title: "Pull", start_time: "2026-12-24T07:00:00", end_time: "2026-12-24T08:00:00", exercises: [bench] }); // no offset

  const { action: routine } = await propose("hevy_create_routine", { title: "Push A", exercises: [{ title: "Bench Press (Barbell)", rest_seconds: 120, sets: [{ weight_kg: 80, reps: 8 }] }] });
  assertEquals(routine.type, "hevy.routine.upsert");
  assertEquals(routine.summary, 'Create Hevy routine "Push A" (1 exercise)');
  assert(!("routine" in routine.payload));
  await rejects("hevy_create_routine", { title: "Push A", exercises: [{ title: "Bench", sets: [{ reps: 8, rpe: 8 }] }] });   // no RPE on routine sets

  const { action: rename } = await propose("hevy_update_routine", { routine: "Push A", title: "Push B" });
  assertEquals(rename.type, "hevy.routine.upsert");
  assertEquals(rename.summary, 'Rename Hevy routine "Push A" to "Push B"');
  assertEquals(rename.payload, { routine: "Push A", title: "Push B" });
  assertMatch(await rejects("hevy_update_routine", { routine: "Push A" }), /at least one change/);
});

Deno.test("calendar tools: create, move, rename, delete by ev- id", async () => {
  const { action: add } = await propose("calendar_create_event", { title: "Dentist", start: "2026-12-26T09:00-05:00", location: "Main St" });
  assertEquals(add.type, "calendar.event.upsert");
  assertEquals(add.summary, 'Add "Dentist" to your calendar');
  assertEquals(add.payload, { title: "Dentist", start: "2026-12-26T09:00:00-05:00", location: "Main St" });
  assert(!("event_id" in add.payload));
  await rejects("calendar_create_event", { title: "Dentist" });
  await rejects("calendar_create_event", { title: "Dentist", start: "2026-12-26T09:00:00Z", end: "2026-12-26T08:00:00Z" });

  const { action: move } = await propose("calendar_update_event", { event_id: "ev-3fa9c1", current_title: "Dentist", start: "2026-12-27T10:00:00-05:00", end: "2026-12-27T11:00:00-05:00" });
  assertEquals(move.summary, 'Move "Dentist" in your calendar');
  assertEquals(move.payload.event_id, "ev-3fa9c1");
  const { action: rename } = await propose("calendar_update_event", { event_id: "ev-3fa9c1", current_title: "Dentist", title: "Dentist (Dr. Lee)" });
  assertEquals(rename.summary, 'Rename "Dentist" to "Dentist (Dr. Lee)" in your calendar');
  const { action: clear } = await propose("calendar_update_event", { event_id: "ev-3fa9c1", location: null });
  assertEquals(clear.payload, { event_id: "ev-3fa9c1", location: null });   // null clears; it is kept in the payload
  assertMatch(await rejects("calendar_update_event", { event_id: "ev-3fa9c1" }), /at least one change/);
  assertMatch(await rejects("calendar_update_event", { event_id: "ABC123", title: "x" }), /ev-/);

  const { action: del } = await propose("calendar_delete_event", { event_id: "ev-3fa9c1", current_title: "Dentist" });
  assertEquals(del.type, "calendar.event.delete");
  assertEquals(del.summary, 'Delete "Dentist" from your calendar');
});

Deno.test("long titles are clipped in the summary, kept whole in the payload", async () => {
  const long = "x".repeat(150);
  const { action } = await propose("calendar_create_event", { title: long, start: "2026-12-26T09:00:00Z" });
  assert(action.summary.length < 100);
  assertEquals(action.payload.title, long);
});

Deno.test("proposals: no change cards, no undo rows, and left out of task modes and the MCP connector", async () => {
  const { result } = await propose("hevy_update_workout", { workout_id: "last", title: "x" });
  assertEquals(changeCards([{ name: "hevy_update_workout", result }]), []);
  assertEquals(createdRows([{ name: "hevy_update_workout", result }]), []);
  for (const mode of ["briefing", "capture", "weekly_review", "plan_day"]) {
    const task = taskFor(mode);
    if (!task) continue;
    for (const n of task.tools as string[]) assert(!DEVICE_ONLY_TOOLS.has(n), `${mode}: ${n}`);
  }
  for (const n of DEVICE_ONLY_TOOLS) assert(!MCP_TOOLS.some((t) => t.name === n), n);
});

Deno.test("agent loop collects confirm actions next to reminder actions", async () => {
  let step = 0;
  // deno-lint-ignore no-explicit-any
  const createMessage = (): Promise<any> => {
    step++;
    if (step === 1) {
      return Promise.resolve({ stop_reason: "tool_use", content: [{ type: "tool_use", id: "t1", name: "hevy_update_workout", input: { workout_id: "last", title: "Onelife day 31" } }] });
    }
    return Promise.resolve({ stop_reason: "end_turn", content: [{ type: "text", text: 'Proposed renaming your last workout to "Onelife day 31". Tap Confirm to apply.' }] });
  };
  const r = await runAgent([], { role: "user", content: "rename my last workout in hevy to onelife day 31" }, {
    createMessage, runTool: (name, input) => runTool(name, input, noDb),
  });
  assertEquals(r.deviceActions.length, 1);
  assertEquals(r.deviceActions[0].type, "hevy.workout.update");
  assertMatch(r.reply, /Tap Confirm to apply/);
});

Deno.test("system prompt: Hevy and Calendar changes are proposals that need Confirm", () => {
  assert(!SYSTEM_PROMPT.includes("read-only here"));
  for (const phrase of ["Tap Confirm to apply.", "Never say it's done", "hevy_update_workout", "calendar_update_event", "update_reminder", "Never invent numbers"]) {
    assert(SYSTEM_PROMPT.includes(phrase), phrase);
  }
});
