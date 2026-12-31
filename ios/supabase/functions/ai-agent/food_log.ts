// log_food: the chat (and Claude connector) tool that logs what the user ate with estimated calories and macros,
// writing the SAME records the app's Nutrition page writes (one data model, ios/CLAUDE.md "meals = logs + metrics"):
//   - one meal log per food in the Nutrition area: note = the food, data = {meal: true, calories, protein_g, carbs_g,
//     fat_g, fiber_g, sugar_g, sodium_mg, servings, serving, per_serving, source, source_name, confidence,
//     estimated: true, ...}
//   - a `calories` (kcal) and a `protein_g` (g) metric per food, data.meal_id = that log's id. The rings and daily
//     totals sum these metrics, so they update at once; edit / delete in the app follows meal_id.
// Writes run as the user (RLS): in ai-agent straight to the tables; through the connector with ai_log_food
// (migration 20261027000040, not applied yet), and if that function isn't there, with the older record_metric +
// log_entry functions so nothing is lost. Logging applies right away; the reply's Undo removes the rows.
import { z } from "npm:zod@4.6.7";
import {
  estimateFoods, type FoodItemEstimate, type ModelGuess, normalizeText, parseFoodText, type ParsedFood, type ResolveDeps,
  summaryLine, totals, type Unresolved,
} from "./food_estimate.ts";

export type FoodRowLog = { id: string; note: string; logged_at: string; data: Record<string, unknown> };
export type FoodRowMetric = { name: "calories" | "protein_g"; value: number; unit: string; recorded_at: string; data: Record<string, unknown> };
export type FoodEntry = { log: FoodRowLog; metrics: FoodRowMetric[] };

/** Writes entries into the user's Nutrition area (created if missing); returns what was written. */
export type FoodWriter = (entries: FoodEntry[]) => Promise<{ logs: { id: string; note: string; logged_at: string }[]; metrics: { id: string; name: string; value: number }[] }>;

const DEFAULT_TARGETS = { water_ml: 2500, protein_g: 140, calories: 2400 };

/** The log + metric rows for one estimated food. `via` says who logged it (chat / app). */
export function foodEntry(item: FoodItemEstimate, opts: { id: string; loggedAt: string; mealSlot?: string | null; group?: string; via: "chat" | "app" }): FoodEntry {
  const data: Record<string, unknown> = {
    meal: true,
    calories: item.calories,
    servings: item.servings,
    serving: item.serving,
    serving_label: item.serving_label,
    per_serving: item.per_serving,
    source: item.source,
    source_name: item.source_name,
    confidence: item.confidence,
    estimated: true,
    food_text: item.text,
    via: opts.via,
  };
  for (const k of ["protein_g", "carbs_g", "fat_g", "fiber_g", "sugar_g", "sodium_mg"] as const) {
    const v = item[k];
    if (typeof v === "number" && Number.isFinite(v)) data[k] = v;
  }
  if (item.brand) data.brand = item.brand;
  if (item.assumption) data.assumption = item.assumption;
  if (item.grams) data.grams = item.grams;
  if (opts.mealSlot) data.meal_slot = opts.mealSlot;
  if (opts.group) data.entry_group = opts.group;
  const link = { meal_id: opts.id, estimated: true };
  const metrics: FoodRowMetric[] = [];
  if (item.calories > 0) metrics.push({ name: "calories", value: item.calories, unit: "kcal", recorded_at: opts.loggedAt, data: link });
  if ((item.protein_g ?? 0) > 0) metrics.push({ name: "protein_g", value: item.protein_g!, unit: "g", recorded_at: opts.loggedAt, data: link });
  return { log: { id: opts.id, note: item.name.slice(0, 200), logged_at: opts.loggedAt, data }, metrics };
}

// ---------------------------------------------------------------- table writer (ai-agent, as the user)

type AreaRow = { id: string; name: string; config: Record<string, unknown> | null };
export type TableClient = {
  areas: () => PromiseLike<{ data: AreaRow[] | null; error: { message: string } | null }>;
  createArea: (row: Record<string, unknown>) => PromiseLike<{ data: AreaRow | null; error: { message: string } | null }>;
  insert: (table: "logs" | "metrics", rows: Record<string, unknown>[]) => PromiseLike<{ data: Record<string, unknown>[] | null; error: { message: string } | null }>;
  remove: (table: "logs", ids: string[]) => PromiseLike<unknown>;
};

/** The Nutrition area the app uses: the one with nutrition targets, else the one named Nutrition. */
export function pickNutritionArea(areas: AreaRow[]): AreaRow | null {
  return areas.find((a) => a.config && typeof a.config === "object" && "targets" in a.config)
    ?? areas.find((a) => a.name.trim().toLowerCase() === "nutrition") ?? null;
}

export function tableWriter(c: TableClient): FoodWriter {
  return async (entries) => {
    const { data: areas, error } = await c.areas();
    if (error) throw new Error(error.message);
    let area = pickNutritionArea(areas ?? []);
    if (!area) {
      const made = await c.createArea({
        name: "Nutrition", kind: "custom", icon: "drop", color: "#4FB3D9", pinned: true, sort_order: (areas ?? []).length,
        config: { targets: DEFAULT_TARGETS, supplements: [] },
      });
      if (made.error || !made.data) throw new Error(made.error?.message ?? "area_create_failed");
      area = made.data;
    }
    const logs = entries.map((e) => ({ ...e.log, area_id: area!.id }));
    const li = await c.insert("logs", logs);
    if (li.error) throw new Error(li.error.message);
    const metricRows = entries.flatMap((e) => e.metrics.map((m) => ({ ...m, area_id: area!.id, source: "ai" })));
    if (metricRows.length) {
      const mi = await c.insert("metrics", metricRows);
      if (mi.error) {
        // All or nothing: a meal log without its numbers would be logged again on retry.
        await c.remove("logs", logs.map((l) => l.id));
        throw new Error(mi.error.message);
      }
      return { logs: logs.map(({ id, note, logged_at }) => ({ id, note, logged_at })), metrics: (mi.data ?? []).map((m) => ({ id: String(m.id), name: String(m.name), value: Number(m.value) })) };
    }
    return { logs: logs.map(({ id, note, logged_at }) => ({ id, note, logged_at })), metrics: [] };
  };
}

// ---------------------------------------------------------------- rpc writer (connector)

type Rpc = (fn: string, args: Record<string, unknown>) => PromiseLike<{ data: unknown; error: { message: string } | null }>;
const MISSING_FN = /unknown_function|does not exist|could not find the function|PGRST202/i;

export function rpcWriter(rpc: Rpc): FoodWriter {
  return async (entries) => {
    const { data, error } = await rpc("ai_log_food", { p_entries: entries });
    if (!error) {
      const d = data as { logs?: { id: string; note: string; logged_at: string }[]; metrics?: { id: string; name: string; value: number }[] } | null;
      return { logs: d?.logs ?? [], metrics: d?.metrics ?? [] };
    }
    if (!MISSING_FN.test(error.message)) throw new Error(error.message);
    // Before the migration: the same numbers through the older functions (the log keeps them in its note).
    const logs: { id: string; note: string; logged_at: string }[] = [];
    const metrics: { id: string; name: string; value: number }[] = [];
    for (const e of entries) {
      for (const m of e.metrics) {
        const r = await rpc("ai_record_metric", { p_area: "Nutrition", p_name: m.name, p_value: m.value, p_unit: m.unit, p_recorded_at: m.recorded_at });
        if (r.error) throw new Error(r.error.message);
        const row = (r.data as { metric?: { id: string } } | null)?.metric;
        if (row?.id) metrics.push({ id: row.id, name: m.name, value: m.value });
      }
      const kcal = e.log.data.calories;
      const r = await rpc("ai_log_entry", { p_area: "Nutrition", p_note: `${e.log.note} · ${kcal} kcal (est.)`, p_item_id: null, p_logged_at: e.log.logged_at });
      if (r.error) throw new Error(r.error.message);
      const row = (r.data as { log?: { id: string; note: string; logged_at: string } } | null)?.log;
      if (row?.id) logs.push(row);
    }
    return { logs, metrics };
  };
}

// ---------------------------------------------------------------- the tool

const num = (max: number) => z.number().finite().min(0).max(max).nullable().optional();
export const logFoodSchema = z.strictObject({
  text: z.string().trim().min(1).max(1000).describe("What the user said they ate, in their words"),
  items: z.array(z.strictObject({
    name: z.string().trim().min(1).max(120).describe("Food, with brand if said (\"bbq lays\")"),
    quantity: z.number().positive().max(100).optional().describe("How many (2 eggs → 2)"),
    unit: z.string().trim().max(20).optional().describe("bag, slice, piece, oz, g, ml, cup…"),
    amount: z.number().positive().max(10_000).optional().describe("With a weight/volume unit: 1.55 (oz)"),
    size: z.string().trim().max(20).optional().describe("small/medium/large/grande…"),
    estimate: z.strictObject({ calories: z.number().finite().positive().max(5000), protein_g: num(400), carbs_g: num(1000), fat_g: num(500) })
      .optional().describe("Your best guess; used only if no reference knows it"),
  })).max(12).optional(),
  meal: z.enum(["breakfast", "lunch", "dinner", "snack"]).optional(),
  logged_at: z.string().max(40).optional().describe("ISO 8601 with offset; default now"),
});
export type LogFoodInput = z.infer<typeof logFoodSchema>;

export const LOG_FOOD_DESCRIPTION =
  "Log food/drinks the user ate. Calories and macros are estimated here from label values, USDA and Open Food Facts; never ask for calories first. Pass their words as text (items if you split them). Logged at once (Undo in the app). Reply with the returned summary; if unresolved, ask its question.";

const WEIGHT_OR_VOLUME = /^(oz|ounces?|g|grams?|kg|lbs?|pounds?|ml|l|liters?|fl oz|floz|cups?|tbsp|tablespoons?|tsp|teaspoons?|pints?)$/;

/** The model's split items as parsed foods (it reads the user better than a regex can). */
export function parsedFromItems(items: NonNullable<LogFoodInput["items"]>): ParsedFood[] {
  return items.map((i) => {
    const unit = i.unit?.toLowerCase().replace(/\.$/, "") ?? null;
    const measure = unit && WEIGHT_OR_VOLUME.test(unit);
    const value = i.amount ?? (measure ? i.quantity : undefined);
    const [base] = parseFoodText(i.name);
    return {
      text: i.name,
      name: base?.name ?? normalizeText(i.name),
      brand: base?.brand ?? null,
      count: measure ? (i.amount ? i.quantity ?? 1 : 1) : i.quantity ?? base?.count ?? 1,
      countExplicit: i.quantity !== undefined ? i.quantity !== 1 : base?.countExplicit ?? false,
      unit: measure ? null : unit ?? base?.unit ?? null,
      amount: measure && value ? { value, unit: unit === "floz" ? "fl oz" : unit === "liters" ? "l" : unit! } : base?.amount ?? null,
      size: i.size?.toLowerCase() ?? base?.size ?? null,
    };
  });
}

export type FoodToolExtras = {
  /** ai-agent: writes as the user straight to the tables. Without it (connector) the rpc writer is used. */
  foodWriter?: FoodWriter;
  /** Foods already logged in this request, so a repeated call in the same turn can't log them twice. */
  foodSeen?: Set<string>;
  fetch?: ResolveDeps["fetcher"];
  /** Tests turn the network off. */
  useOpenFoodFacts?: boolean;
  now?: () => Date;
  newId?: () => string;
};

export type FoodToolResult = {
  action: "food_logged" | "needs_info" | "already_logged";
  summary: string;
  total: ReturnType<typeof totals>;
  items: (Pick<FoodItemEstimate, "name" | "serving" | "calories" | "protein_g" | "carbs_g" | "fat_g" | "source_name" | "confidence" | "assumption"> & { log_id: string | null })[];
  unresolved: Unresolved[];
  rows: { table: "logs" | "metrics"; id: string }[];
  logged_at: string | null;
  note: string;
};

const seenKey = (i: FoodItemEstimate) => `${i.name}|${i.servings}`;

export async function runLogFood(input: LogFoodInput, rpc: Rpc, extras: FoodToolExtras = {}): Promise<FoodToolResult> {
  const parsed = input.items?.length ? parsedFromItems(input.items) : parseFoodText(input.text);
  const guesses: (ModelGuess | null)[] = (input.items ?? []).map((i) => i.estimate ?? null);
  const byText = new Map(parsed.map((p, i) => [p, guesses[i] ?? null]));
  const est = await estimateFoods(input.text, {
    fetcher: extras.fetch, useOpenFoodFacts: extras.useOpenFoodFacts ?? true,
    modelGuess: (p) => byText.get(p) ?? null,
  }, parsed);
  const seen = extras.foodSeen ?? new Set<string>();
  const fresh = est.items.filter((i) => !seen.has(seenKey(i)));
  const base = { total: totals(fresh), unresolved: est.unresolved, rows: [] as FoodToolResult["rows"] };
  if (!fresh.length) {
    const already = est.items.length > 0;
    return {
      ...base, action: already ? "already_logged" : "needs_info", items: [], logged_at: null,
      summary: already ? "Already logged in this reply." : "",
      note: already ? "These foods were logged earlier in this turn; don't log them again." : "Nothing logged. Ask the user the unresolved question in one short line.",
    };
  }
  const now = (extras.now ?? (() => new Date()))();
  const loggedAt = input.logged_at && !Number.isNaN(Date.parse(input.logged_at)) ? input.logged_at : now.toISOString();
  const newId = extras.newId ?? (() => crypto.randomUUID());
  const group = newId();
  const slot = input.meal ?? null;
  const entries = fresh.map((i) => foodEntry(i, { id: newId(), loggedAt, mealSlot: slot, group, via: "chat" }));
  const writer = extras.foodWriter ?? rpcWriter(rpc);
  const written = await writer(entries);
  for (const i of fresh) seen.add(seenKey(i));
  const ids = new Set(written.logs.map((l) => l.id));
  return {
    ...base,
    action: "food_logged",
    summary: summaryLine(fresh),
    items: fresh.map((i, k) => ({
      name: i.name, serving: i.serving, calories: i.calories, protein_g: i.protein_g, carbs_g: i.carbs_g, fat_g: i.fat_g,
      source_name: i.source_name, confidence: i.confidence, assumption: i.assumption,
      log_id: ids.has(entries[k].log.id) ? entries[k].log.id : written.logs[k]?.id ?? null,
    })),
    rows: [...written.logs.map((l) => ({ table: "logs" as const, id: l.id })), ...written.metrics.map((m) => ({ table: "metrics" as const, id: m.id }))],
    logged_at: loggedAt,
    note: est.unresolved.length
      ? "Logged the rest. Say the summary, then ask the unresolved question in one line."
      : "Logged. Reply with the summary line (estimates, user can tap to adjust). Don't ask for calories.",
  };
}
