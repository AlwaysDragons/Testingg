// "Apply edits without asking": only edits are marked for the phone; deletes, sends and creates keep the card.
import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import { AUTO_APPLY_CONTEXT, AUTO_EDIT_TOOLS, autoApplyOutcome, withEditSnapshot } from "./auto_apply.ts";
import { runTool } from "./tools.ts";

const noDb = () => Promise.resolve({ data: null, error: null });

Deno.test("auto-apply: Hevy and calendar edits are marked; the model is told they apply", async () => {
  const cases: [string, unknown][] = [
    ["hevy_update_workout", { workout_id: "last", title: "Onelife day 31" }],
    ["hevy_update_routine", { routine: "Push A", title: "Push B" }],
    ["calendar_update_event", { event_id: "ev-3fa9c1", start: "2026-12-31T16:00:00-06:00" }],
  ];
  for (const [name, input] of cases) {
    const out = autoApplyOutcome(name, await runTool(name, input, noDb));
    assert(out.ok, name);
    if (!out.ok) continue;
    assertEquals((out.deviceAction as { auto_apply?: boolean }).auto_apply, true, name);
    assertEquals((out.deviceAction as { needs_confirmation?: boolean }).needs_confirmation, true, name);
    assertEquals((out.result as { action: string }).action, "applying");
  }
});

Deno.test("auto-apply: deletes, sends, creates and Lawn Bros are never marked", async () => {
  const cases: [string, unknown][] = [
    ["calendar_delete_event", { event_id: "ev-3fa9c1" }],
    ["calendar_create_event", { title: "Dentist", start: "2026-12-31T09:00:00-06:00" }],
    ["hevy_create_workout", { title: "Push", start_time: "2026-12-30T09:00:00-06:00", end_time: "2026-12-30T10:00:00-06:00",
      exercises: [{ title: "Bench Press (Barbell)", sets: [{ weight_kg: 60, reps: 5 }] }] }],
    ["gmail_send", { to: ["a@b.co"], subject: "Hi", body: "Hello" }],
    ["lawnbros_delete_job", { job_id: "job_1734567890123" }],
    ["lawnbros_draft_message", { customer: "Ann", channel: "text", body: "Hi" }],
  ];
  for (const [name, input] of cases) {
    assert(!AUTO_EDIT_TOOLS.has(name), name);
    const raw = await runTool(name, input, noDb);
    const out = autoApplyOutcome(name, raw);
    assertEquals(out, raw, name);
    if (out.ok && out.deviceAction) assert(!("auto_apply" in out.deviceAction), name);
  }
  assert(AUTO_APPLY_CONTEXT.includes("Deletes, sends, new items and Lawn Bros still need Confirm"));
});

Deno.test("reminder edits keep their previous values for Undo; a failed read or edit gives no snapshot", async () => {
  const id = "6f1c2b1e-3d4a-4f5b-9c6d-7e8f9a0b1c2d";
  const before = { id, title: "Dentist", notes: null, remind_at: "2026-12-30T15:00:00Z", repeat_rule: null, notify_mode: "app",
    area_id: null, completed_at: null, user_id: "u" };
  const after = { ...before, remind_at: "2027-01-02T15:00:00Z" };
  const read = () => Promise.resolve({ data: before, error: null });
  const ok = () => Promise.resolve({ ok: true as const, result: { action: "updated", reminder: after }, deviceAction: null });
  const r = await withEditSnapshot("update_reminder", { id, remind_at: "2027-01-02T09:00:00-06:00" }, read, ok);
  assert(r.edit);
  assertEquals(r.edit!.before.remind_at, "2026-12-30T15:00:00Z");
  assertEquals(r.edit!.after?.remind_at, "2027-01-02T15:00:00Z");
  assert(!("user_id" in r.edit!.before), "only the restorable columns");

  const failed = await withEditSnapshot("update_reminder", { id }, read, () => Promise.resolve({ ok: false as const, error: "x" }));
  assertEquals(failed.edit, null);
  const noRead = await withEditSnapshot("complete_reminder", { id }, () => Promise.reject(new Error("down")), ok);
  assertEquals(noRead.edit, null);
  assert(noRead.outcome.ok, "the edit still runs");
  let reads = 0;
  await withEditSnapshot("delete_reminder", { id }, () => { reads++; return read(); }, ok);
  assertEquals(reads, 0, "deletes are not snapshotted here (they use the Confirm card)");
});
