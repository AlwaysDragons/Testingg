// ---- Deletes wait for Confirm in the in-app chat (AI round 4) ----
// When the app says it can run them (`confirm_deletes: true` in the request), the dashboard delete tools don't run
// right away in chat: they become a Confirm card ("Delete \"Dentist\"?"). On Confirm the phone calls the very same
// Postgres function the tool would have called (as the user, RLS applies), so nothing new is stored anywhere.
// An older app doesn't send the flag and keeps the old behaviour. The MCP connector is not affected.
import { TOOLS, type ConfirmAction, type ToolOutcome } from "./tools.ts";

/** Delete tool → the table its id points to (null: no id lookup) and the noun for its card. */
export const CONFIRMED_DELETES: Record<string, { table: string | null; noun: string }> = {
  delete_item: { table: "items", noun: "item" },
  delete_reminder: { table: "reminders", noun: "reminder" },
  delete_subscription: { table: "subscriptions", noun: "subscription" },
  delete_log: { table: "logs", noun: "log entry" },
  delete_interaction: { table: "interactions", noun: "hangout" },
  delete_person: { table: null, noun: "person" },
  delete_metric: { table: null, noun: "entry" },
  delete_document: { table: "documents", noun: "document" },
};

export const DELETE_ACTION = "dashboard.delete" as const;

const clip = (s: string, n = 60) => (s.length > n ? s.slice(0, n - 1).trimEnd() + "…" : s);

/** What the row is called on its card: title, name, note or content, in that order. */
export function rowTitle(row: Record<string, unknown> | null | undefined): string | null {
  if (!row) return null;
  for (const k of ["title", "name", "note", "notes", "content", "kind"]) {
    const v = row[k];
    if (typeof v === "string" && v.trim()) return clip(v.replace(/\s+/g, " ").trim());
  }
  return null;
}

export function deleteSummary(tool: string, input: Record<string, unknown>, title: string | null): string {
  const noun = CONFIRMED_DELETES[tool]?.noun ?? "this";
  if (tool === "delete_person") return `Remove ${clip(String(input.person ?? "this person"))} and their history?`;
  if (tool === "delete_metric") {
    const day = typeof input.date === "string" ? ` from ${input.date}` : "";
    return `Delete the latest ${clip(String(input.name ?? "entry"))} entry${day}?`;
  }
  return title ? `Delete ${noun} "${title}"?` : `Delete this ${noun}?`;
}

type Lookup = (table: string, id: string) => PromiseLike<{ data: Record<string, unknown> | null; error: unknown }>;

/**
 * The Confirm card for a delete. Unknown ids are refused here (no card for a row that isn't there).
 * A failed lookup still makes the card, just without the title.
 */
export async function proposeDelete(tool: string, input: unknown, lookup: Lookup): Promise<ToolOutcome> {
  // deno-lint-ignore no-explicit-any
  const spec = (TOOLS as Record<string, any>)[tool];
  const meta = CONFIRMED_DELETES[tool];
  if (!spec?.toRpc || !meta) return { ok: false, error: `unknown_tool: ${tool}` };
  const parsed = spec.schema.safeParse(input);
  if (!parsed.success) return { ok: false, error: "invalid_arguments" };
  const args = parsed.data as Record<string, unknown>;
  let title: string | null = null;
  if (meta.table && typeof args.id === "string") {
    try {
      const { data, error } = await lookup(meta.table, args.id);
      if (!error && !data) return { ok: false, error: `not_found: no ${meta.noun} with that id; look it up again` };
      title = rowTitle(data);
    } catch { /* no title then */ }
  }
  const rpc = spec.toRpc(parsed.data) as { fn: string; args: Record<string, unknown> };
  const summary = deleteSummary(tool, args, title);
  const action: ConfirmAction = {
    type: DELETE_ACTION,
    id: crypto.randomUUID(),
    needs_confirmation: true,
    summary,
    payload: { tool, fn: rpc.fn, args: rpc.args, ...(title ? { title } : {}) },
  };
  return {
    ok: true,
    result: { action: "proposed", needs_confirmation: true, summary,
      note: "Not deleted yet. The phone shows a card; it is deleted only after the user taps Confirm. Say what you proposed in one line and end with \"Tap Confirm to apply.\"" },
    deviceAction: action,
  };
}
