// Nutrition estimates and log_food (food_reference.ts, food_estimate.ts, food_log.ts).
import { assert, assertAlmostEquals, assertEquals } from "jsr:@std/assert@1.0.13";
import {
  estimateFoods, labelVolumeMl, lookupReference, parseFoodText, parseGuesses, scale, searchOpenFoodFacts, servingsFor,
  summaryLine, estimateForApp, mealSlotFrom,
} from "./food_estimate.ts";
import { FOOD_REFERENCE } from "./food_reference.ts";
import { foodEntry, type FoodEntry, pickNutritionArea, rpcWriter, runLogFood, tableWriter } from "./food_log.ts";
import { runTool, TOOL_DEFINITIONS } from "./tools.ts";
import { changeCards } from "./results.ts";
import { createdRows } from "./tasks.ts";
import { SYSTEM_PROMPT } from "./agent.ts";

const offline = { useOpenFoodFacts: false };

// ---- parsing ----

Deno.test("parse: vending machine Hershey's bar and bag of BBQ Lay's are two items; 'cookies and creme' stays one", () => {
  const p = parseFoodText("a hershey cookies and creme bar and a bag of bbq lays from the vending machine");
  assertEquals(p.length, 2);
  assertEquals(p[0].name, "hershey cookies and creme");
  assertEquals(p[0].unit, "bar");
  assertEquals(p[0].count, 1);
  assertEquals(p[1].name, "bbq lays");
  assertEquals(p[1].unit, "bag");
});

Deno.test("parse: '2 eggs and toast with butter' → 2 eggs, toast, butter", () => {
  const p = parseFoodText("2 eggs and toast with butter");
  assertEquals(p.map((x) => x.name), ["eggs", "toast", "butter"]);
  assertEquals(p[0].count, 2);
  assert(p[0].countExplicit);
  assertEquals(p[1].count, 1);
});

Deno.test("parse: size words and amounts", () => {
  const fries = parseFoodText("large mcdonalds fries")[0];
  assertEquals(fries.size, "large");
  assertEquals(fries.name, "mcdonalds fries");
  const latte = parseFoodText("16 oz starbucks caramel latte")[0];
  assertEquals(latte.amount, { value: 16, unit: "oz" });
  assertEquals(latte.name, "starbucks caramel latte");
  const mixed = parseFoodText("I had half an avocado, 2 cups of rice for lunch");
  assertEquals(mixed.map((x) => x.name), ["avocado", "rice"]);
  assertEquals(mixed[0].count, 0.5);
  assertEquals(mixed[1].amount, { value: 2, unit: "cups" });
  assertEquals(mealSlotFrom("2 eggs for breakfast"), "breakfast");
  // "big mac" is a name, not a size.
  assertEquals(parseFoodText("a big mac")[0].size, null);
  // A brand at the end applies to every item.
  const mcd = parseFoodText("a big mac and 10 piece nuggets from mcdonalds");
  assert(mcd.every((x) => x.name.includes("mcdonalds")), JSON.stringify(mcd));
  assertEquals(mcd[1].unit, "piece");
});

// ---- reference lookup ----

Deno.test("reference: the table is large, unique enough and every row is sane", () => {
  assert(FOOD_REFERENCE.length >= 250, `${FOOD_REFERENCE.length} rows`);
  for (const r of FOOD_REFERENCE) {
    const p = r.per;
    assert(p.calories >= 0 && p.calories < 2000, r.name);
    // Energy roughly matches the macros (4/4/9), allowing for label rounding and alcohol.
    const fromMacros = p.protein_g * 4 + p.carbs_g * 4 + p.fat_g * 9;
    if (p.calories > 40 && !/beer|wine|liquor|seltzer|corona|coors|michelob|bud light|margarita/i.test(r.name)) {
      assert(Math.abs(fromMacros - p.calories) / p.calories < 0.3, `${r.name}: ${p.calories} kcal vs ${Math.round(fromMacros)} from macros`);
    }
  }
});

Deno.test("reference: brand + product, generic, and size variants", () => {
  assertEquals(lookupReference("hershey cookies and creme")?.ref.per.calories, 220);
  assertEquals(lookupReference("bbq lays")?.ref.name, "Lay's Barbecue potato chips");
  assertEquals(lookupReference("lays")?.ref.name, "Lay's Classic potato chips");
  assertEquals(lookupReference("peanut butter")?.ref.name, "Peanut butter");
  assertEquals(lookupReference("butter")?.ref.name, "Butter");
  assertEquals(lookupReference("mcdonalds fries", "large")?.ref.per.calories, 480);
  assertEquals(lookupReference("mcdonalds fries")?.ref.size, "medium");
  assertEquals(lookupReference("cheesecake factory chicken madeira")?.coverage! < 0.5, true);
});

// ---- scaling ----

Deno.test("scaling: servings × per-serving values; oz / g / ml / cups; pieces; snapping to a package", () => {
  const per = { calories: 150, protein_g: 2, carbs_g: 15, fat_g: 9, fiber_g: 1, sugar_g: 2, sodium_mg: 200 };
  assertEquals(scale(per, 2), { calories: 300, protein_g: 4, carbs_g: 30, fat_g: 18, fiber_g: 2, sugar_g: 4, sodium_mg: 400 });
  const bar = { grams: 43, ml: null, count: null, byPiece: false, serving: "1 bar (1.55 oz, 43 g)" };
  const base = { count: 1, countExplicit: false, unit: null, size: null };
  // 1.55 oz = 43.9 g: the label bar, not 1.02 bars.
  assertEquals(servingsFor(bar, { ...base, amount: { value: 1.55, unit: "oz" } }).servings, 1);
  assertAlmostEquals(servingsFor(bar, { ...base, amount: { value: 86, unit: "g" } }).servings, 2, 0.01);
  const coke = { grams: null, ml: 355, count: null, byPiece: false, serving: "1 can (12 fl oz)" };
  assertAlmostEquals(servingsFor(coke, { ...base, amount: { value: 20, unit: "oz" } }).servings, 1.667, 0.01);
  assertAlmostEquals(servingsFor(coke, { ...base, amount: { value: 500, unit: "ml" } }).servings, 1.408, 0.01);
  const rice = { grams: 158, ml: null, count: null, byPiece: false, serving: "1 cup (158 g)" };
  assertEquals(servingsFor(rice, { ...base, amount: { value: 2, unit: "cups" } }).servings, 2);
  assertEquals(labelVolumeMl("1 pat (1 tsp, 5 g)"), 5);
  assertEquals(labelVolumeMl("1/4 cup (80 g)"), 60);
  const nuggets = { grams: null, ml: null, count: 6, byPiece: false, serving: "6 pieces" };
  assertAlmostEquals(servingsFor(nuggets, { ...base, count: 10, countExplicit: true, unit: "piece", amount: null }).servings, 1.667, 0.01);
  assertEquals(servingsFor(nuggets, { ...base, amount: null }).servings, 1);
  const poptart = { grams: 96, ml: null, count: 2, byPiece: true, serving: "2 pastries (96 g)" };
  assertEquals(servingsFor(poptart, { ...base, amount: null }).servings, 0.5); // "a pop tart" is one pastry
  const egg = { grams: 50, ml: null, count: 1, byPiece: true, serving: "1 large egg (50 g)" };
  assertEquals(servingsFor(egg, { ...base, count: 2, countExplicit: true, amount: null }).servings, 2);
  const latte = { grams: null, ml: 473, count: null, byPiece: false, serving: "grande (16 fl oz)" };
  assertAlmostEquals(servingsFor(latte, { ...base, size: "venti", amount: null }).servings, 1.25, 0.01);
});

Deno.test("estimate: the four example sentences", async () => {
  const vending = await estimateFoods("a hershey cookies and creme bar and a bag of bbq lays from the vending machine", offline);
  assertEquals(vending.items.map((i) => i.calories), [220, 150]);
  assertEquals(vending.total.calories, 370);
  assert(vending.items.every((i) => i.source === "label" && i.estimated));
  assert(vending.items[1].assumption!.includes("1 oz"), vending.items[1].assumption!);
  assert(vending.items[0].serving.includes("1.55 oz"));

  const breakfast = await estimateFoods("2 eggs and toast with butter", offline);
  assertEquals(breakfast.items.map((i) => i.calories), [144, 75, 36]);
  assertEquals(breakfast.total.calories, 255);
  assertEquals(breakfast.items[0].source, "usda");

  const fries = await estimateFoods("large mcdonalds fries", offline);
  assertEquals(fries.items[0].calories, 480);
  assertEquals(fries.items[0].name, "McDonald's fries, large");

  const latte = await estimateFoods("16 oz starbucks caramel latte", offline);
  assertEquals(latte.items[0].calories, 270);
  assertEquals(latte.items[0].confidence, "medium"); // built from latte + syrup values
  assert(summaryLine(vending.items).startsWith("Logged ~370 kcal: Hershey's Cookies 'n' Creme bar"));
});

Deno.test("estimate: unknown food is unresolved with a question, never guessed", async () => {
  const r = await estimateFoods("chicken madeira from cheesecake factory", offline);
  assertEquals(r.items.length, 0);
  assertEquals(r.unresolved.length, 1);
  assert(r.unresolved[0].question.includes("calories"));
});

// ---- Open Food Facts ----

const offBody = {
  products: [
    { product_name: "Chips barbecue", brands: "Lay's", serving_size: "30 g", countries_tags: ["en:france"], nutriments: { "energy-kcal_serving": 151, proteins_serving: 1.9, carbohydrates_serving: 16.2, fat_serving: 8.1, sodium_serving: 0.132 } },
    { product_name: "Kirkland Signature Protein Bar Chocolate Brownie", brands: "Kirkland Signature", serving_size: "1 bar (60 g)", serving_quantity: 60, countries_tags: ["en:united-states"], nutriments: { "energy-kcal_serving": 190, proteins_serving: 21, carbohydrates_serving: 22, fat_serving: 7, fiber_serving: 15, sugars_serving: 1, sodium_serving: 0.2 } },
  ],
};

Deno.test("Open Food Facts: branded item not in the table, best US match, sodium in mg; slow or failed → null", async () => {
  let asked = "";
  const fetcher = (url: string, init?: RequestInit) => {
    asked = url;
    assert(String((init?.headers as Record<string, string>)["User-Agent"]).startsWith("ForgeNutrition"));
    return Promise.resolve(new Response(JSON.stringify(offBody), { status: 200 }));
  };
  const hit = await searchOpenFoodFacts("kirkland protein bar", fetcher);
  assert(asked.includes("search_terms=kirkland+protein+bar"));
  assertEquals(hit?.per.calories, 190);
  assertEquals(hit?.per.sodium_mg, 200);
  const r = await estimateFoods("a kirkland protein bar", { useOpenFoodFacts: true, fetcher });
  assertEquals(r.items[0].source, "open_food_facts");
  assertEquals(r.items[0].calories, 190);
  // Errors and timeouts fall through.
  assertEquals(await searchOpenFoodFacts("kirkland protein bar", () => Promise.reject(new Error("offline"))), null);
  assertEquals(await searchOpenFoodFacts("kirkland protein bar", () => Promise.resolve(new Response("nope", { status: 503 }))), null);
  const slow = (_u: string, init?: RequestInit) => new Promise<Response>((_, reject) => init?.signal?.addEventListener("abort", () => reject(new Error("timeout"))));
  assertEquals(await searchOpenFoodFacts("kirkland protein bar", slow, 20), null);
  // Without a match and without OFF, the generic protein bar row is used (lower confidence).
  const generic = await estimateFoods("a kirkland protein bar", offline);
  assertEquals(generic.items[0].name, "Protein bar");
  assertEquals(generic.items[0].confidence, "medium");
});

Deno.test("app estimate: one batched model guess only for unknown foods, flagged low", async () => {
  let asked: string[] = [];
  const r = await estimateForApp("2 eggs and a slice of grandma's zucchini casserole", offline, (foods) => {
    asked = foods;
    return Promise.resolve([{ calories: 320, protein_g: 9, carbs_g: 30, fat_g: 18 }]);
  });
  assertEquals(asked.length, 1);
  assertEquals(r.items.length, 2);
  const guess = r.items.find((i) => i.source === "ai_estimate")!;
  assertEquals(guess.confidence, "low");
  assertEquals(guess.calories, 320);
  assertEquals(parseGuesses('```json {"items":[{"calories":200},{"calories":null}]}```', 2), [{ calories: 200, protein_g: null, carbs_g: null, fat_g: null }, null]);
});

// ---- log_food ----

function fakeWriter() {
  const written: FoodEntry[][] = [];
  return {
    written,
    writer: (entries: FoodEntry[]) => {
      written.push(entries);
      return Promise.resolve({
        logs: entries.map((e) => ({ id: e.log.id, note: e.log.note, logged_at: e.log.logged_at })),
        metrics: entries.flatMap((e) => e.metrics.map((m, i) => ({ id: `${e.log.id}-m${i}`, name: m.name, value: m.value }))),
      });
    },
  };
}
let n = 0;
const ids = () => `00000000-0000-4000-8000-${String(++n).padStart(12, "0")}`;
const noRpc = () => Promise.resolve({ data: null, error: { message: "should not be called" } });

Deno.test("log_food: estimates, writes one meal log + calories/protein metrics per food, summary and Undo rows", async () => {
  const f = fakeWriter();
  const r = await runLogFood({ text: "a hershey cookies and creme bar and a bag of bbq lays from the vending machine" }, noRpc,
    { foodWriter: f.writer, useOpenFoodFacts: false, newId: ids, now: () => new Date("2026-12-31T15:00:00Z") });
  assertEquals(r.action, "food_logged");
  assertEquals(r.total.calories, 370);
  assert(r.summary.startsWith("Logged ~370 kcal"));
  const [entries] = f.written;
  assertEquals(entries.length, 2);
  const bar = entries[0];
  assertEquals(bar.log.data.meal, true);
  assertEquals(bar.log.data.calories, 220);
  assertEquals(bar.log.data.estimated, true);
  assertEquals(bar.log.data.source, "label");
  assertEquals(bar.metrics.map((m) => [m.name, m.value]), [["calories", 220], ["protein_g", 2]]);
  assert(bar.metrics.every((m) => m.data.meal_id === bar.log.id && m.recorded_at === bar.log.logged_at));
  // Undo removes every row; cards show each food.
  assertEquals(createdRows([{ name: "log_food", result: r }]).length, 2 + 4);
  const cards = changeCards([{ name: "log_food", result: r }]);
  assertEquals(cards.map((c) => c.title), ["Hershey's Cookies 'n' Creme bar · 220 kcal est.", "Lay's Barbecue potato chips · 150 kcal est."]);
});

Deno.test("log_food: a repeated call in the same turn doesn't log twice; unknown food asks instead", async () => {
  const f = fakeWriter();
  const extras = { foodWriter: f.writer, useOpenFoodFacts: false, newId: ids, foodSeen: new Set<string>() };
  await runLogFood({ text: "2 eggs" }, noRpc, extras);
  const again = await runLogFood({ text: "2 eggs" }, noRpc, extras);
  assertEquals(again.action, "already_logged");
  assertEquals(f.written.length, 1);
  const unknown = await runLogFood({ text: "chicken madeira from cheesecake factory" }, noRpc, extras);
  assertEquals(unknown.action, "needs_info");
  assertEquals(f.written.length, 1);
  // The model's own guess is the last resort (low confidence), only when it passes one.
  const guessed = await runLogFood({
    text: "chicken madeira from cheesecake factory",
    items: [{ name: "Cheesecake Factory chicken madeira", estimate: { calories: 1100, protein_g: 70, carbs_g: 40, fat_g: 70 } }],
  }, noRpc, extras);
  assertEquals(guessed.action, "food_logged");
  assertEquals(guessed.items[0].confidence, "low");
  assertEquals(f.written[1][0].log.data.source, "ai_estimate");
});

Deno.test("log_food: model-split items with amounts", async () => {
  const f = fakeWriter();
  const r = await runLogFood({ text: "20oz coke and 3 slices of pepperoni pizza", items: [
    { name: "coke", quantity: 20, unit: "oz" }, { name: "pepperoni pizza", quantity: 3, unit: "slice" },
  ] }, noRpc, { foodWriter: f.writer, useOpenFoodFacts: false, newId: ids });
  assertEquals(r.items.map((i) => i.calories), [233, 939]);
});

Deno.test("log_food through runTool: validated, and errors come back as a failed outcome", async () => {
  const bad = await runTool("log_food", { text: "" }, noRpc);
  assertEquals(bad.ok, false);
  const failing = await runTool("log_food", { text: "2 eggs" }, noRpc, {
    useOpenFoodFacts: false, foodWriter: () => Promise.reject(new Error("offline")),
  });
  assertEquals(failing, { ok: false, error: "offline" });
  assert(TOOL_DEFINITIONS.some((t) => t.name === "log_food"));
});

Deno.test("table writer: finds the Nutrition area (targets first), creates it if missing, all or nothing", async () => {
  assertEquals(pickNutritionArea([{ id: "a", name: "Food", config: { targets: {} } }, { id: "b", name: "Nutrition", config: {} }])?.id, "a");
  assertEquals(pickNutritionArea([{ id: "b", name: " nutrition ", config: {} }])?.id, "b");
  const calls: string[] = [];
  const entry = foodEntry({
    text: "2 eggs", name: "Egg, large", brand: null, servings: 2, serving_label: "1 large egg (50 g)", serving: "2 × 1 large egg (50 g)",
    assumption: null, grams: 100, calories: 144, protein_g: 12.6, carbs_g: 0.8, fat_g: 9.6, fiber_g: 0, sugar_g: 0.4, sodium_mg: 142,
    per_serving: { calories: 72, protein_g: 6.3, carbs_g: 0.4, fat_g: 4.8, fiber_g: 0, sugar_g: 0.2, sodium_mg: 71 },
    source: "usda", source_name: "USDA FoodData Central", confidence: "high", estimated: true,
  }, { id: "L1", loggedAt: "2026-12-31T08:00:00-06:00", via: "chat" });
  const w = tableWriter({
    areas: () => Promise.resolve({ data: [], error: null }),
    createArea: (row) => { calls.push(`area:${row.name}`); return Promise.resolve({ data: { id: "N", name: "Nutrition", config: {} }, error: null }); },
    insert: (t, rows) => {
      calls.push(`${t}:${rows.length}:${rows[0].area_id}`);
      return Promise.resolve(t === "metrics" ? { data: null, error: { message: "boom" } } : { data: rows.map((r) => ({ id: r.id })), error: null });
    },
    remove: (t, ids) => { calls.push(`remove:${t}:${ids.join(",")}`); return Promise.resolve(); },
  });
  let failed = false;
  try { await w([entry]); } catch { failed = true; }
  assert(failed);
  assertEquals(calls, ["area:Nutrition", "logs:1:N", "metrics:2:N", "remove:logs:L1"]);
});

Deno.test("rpc writer: ai_log_food, else the older functions (before the migration)", async () => {
  const entry: FoodEntry = { log: { id: "L1", note: "Banana", logged_at: "2026-12-31T08:00:00Z", data: { meal: true, calories: 105 } },
    metrics: [{ name: "calories", value: 105, unit: "kcal", recorded_at: "2026-12-31T08:00:00Z", data: { meal_id: "L1" } }] };
  const seen: string[] = [];
  const old = rpcWriter((fn, args) => {
    seen.push(fn);
    if (fn === "ai_log_food") return Promise.resolve({ data: null, error: { message: "unknown_function: ai_log_food" } });
    if (fn === "ai_record_metric") return Promise.resolve({ data: { metric: { id: "M1" } }, error: null });
    assertEquals(args.p_note, "Banana · 105 kcal (est.)");
    return Promise.resolve({ data: { log: { id: "X", note: args.p_note, logged_at: args.p_logged_at } }, error: null });
  });
  const out = await old([entry]);
  assertEquals(seen, ["ai_log_food", "ai_record_metric", "ai_log_entry"]);
  assertEquals(out.metrics, [{ id: "M1", name: "calories", value: 105 }]);
  const fresh = rpcWriter(() => Promise.resolve({ data: { logs: [{ id: "L1", note: "Banana", logged_at: "x" }], metrics: [] }, error: null }));
  assertEquals((await fresh([entry])).logs[0].id, "L1");
});

Deno.test("prompt: food goes to log_food, no asking for calories first", () => {
  assert(SYSTEM_PROMPT.includes("ate/drank food → log_food"));
  assert(SYSTEM_PROMPT.includes("Never ask for calories first"));
  assert(SYSTEM_PROMPT.includes("Never invent numbers"));
});
