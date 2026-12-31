// Result cards for a chat turn: one short line per thing the agent created or changed, so the app can
// show "Reminder · Call mom · Tomorrow 6 PM" under the reply and open it. Built only from the rows the
// tools returned (nothing is guessed). Reads, failures and tools without a row are left out.

export type ChangeKind = "item" | "reminder" | "log" | "metric" | "person" | "interaction" | "memory" | "area";

export type ChangeCard = {
  kind: ChangeKind;
  /** created | updated | completed | logged | recorded | saved | deleted ... (from the tool result). */
  action: string;
  /** The row's id, null when the row is gone (deleted) or wasn't returned. */
  id: string | null;
  title: string;
  /** The row's own time: a reminder's remind_at, an item's due date, when a log or metric was recorded. */
  at: string | null;
  /** For interactions: whose page to open. */
  person_id?: string | null;
};

const MAX_CARDS = 8;
const MAX_TITLE = 120;

// Titles for rows that carry no text of their own (a habit check-off, a focus session).
const FALLBACK_TITLES: Record<string, string> = {
  log_habit: "Habit done",
  start_focus_session: "Focus started",
  end_focus_session: "Focus ended",
};

const str = (v: unknown): string | null => (typeof v === "string" && v.trim() ? v.trim() : null);
const clip = (s: string) => (s.length > MAX_TITLE ? s.slice(0, MAX_TITLE - 1).trimEnd() + "…" : s);

function metricTitle(m: Record<string, unknown>): string | null {
  const name = str(m.name);
  if (!name) return null;
  const value = typeof m.value === "number" ? String(m.value) : str(m.value);
  const unit = str(m.unit);
  return [name, value, value ? unit : null].filter(Boolean).join(" ");
}

function cardFor(name: string, r: Record<string, any>): ChangeCard | null {
  const action = str(r.action);
  // "proposed": a Hevy or Calendar change waiting for Confirm on the phone (shown from device_actions, not as a card).
  if (!action || action === "none" || action === "exists" || action === "kept_manual" || action === "proposed") return null;
  const deleted = action === "deleted" || action === "pending_delete";
  const act = deleted ? "deleted" : action;

  if (r.reminder && typeof r.reminder === "object") {
    const t = str(r.reminder.title);
    return t ? { kind: "reminder", action: act, id: deleted ? null : str(r.reminder.id), title: t, at: str(r.reminder.remind_at) } : null;
  }
  if (r.item && typeof r.item === "object") {
    const t = str(r.item.title);
    return t ? { kind: "item", action: act, id: str(r.item.id), title: t, at: str(r.item.due_date) } : null;
  }
  if (r.interaction && typeof r.interaction === "object") {
    const who = str(r.person?.name);
    const personId = str(r.person?.id) ?? str(r.interaction.person_id);
    return {
      kind: "interaction", action: act, id: str(r.interaction.id), title: who ?? "Time together",
      at: str(r.interaction.happened_at), person_id: personId,
    };
  }
  if (r.log && typeof r.log === "object") {
    const t = str(r.log.note) ?? FALLBACK_TITLES[name] ?? "Log entry";
    return { kind: "log", action: act, id: str(r.log.id), title: t, at: str(r.log.logged_at) };
  }
  if (r.metric && typeof r.metric === "object") {
    const t = metricTitle(r.metric);
    return t ? { kind: "metric", action: act, id: deleted ? null : str(r.metric.id), title: t, at: str(r.metric.recorded_at) } : null;
  }
  if (r.memory && typeof r.memory === "object") {
    const t = str(r.memory.text);
    return t ? { kind: "memory", action: act, id: str(r.memory.id), title: t, at: null } : null;
  }
  if (r.person && typeof r.person === "object") {
    const t = str(r.person.name);
    return t ? { kind: "person", action: act, id: str(r.person.id), title: t, at: null } : null;
  }
  if (r.area && typeof r.area === "object") {
    const t = str(r.area.name);
    return t ? { kind: "area", action: act, id: str(r.area.id), title: t, at: null } : null;
  }
  // Deletes that return only a title or name.
  if (deleted && name === "delete_item" && str(r.title)) return { kind: "item", action: "deleted", id: null, title: str(r.title)!, at: null };
  if (deleted && name === "delete_person" && str(r.name)) return { kind: "person", action: "deleted", id: null, title: str(r.name)!, at: null };
  return null;
}

/** One card per row the turn wrote, in order. A row written twice keeps one card with its latest state;
 *  "created" sticks so the app knows it's new. */
export function changeCards(toolResults: { name: string; result: unknown }[]): ChangeCard[] {
  const out: ChangeCard[] = [];
  for (const { name, result } of toolResults) {
    if (!result || typeof result !== "object" || Array.isArray(result)) continue;
    // log_food: one card per food ("Lay's Barbecue potato chips · 150 kcal est.").
    const food = result as { action?: unknown; items?: { name?: unknown; calories?: unknown; log_id?: unknown }[]; logged_at?: unknown };
    if (food.action === "food_logged" && Array.isArray(food.items)) {
      for (const it of food.items) {
        const t = str(it?.name);
        if (!t) continue;
        const kcal = typeof it.calories === "number" ? ` · ${it.calories} kcal est.` : "";
        out.push({ kind: "log", action: "logged", id: str(it.log_id), title: clip(t + kcal), at: str(food.logged_at) });
      }
      continue;
    }
    const card = cardFor(name, result as Record<string, any>);
    if (!card) continue;
    card.title = clip(card.title);
    const i = card.id ? out.findIndex((c) => c.kind === card.kind && c.id === card.id) : -1;
    if (i >= 0) {
      const created = out[i].action === "created" && card.action !== "deleted";
      out[i] = { ...card, action: created ? "created" : card.action };
    } else {
      out.push(card);
    }
  }
  return out.slice(0, MAX_CARDS);
}
