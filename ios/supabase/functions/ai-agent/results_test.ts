import { assertEquals } from "jsr:@std/assert@1.0.13";
import { changeCards } from "./results.ts";

Deno.test("change cards: one line per written row, from the returned rows only", () => {
  const cards = changeCards([
    { name: "create_reminder", result: { action: "created", reminder: { id: "r1", title: "Call mom", remind_at: "2026-12-25T18:00:00Z" } } },
    { name: "upsert_item", result: { action: "created", item: { id: "i1", title: "Buy milk", due_date: null } } },
    { name: "record_metric", result: { action: "recorded", metric: { id: "m1", name: "weight", value: 80.5, unit: "kg", recorded_at: "2026-12-24T08:00:00Z" } } },
    { name: "log_interaction", result: { action: "logged", person_created: true, person: { id: "p1", name: "Sam" }, interaction: { id: "x1", person_id: "p1", happened_at: "2026-12-23T20:00:00Z" } } },
    { name: "remember", result: { action: "saved", memory: { id: "mem1", text: "Prefers mornings" } } },
    { name: "log_habit", result: { action: "logged", log: { id: "l1", note: null, logged_at: "2026-12-24T07:00:00Z" } } },
    { name: "query_area", result: { items: [] } },
    { name: "list_reminders", result: [{ id: "r9", title: "x" }] },
    { name: "create_area", result: { action: "exists", area: { id: "a1", name: "Home" } } },
  ]);
  assertEquals(cards, [
    { kind: "reminder", action: "created", id: "r1", title: "Call mom", at: "2026-12-25T18:00:00Z" },
    { kind: "item", action: "created", id: "i1", title: "Buy milk", at: null },
    { kind: "metric", action: "recorded", id: "m1", title: "weight 80.5 kg", at: "2026-12-24T08:00:00Z" },
    { kind: "interaction", action: "logged", id: "x1", title: "Sam", at: "2026-12-23T20:00:00Z", person_id: "p1" },
    { kind: "memory", action: "saved", id: "mem1", title: "Prefers mornings", at: null },
    { kind: "log", action: "logged", id: "l1", title: "Habit done", at: "2026-12-24T07:00:00Z" },
  ]);
});

Deno.test("change cards: a row written twice keeps one card, created sticks; deletes have no id", () => {
  const cards = changeCards([
    { name: "upsert_item", result: { action: "created", item: { id: "i1", title: "Draft", due_date: null } } },
    { name: "complete_item", result: { action: "completed", item: { id: "i1", title: "Draft", due_date: null } } },
    { name: "delete_reminder", result: { action: "pending_delete", reminder: { id: "r2", title: "Old", remind_at: null } } },
    { name: "delete_item", result: { action: "deleted", id: "i3", title: "Gone" } },
    { name: "delete_metric", result: { action: "deleted", metric: { name: "steps", value: 100, recorded_at: "2026-12-20T00:00:00Z" } } },
  ]);
  assertEquals(cards.map((c) => [c.kind, c.action, c.id, c.title]), [
    ["item", "created", "i1", "Draft"],
    ["reminder", "deleted", null, "Old"],
    ["item", "deleted", null, "Gone"],
    ["metric", "deleted", null, "steps 100"],
  ]);
});

Deno.test("change cards: long titles are clipped and the list is capped", () => {
  const many = Array.from({ length: 12 }, (_, i) => ({ name: "upsert_item", result: { action: "created", item: { id: `i${i}`, title: "x".repeat(300) } } }));
  const cards = changeCards(many);
  assertEquals(cards.length, 8);
  assertEquals(cards[0].title.length, 120);
  assertEquals(changeCards([{ name: "x", result: null }, { name: "y", result: "ok" }]), []);
});
