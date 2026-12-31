// Gym routine auto-update from chat: hevy_update_routine with from_history (weights, reps, rest from recent
// workouts, applied on the phone with the same engine as Gym → Routine auto-update). No DB, no Hevy call here.
import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";
import { type ConfirmAction, runTool } from "./tools.ts";
import { AUTO_EDIT_TOOLS, autoApplyOutcome } from "./auto_apply.ts";
import { SYSTEM_PROMPT } from "./agent.ts";

const noDb = () => {
  throw new Error("device tools must not call the database");
};

Deno.test("hevy_update_routine from_history: one card, routine + flag only, auto-apply edit", async () => {
  const out = await runTool("hevy_update_routine", { routine: "Push", from_history: true }, noDb);
  assert(out.ok, out.ok ? "" : out.error);
  const action = out.deviceAction as ConfirmAction;
  assertEquals(action.type, "hevy.routine.upsert");
  assertEquals(action.summary, 'Update Hevy routine "Push" from your recent workouts');
  assertEquals(action.payload, { routine: "Push", from_history: true });
  assert(AUTO_EDIT_TOOLS.has("hevy_update_routine"));
  const auto = autoApplyOutcome("hevy_update_routine", out);
  assert(auto.ok);
  assertEquals((auto.deviceAction as { auto_apply?: boolean }).auto_apply, true);
});

Deno.test("hevy_update_routine from_history: never mixed with numbers, titles or notes", async () => {
  for (const extra of [{ title: "Push B" }, { notes: "x" }, { exercises: [{ title: "Bench", sets: [{ reps: 8 }] }] }]) {
    const out = await runTool("hevy_update_routine", { routine: "Push", from_history: true, ...extra }, noDb);
    if (out.ok) throw new Error("should reject " + JSON.stringify(extra));
    assertMatch(out.error, /from_history/);
  }
  const off = await runTool("hevy_update_routine", { routine: "Push", from_history: false }, noDb);
  assert(!off.ok);
});

Deno.test("prompt tells the model to use from_history for routine updates from workouts", () => {
  assert(SYSTEM_PROMPT.includes("from_history"));
});
