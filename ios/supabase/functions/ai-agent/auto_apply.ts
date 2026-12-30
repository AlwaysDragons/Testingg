// "Apply edits without asking" (AI round 5, chat only). The app sends `auto_apply_edits: true` when the setting is
// on (Settings → Assistant, on by default). Then:
// - Edits of existing Hevy workouts / routines and calendar events still come back as the same device action (the
//   phone runs them: the Hevy key and EventKit never leave it), marked `auto_apply: true`, and the model is told
//   they are being applied, so it doesn't say "Tap Confirm". The phone decides for itself (ProposedAction
//   `AutoApply.allows`), and runs only edits; deletes, sends, new workouts / events and Lawn Bros always keep the card.
// - Reminder edits (update_reminder, complete_reminder) already apply right away; their previous values are read
//   first and returned as `edits`, so the phone's "Done" row can Undo them.
import type { ToolOutcome } from "./tools.ts";

/** The only proposals that can skip the Confirm card: edits of something that already exists, reversible on the phone. */
export const AUTO_EDIT_TOOLS: ReadonlySet<string> = new Set(["hevy_update_workout", "hevy_update_routine", "calendar_update_event"]);

/** Said in the user turn (not the system prompt, which stays byte-stable for the cache). */
export const AUTO_APPLY_CONTEXT =
  "\n\nEdits auto-apply (user setting): hevy_update_workout, hevy_update_routine and calendar_update_event run on the phone as soon as you call them, with an Undo. Say what you changed in one line; don't say \"Tap Confirm\". Deletes, sends, new items and Lawn Bros still need Confirm.";

export function autoApplyOutcome(name: string, outcome: ToolOutcome): ToolOutcome {
  if (!AUTO_EDIT_TOOLS.has(name) || !outcome.ok || !outcome.deviceAction || !("needs_confirmation" in outcome.deviceAction)) return outcome;
  const summary = (outcome.result as { summary?: string } | null)?.summary;
  return {
    ok: true,
    result: { action: "applying", summary, note: "The phone applies this now (the user's setting), with Undo. Confirm it in one line." },
    deviceAction: { ...outcome.deviceAction, auto_apply: true },
  };
}

/** Reminder columns the phone puts back on Undo. */
export const REMINDER_FIELDS = ["title", "notes", "remind_at", "repeat_rule", "notify_mode", "area_id", "completed_at"] as const;
export const SNAPSHOT_TOOLS: ReadonlySet<string> = new Set(["update_reminder", "complete_reminder"]);

export type EditSnapshot = {
  table: "reminders";
  id: string;
  tool: string;
  before: Record<string, unknown>;
  after: Record<string, unknown> | null;
};

const pick = (row: unknown): Record<string, unknown> | null => {
  if (!row || typeof row !== "object") return null;
  const r = row as Record<string, unknown>;
  return Object.fromEntries(REMINDER_FIELDS.map((k) => [k, r[k] ?? null]));
};

/**
 * Runs a reminder edit with its previous values read first. Anything else runs as it is. A failed read never blocks
 * the edit; it only means no Undo for it.
 */
export async function withEditSnapshot(
  name: string,
  input: unknown,
  read: (id: string) => PromiseLike<{ data: unknown; error: unknown }>,
  run: () => Promise<ToolOutcome>,
): Promise<{ outcome: ToolOutcome; edit: EditSnapshot | null }> {
  const id = (input as { id?: unknown } | null)?.id;
  if (!SNAPSHOT_TOOLS.has(name) || typeof id !== "string") return { outcome: await run(), edit: null };
  let before: Record<string, unknown> | null = null;
  try {
    const { data, error } = await read(id);
    if (!error) before = pick(data);
  } catch { /* no Undo for this one */ }
  const outcome = await run();
  if (!outcome.ok || !before) return { outcome, edit: null };
  const after = pick((outcome.result as { reminder?: unknown } | null)?.reminder);
  return { outcome, edit: { table: "reminders", id, tool: name, before, after } };
}
