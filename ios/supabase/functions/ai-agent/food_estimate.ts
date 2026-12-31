// Nutrition estimates for food the user says they ate ("a hershey cookies and creme bar and a bag of bbq lays").
// Pipeline: parse the text into items (name, brand, count, amount, size) → resolve each one:
//   (a) the curated reference table (food_reference.ts: label values / USDA standard servings),
//   (b) Open Food Facts search for branded items the table doesn't have (free, no key, short timeout),
//   (c) a model estimate as the last resort, flagged low confidence.
// → scale to what was said (servings × per-serving values; oz / g / ml / cups converted).
// Every value that comes out is an ESTIMATE from a named source with the serving it assumed. Nothing here is
// invented: a food that no source knows is returned as unresolved with one short question to ask.
import { FOOD_REFERENCE, type FoodRef, type Nutrients } from "./food_reference.ts";

export type { Nutrients } from "./food_reference.ts";
export type Confidence = "high" | "medium" | "low";
export type FoodSource = "label" | "usda" | "open_food_facts" | "ai_estimate";

/** One food as parsed from the user's words. */
export type ParsedFood = {
  /** The words this item came from, cleaned ("a bag of bbq lays"). */
  text: string;
  /** The food's words without amounts or sizes ("bbq lays"). */
  name: string;
  brand: string | null;
  /** How many: 2 eggs → 2; "a" → 1; "half" → 0.5. */
  count: number;
  /** True when the count was a written number ("2", "two"), not "a" / "an" / "one". */
  countExplicit: boolean;
  /** A count unit that came with it ("bag", "slice", "piece"), if any. */
  unit: string | null;
  /** A stated weight or volume ("1.55 oz", "16 oz", "200 g", "1 cup"). */
  amount: { value: number; unit: string } | null;
  /** small / medium / large / tall / grande / venti / king. */
  size: string | null;
};

/** What the model (chat) may pass as its own estimate; used only when no source knows the food. */
export type ModelGuess = { calories: number; protein_g?: number | null; carbs_g?: number | null; fat_g?: number | null };

export type FoodItemEstimate = {
  text: string;
  name: string;
  brand: string | null;
  /** Servings of `serving_label` this item is (1.5 = one and a half servings). */
  servings: number;
  /** The standard serving the values are per ("1 bag (1 oz, 28 g)"). */
  serving_label: string;
  /** What was assumed, in words ("1 bag (1 oz, 28 g); vending bags are usually 1 oz"). */
  serving: string;
  assumption: string | null;
  grams: number | null;
  calories: number;
  protein_g: number | null;
  carbs_g: number | null;
  fat_g: number | null;
  fiber_g: number | null;
  sugar_g: number | null;
  sodium_mg: number | null;
  per_serving: Nutrients;
  source: FoodSource;
  /** "Hershey's label", "USDA FoodData Central", "Open Food Facts", "AI estimate". */
  source_name: string;
  confidence: Confidence;
  estimated: true;
};

export type Unresolved = { text: string; name: string; question: string };
export type EstimateResult = { items: FoodItemEstimate[]; unresolved: Unresolved[]; total: Totals };
export type Totals = { calories: number; protein_g: number; carbs_g: number; fat_g: number };

// ---------------------------------------------------------------- text helpers

const NUMBER_WORDS: Record<string, number> = {
  one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, eleven: 11, twelve: 12,
  dozen: 12, couple: 2, few: 3, half: 0.5, quarter: 0.25,
};
const SYNONYMS: Record<string, string> = {
  bbq: "barbecue", "bar-b-q": "barbecue", creme: "cream", choc: "chocolate", mcds: "mcdonalds", mickeyds: "mcdonalds",
  donuts: "donut", doughnut: "donut", doughnuts: "donut", ff: "fries", chikfila: "chick", chickfila: "chick",
  cocacola: "coke", tostito: "tostitos", oz: "oz", lg: "large", med: "medium", sm: "small", reg: "regular",
};
// Words that say nothing about which food it is (containers, filler, sizes are handled separately).
const STOP = new Set([
  "a", "an", "the", "of", "and", "n", "with", "from", "some", "my", "me", "i", "just", "bag", "bar", "can", "bottle",
  "piece", "pc", "pcs", "regular", "size", "sized", "small", "medium", "large", "vending", "machine", "packet", "pack",
  "box", "order", "serving", "servings", "single", "kid", "kids", "king", "fun", "full", "tall", "grande", "venti",
  "short", "trenta", "little", "whole", ",", ";", "count", "ct", "few", "couple", "half", "for", "at", "had", "ate",
  "eat", "got", "today", "earlier", "snack", "lunch", "dinner", "breakfast", "like", "about", "around", "maybe",
]);
const SIZE_WORDS: Record<string, string> = {
  small: "small", little: "small", kid: "small", kids: "small", junior: "small", medium: "medium", regular: "medium",
  large: "large", king: "king", "king-size": "king", sharing: "king", fun: "fun",
  short: "short", tall: "tall", grande: "grande", venti: "venti", trenta: "trenta",
};
/** Starbucks-style cup sizes in ml (hot venti 20 fl oz). */
export const CUP_ML: Record<string, number> = { short: 236.6, tall: 354.9, grande: 473.2, venti: 591.5, trenta: 916.0 };
const COUNT_UNITS = new Set([
  "piece", "pieces", "pc", "pcs", "count", "ct", "slice", "slices", "bar", "bars", "bag", "bags", "can", "cans",
  "bottle", "bottles", "packet", "packets", "pack", "packs", "scoop", "scoops", "serving", "servings", "bowl", "bowls",
  "plate", "plates", "glass", "glasses", "shot", "shots", "stick", "sticks", "container", "containers", "box", "boxes",
  "order", "orders", "strip", "strips", "link", "links", "patty", "patties", "sandwich", "sandwiches", "roll", "rolls",
]);
// Per unit: grams for weights, ml for volumes.
const WEIGHT_G: Record<string, number> = { g: 1, gram: 1, grams: 1, kg: 1000, oz: 28.3495, ounce: 28.3495, ounces: 28.3495, lb: 453.592, lbs: 453.592, pound: 453.592, pounds: 453.592 };
const VOLUME_ML: Record<string, number> = {
  ml: 1, l: 1000, liter: 1000, litre: 1000, "fl oz": 29.5735, floz: 29.5735, cup: 240, cups: 240,
  tbsp: 15, tablespoon: 15, tablespoons: 15, tsp: 5, teaspoon: 5, teaspoons: 5, pint: 473.2, pints: 473.2,
};

/** Lowercase words: apostrophes dropped (hershey's → hersheys, 'n' → n), & → and, other punctuation → space. */
export function normalizeText(s: string): string {
  return s.toLowerCase()
    .replace(/[’‘`´]/g, "'")
    .replace(/'n'/g, " n ")
    .replace(/'/g, "")
    .replace(/&/g, " and ")
    .replace(/(\d),(\d{3})/g, "$1$2")
    .replace(/(\d)\s*(oz|g|ml|kg|lb|lbs)\b/g, "$1 $2")
    .replace(/\bfl\.?\s*oz\b/g, "floz")
    .replace(/([,;])/g, " $1 ")
    .replace(/[^a-z0-9./%+,;\s-]/g, " ")
    .replace(/-/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}

/** Singular-ish form so "cookies" matches "cookie" and "hersheys" matches "hershey". */
export function stem(w: string): string {
  const s = SYNONYMS[w] ?? w;
  if (s.length > 4 && /(ches|shes|sses|xes)$/.test(s)) return s.slice(0, -2);
  if (s.length > 3 && s.endsWith("s") && !s.endsWith("ss")) return s.slice(0, -1);
  return s;
}

/** The words that identify a food ("hershey cookies and creme bar" → hershey, cookie, cream). */
export function foodTokens(s: string): string[] {
  return normalizeText(s).split(" ").filter((w) => w && !STOP.has(w) && !/^[\d./]+$/.test(w)).map(stem);
}

// "X and Y" / "X with Y" pairs that are one food ("cookies and creme", "mac and cheese", "coffee with cream").
const JOINED_PAIRS: Set<string> = (() => {
  const out = new Set<string>();
  for (const ref of FOOD_REFERENCE) {
    for (const alias of ref.aliases) {
      const w = normalizeText(alias).split(" ");
      for (let i = 1; i < w.length - 1; i++) {
        if (w[i] === "and" || w[i] === "with" || w[i] === "n") out.add(`${stem(w[i - 1])} ${w[i] === "n" ? "and" : w[i]} ${stem(w[i + 1])}`);
      }
    }
  }
  return out;
})();

const BRAND_TOKENS: Set<string> = (() => {
  const out = new Set<string>(["kirkland", "trader", "costco", "walmart", "kroger", "publix", "aldi", "wawa", "sheetz", "quiktrip", "buc", "sonic", "whataburger", "zaxbys", "wingstop", "dominos", "papa", "jimmy", "jersey", "culvers", "dairy", "panera", "qdoba", "moes"]);
  for (const r of FOOD_REFERENCE) if (r.brand) for (const t of foodTokens(r.brand)) out.add(t);
  // Words generic foods use too ("pop", "chip") don't say a brand.
  for (const r of FOOD_REFERENCE) if (!r.brand) for (const a of r.aliases) for (const t of foodTokens(a)) out.delete(t);
  return out;
})();

// ---------------------------------------------------------------- parsing

const FILLER = [
  /^(so |ok |okay |um |uh )+/,
  /\b(i (just )?(ate|had|got|grabbed|drank|snacked on)|just (ate|had)|ate|had|drank|grabbed)\b/g,
  /\bfor (breakfast|lunch|dinner|a snack|snack|dessert)\b/g,
  /\b(as a snack|earlier( today)?|today|this (morning|afternoon|evening)|tonight|just now|a little while ago)\b/g,
  /\b(out of|from) (the |a )?(vending machine|gas station|store|work|office|cafeteria|machine)\b/g,
  /\bvending machine\b/g,
  /\b(please )?(log|track|add) (it|that|this|them)?\b/g,
];

/** "for lunch" → lunch; nothing said → null. */
export function mealSlotFrom(text: string): "breakfast" | "lunch" | "dinner" | "snack" | null {
  const t = normalizeText(text);
  const m = t.match(/\b(breakfast|lunch|dinner|snack|dessert)\b/);
  if (!m) return null;
  return m[1] === "dessert" ? "snack" : m[1] as "breakfast" | "lunch" | "dinner" | "snack";
}

/** Splits free text into foods and reads each one's amount. */
export function parseFoodText(input: string): ParsedFood[] {
  let t = normalizeText(input);
  // "... from mcdonalds" / "at starbucks": the brand applies to every item that has none.
  let sharedBrand: string | null = null;
  const from = t.match(/\b(?:from|at) (?:the )?([a-z0-9 ]+?)\s*$/);
  if (from) {
    const words = from[1].trim().split(" ");
    if (words.some((w) => BRAND_TOKENS.has(stem(w)))) {
      sharedBrand = from[1].trim();
      t = t.slice(0, from.index).trim();
    }
  }
  for (const f of FILLER) t = t.replace(f, " ");
  t = t.replace(/\s+/g, " ").trim();

  // Join protected pairs, then split on the remaining separators.
  const words = t.split(" ");
  const joined: string[] = [];
  for (let i = 0; i < words.length; i++) {
    const w = words[i];
    if ((w === "and" || w === "with" || w === "n") && joined.length && i + 1 < words.length) {
      const key = `${stem(joined[joined.length - 1])} ${w === "n" ? "and" : w} ${stem(words[i + 1])}`;
      if (JOINED_PAIRS.has(key)) {
        joined.push(w === "n" ? "_n_" : w === "and" ? "_and_" : "_with_");
        continue;
      }
    }
    joined.push(w);
  }
  const segments = joined.join(" ")
    .split(/\s*(?:,|;|\+|\band then\b|\band also\b|\balso\b|\bplus\b|\band\b|\bwith\b|\bthen\b)\s*/)
    .map((s) => s.replace(/_and_/g, "and").replace(/_with_/g, "with").replace(/_n_/g, "n").trim())
    .filter((s) => s && foodTokens(s).length > 0);

  return segments.map((s) => parseSegment(s, sharedBrand));
}

function parseSegment(seg: string, sharedBrand: string | null): ParsedFood {
  let words = seg.split(" ").filter(Boolean);
  let count = 1;
  let countExplicit = false;
  let unit: string | null = null;
  let amount: ParsedFood["amount"] = null;
  let size: string | null = null;

  const num = (w: string): number | null => {
    if (/^\d+(\.\d+)?$/.test(w)) return Number(w);
    const frac = w.match(/^(\d+)\/(\d+)$/);
    if (frac && Number(frac[2]) > 0) return Number(frac[1]) / Number(frac[2]);
    return NUMBER_WORDS[w] ?? null;
  };

  // A weight / volume anywhere: "1.55 oz", "16 floz", "200 g", "2 cups", "1/2 cup".
  for (let i = 0; i < words.length - 1; i++) {
    const v = num(words[i]);
    const u = words[i + 1];
    if (v === null || !(u in WEIGHT_G || u in VOLUME_ML)) continue;
    // "2 cups of rice" is an amount; "cup noodles" isn't (no number).
    amount = { value: v, unit: u === "floz" ? "fl oz" : u };
    words.splice(i, 2);
    if (words[i] === "of") words.splice(i, 1);
    break;
  }
  // Leading count: "2", "two", "a", "an", "half a", "a couple of", "10 piece".
  const lead: string[] = [];
  while (words.length) {
    const w = words[0];
    if (w === "a" || w === "an" || w === "one") {
      words.shift();
      if (!lead.length) lead.push("1");
      continue;
    }
    const v = num(w);
    if (v !== null) {
      words.shift();
      if (w === "half") { count = (lead.length ? count : 1) * 0.5; lead.push(w); continue; }
      count = v;
      countExplicit = true;
      lead.push(w);
      continue;
    }
    if (w === "of" && lead.length) { words.shift(); continue; }
    break;
  }
  // A count unit right after the count ("bag of", "slices of", "10 piece").
  if (words.length && COUNT_UNITS.has(words[0])) {
    unit = words.shift()!.replace(/(es|s)$/, "").replace(/^pc$/, "piece").replace(/^ct$/, "count");
    if (words[0] === "of") words.shift();
  }
  // Size words anywhere.
  const kept: string[] = [];
  for (let i = 0; i < words.length; i++) {
    const w = words[i];
    if (w === "king" && words[i + 1] === "size") { size = "king"; i++; continue; }
    if (SIZE_WORDS[w] && !(w === "regular" && unit)) { size = SIZE_WORDS[w]; continue; }
    if ((w === "size" || w === "sized") && size) continue;
    kept.push(w);
  }
  words = kept;
  // A trailing container word ("cookies and creme bar", "a can of coke" was already read above).
  if (!unit && words.length > 1 && COUNT_UNITS.has(words[words.length - 1])) {
    unit = words.pop()!.replace(/(es|s)$/, "");
  }
  const name = words.join(" ").trim();
  const brandWords = name.split(" ").filter((w) => BRAND_TOKENS.has(stem(w)));
  return {
    text: seg,
    name: sharedBrand && !brandWords.length ? `${sharedBrand} ${name}` : name,
    brand: brandWords.length ? brandWords.join(" ") : sharedBrand,
    count: count > 0 && Number.isFinite(count) ? count : 1,
    countExplicit,
    unit,
    amount,
    size,
  };
}

// ---------------------------------------------------------------- reference lookup

export type RefMatch = { ref: FoodRef; score: number; coverage: number; brandMismatch: boolean };

/** The best reference row for these words, or null. Every word of the alias must be in the query. */
export function lookupReference(name: string, size: string | null = null): RefMatch | null {
  const q = new Set(foodTokens(name));
  if (!q.size) return null;
  const queryBrand = [...q].some((t) => BRAND_TOKENS.has(t));
  let best: { ref: FoodRef; aliasLen: number; extra: number } | null = null;
  for (const ref of FOOD_REFERENCE) {
    for (const alias of ref.aliases) {
      const a = [...new Set(foodTokens(alias))];
      if (!a.length || !a.every((t) => q.has(t))) continue;
      const extra = q.size - a.length;
      const better = !best || a.length > best.aliasLen || (a.length === best.aliasLen && extra < best.extra);
      if (better) best = { ref, aliasLen: a.length, extra };
    }
  }
  if (!best) return null;
  // The same alias can have size rows (small / medium / large): pick the one said, else the default.
  const variants = FOOD_REFERENCE.filter((r) => r.aliases.join("|") === best!.ref.aliases.join("|"));
  let ref = best.ref;
  if (variants.length > 1) {
    const wanted = size === "king" ? "large" : size;
    ref = variants.find((r) => r.size === wanted) ?? variants.find((r) => r.isDefaultSize) ?? variants[0];
  }
  const coverage = best.aliasLen / q.size;
  return { ref, score: best.aliasLen * 10 - best.extra, coverage, brandMismatch: queryBrand && !ref.brand };
}

// ---------------------------------------------------------------- scaling

const r1 = (v: number) => Math.round(v * 10) / 10;
const r0 = (v: number) => Math.round(v);
/** A package said by weight within 8% of the label size is that package ("1.55 oz bar" = one 43 g bar). */
const SNAP = 0.08;
const PACK_SIZES = new Set([4, 6, 8, 10, 12, 20, 30, 40, 50]);

export type Serving = { servings: number; grams: number | null; said: string | null; assumed: string | null; sizeNote: string | null };

/** How many standard servings of `ref` the parsed amount is, and what was assumed. */
export function servingsFor(per: { grams: number | null; ml: number | null; count: number | null; byPiece: boolean; serving: string; size?: string | null },
  p: Pick<ParsedFood, "count" | "countExplicit" | "unit" | "amount" | "size">): Serving {
  const multiple = p.count > 0 ? p.count : 1;
  let servings = multiple;
  let said: string | null = null;
  let assumed: string | null = null;
  let sizeNote: string | null = null;

  if (p.amount) {
    const u = p.amount.unit;
    const liquid = per.ml !== null;
    if (u in WEIGHT_G && !(u === "oz" && liquid)) {
      const g = p.amount.value * WEIGHT_G[u];
      if (per.grams) {
        let s = g / per.grams;
        const nearest = Math.round(s);
        if (nearest >= 1 && Math.abs(s - nearest) / nearest <= SNAP) s = nearest;
        servings = s * (p.countExplicit ? multiple : 1);
      } else if (per.ml) {
        servings = (g / per.ml) * (p.countExplicit ? multiple : 1);
      }
      said = `${fmt(p.amount.value)} ${u}`;
    } else {
      const ml = p.amount.value * (u === "oz" ? VOLUME_ML["fl oz"] : VOLUME_ML[u] ?? 1);
      // The serving's own volume ("1 cup", "2 tbsp", "1 tsp"), else ml ≈ g for foods without a density.
      const base = per.ml ?? labelVolumeMl(per.serving) ?? per.grams;
      if (base) {
        let s = ml / base;
        const nearest = Math.round(s);
        if (nearest >= 1 && Math.abs(s - nearest) / nearest <= 0.04) s = nearest;
        servings = s * (p.countExplicit ? multiple : 1);
      }
      said = `${fmt(p.amount.value)} ${u === "oz" ? "fl oz" : u}`;
    }
  } else if (p.size && CUP_ML[p.size] && per.ml) {
    servings = (CUP_ML[p.size] / per.ml) * multiple;
    said = `${p.size} (${fmt(r0(CUP_ML[p.size] / 29.5735))} fl oz)`;
  } else if (per.count && per.count > 1) {
    const unitIsPiece = p.unit === "piece" || p.unit === "count" || p.unit === "slice" || p.unit === "stick";
    if (unitIsPiece) servings = multiple / per.count;
    else if (p.countExplicit && !p.unit && (per.byPiece || PACK_SIZES.has(multiple) || multiple === per.count)) servings = multiple / per.count;
    else if (!p.countExplicit && !p.unit && per.byPiece) servings = multiple / per.count;
    else servings = multiple;
    if (unitIsPiece || (servings !== multiple)) said = `${fmt(multiple)} ${multiple === 1 ? "piece" : "pieces"}`;
  } else {
    servings = multiple;
  }

  if (p.size && !said && !CUP_ML[p.size] && !per.size) sizeNote = `no ${p.size} size in the reference; used the standard serving`;
  if (!p.amount && !(p.size && CUP_ML[p.size]) && !(said)) assumed = `${servings === 1 ? "" : `${fmt(r1(servings))} × `}${per.serving}`;
  const grams = per.grams ? r0(per.grams * servings) : null;
  return { servings: Math.max(0.01, r1Precise(servings)), grams, said, assumed, sizeNote };
}

/** The volume a serving label states ("1 cup (158 g)" → 240, "2 tbsp (32 g)" → 30, "1 pat (1 tsp, 5 g)" → 5). */
export function labelVolumeMl(label: string): number | null {
  const m = label.toLowerCase().match(/(\d+(?:\.\d+)?|\d+\/\d+)\s*(cups?|tbsp|tsp|fl oz)\b/);
  if (!m) return null;
  const [a, b] = m[1].split("/");
  const v = b ? Number(a) / Number(b) : Number(a);
  const unit = m[2].startsWith("cup") ? "cup" : m[2];
  return v > 0 ? v * VOLUME_ML[unit] : null;
}

const r1Precise = (v: number) => Math.round(v * 1000) / 1000;
function fmt(v: number): string {
  return Number.isInteger(v) ? String(v) : String(Math.round(v * 100) / 100);
}

/** Per-serving values × servings, rounded the way labels are (kcal and mg whole, grams to 0.1). */
export function scale(per: Nutrients, servings: number): Nutrients {
  return {
    calories: r0(per.calories * servings),
    protein_g: r1(per.protein_g * servings),
    carbs_g: r1(per.carbs_g * servings),
    fat_g: r1(per.fat_g * servings),
    fiber_g: r1(per.fiber_g * servings),
    sugar_g: r1(per.sugar_g * servings),
    sodium_mg: r0(per.sodium_mg * servings),
  };
}

export function totals(items: Pick<FoodItemEstimate, "calories" | "protein_g" | "carbs_g" | "fat_g">[]): Totals {
  const sum = (k: "calories" | "protein_g" | "carbs_g" | "fat_g") => items.reduce((a, i) => a + (i[k] ?? 0), 0);
  return { calories: r0(sum("calories")), protein_g: r1(sum("protein_g")), carbs_g: r1(sum("carbs_g")), fat_g: r1(sum("fat_g")) };
}

// ---------------------------------------------------------------- Open Food Facts

export type Fetch = (url: string, init?: RequestInit) => Promise<Response>;
export const OFF_TIMEOUT_MS = 3500;
const OFF_UA = "ForgeNutrition/1.0 (personal food log)";

type OffProduct = {
  product_name?: string; brands?: string; serving_size?: string; serving_quantity?: number | string;
  product_quantity?: number | string; product_quantity_unit?: string; countries_tags?: string[];
  nutriments?: Record<string, number | string | undefined>;
};

export type OffHit = { name: string; brand: string | null; serving: string; grams: number | null; per: Nutrients };

/** Open Food Facts search: the best matching product with per-serving (or per-package) values, or null. */
export async function searchOpenFoodFacts(query: string, fetcher: Fetch = fetch, timeoutMs = OFF_TIMEOUT_MS): Promise<OffHit | null> {
  const q = foodTokens(query);
  if (!q.length) return null;
  const url = "https://world.openfoodfacts.org/cgi/search.pl?" + new URLSearchParams({
    search_terms: query, search_simple: "1", action: "process", json: "1", page_size: "10",
    fields: "product_name,brands,serving_size,serving_quantity,product_quantity,product_quantity_unit,countries_tags,nutriments",
  });
  let products: OffProduct[];
  try {
    const res = await fetcher(url, { headers: { "User-Agent": OFF_UA, Accept: "application/json" }, signal: AbortSignal.timeout(timeoutMs) });
    if (!res.ok) return null;
    const body = await res.json() as { products?: OffProduct[] };
    products = Array.isArray(body?.products) ? body.products : [];
  } catch {
    return null; // offline, slow, or not JSON: fall through to the next source
  }
  let best: { hit: OffHit; score: number } | null = null;
  for (const p of products) {
    const hit = offValues(p);
    if (!hit) continue;
    const have = new Set(foodTokens(`${p.product_name ?? ""} ${p.brands ?? ""}`));
    const matched = q.filter((t) => have.has(t)).length / q.length;
    if (matched < 0.6) continue;
    const score = matched * 10 + ((p.countries_tags ?? []).includes("en:united-states") ? 2 : 0) + (hit.serving.startsWith("per 100") ? 0 : 1);
    if (!best || score > best.score) best = { hit, score };
  }
  return best?.hit ?? null;
}

const n = (v: unknown): number | null => {
  const x = typeof v === "string" ? Number(v) : v;
  return typeof x === "number" && Number.isFinite(x) && x >= 0 ? x : null;
};

function offValues(p: OffProduct): OffHit | null {
  const m = p.nutriments ?? {};
  const name = (p.product_name ?? "").trim();
  if (!name) return null;
  const servingG = n(p.serving_quantity);
  const pkgG = (p.product_quantity_unit ?? "g") === "g" ? n(p.product_quantity) : null;
  const pick = (key: string, factor: number | null): number | null => {
    const s = n(m[`${key}_serving`]);
    if (factor === null && s !== null) return s;
    const h = n(m[`${key}_100g`]);
    return h !== null && factor !== null ? h * factor : s;
  };
  let factor: number | null = null; // null = per serving fields
  let serving = (p.serving_size ?? "").trim();
  if (n(m["energy-kcal_serving"]) === null) {
    if (n(m["energy-kcal_100g"]) === null) return null;
    const g = servingG ?? (pkgG !== null && pkgG <= 250 ? pkgG : null);
    if (g === null) return null;
    factor = g / 100;
    serving = servingG ? (serving || `${fmt(g)} g`) : `1 package (${fmt(g)} g)`;
  }
  const kcal = pick("energy-kcal", factor);
  if (kcal === null || kcal <= 0 || kcal > 3000) return null;
  const sodiumG = pick("sodium", factor);
  return {
    name,
    brand: (p.brands ?? "").split(",")[0]?.trim() || null,
    serving: serving || "1 serving",
    grams: factor !== null ? r0(factor * 100) : servingG,
    per: {
      calories: r0(kcal), protein_g: r1(pick("proteins", factor) ?? 0), carbs_g: r1(pick("carbohydrates", factor) ?? 0),
      fat_g: r1(pick("fat", factor) ?? 0), fiber_g: r1(pick("fiber", factor) ?? 0), sugar_g: r1(pick("sugars", factor) ?? 0),
      sodium_mg: r0((sodiumG ?? 0) * 1000),
    },
  };
}

// ---------------------------------------------------------------- resolve

export type ResolveDeps = {
  fetcher?: Fetch;
  /** Off by default in tests; on in the app. */
  useOpenFoodFacts?: boolean;
  /** Last resort for items no source knows (chat: the model's own guess; app: one model call). */
  modelGuess?: (item: ParsedFood) => Promise<ModelGuess | null> | ModelGuess | null;
};

const sourceName = (ref: FoodRef) => ref.source === "label" ? `${ref.brand} ${ref.derived ? "menu values" : "label"}` : "USDA FoodData Central";
const VENDING = /vending|machine/;

function fromRef(p: ParsedFood, ref: FoodRef, original: string, lowered: boolean): FoodItemEstimate {
  const s = servingsFor(ref, p);
  const v = scale(ref.per, s.servings);
  const notes: string[] = [];
  if (s.assumed) notes.push(`assumed ${s.assumed}`);
  if (s.sizeNote) notes.push(s.sizeNote);
  if (VENDING.test(original) && /\b1 oz\b/.test(ref.serving)) notes.push("vending bags are usually 1 oz");
  if (ref.derived) notes.push("built from the menu's parts");
  if (lowered) notes.push("closest generic match");
  const confidence: Confidence = lowered ? "medium" : (s.assumed && ref.size ? "medium" : ref.confidence);
  return {
    text: p.text, name: ref.name, brand: ref.brand, servings: s.servings, serving_label: ref.serving,
    serving: s.said ? `${s.said}${s.servings !== 1 ? ` (${fmt(Math.round(s.servings * 100) / 100)} × ${ref.serving})` : ` (${ref.serving})`}` : `${s.servings === 1 ? "" : `${fmt(Math.round(s.servings * 100) / 100)} × `}${ref.serving}`,
    assumption: notes.length ? notes.join("; ") : null,
    grams: s.grams, ...v, per_serving: ref.per, source: ref.source, source_name: sourceName(ref), confidence, estimated: true,
  };
}

function fromOff(p: ParsedFood, hit: OffHit): FoodItemEstimate {
  const s = servingsFor({ grams: hit.grams, ml: null, count: null, byPiece: false, serving: hit.serving }, p);
  const v = scale(hit.per, s.servings);
  return {
    text: p.text, name: hit.brand && !hit.name.toLowerCase().includes(hit.brand.toLowerCase()) ? `${hit.brand} ${hit.name}` : hit.name,
    brand: hit.brand, servings: s.servings, serving_label: hit.serving,
    serving: s.said ? `${s.said} (${hit.serving})` : `${s.servings === 1 ? "" : `${fmt(s.servings)} × `}${hit.serving}`,
    assumption: s.assumed ? `assumed ${s.assumed}` : null, grams: s.grams, ...v, per_serving: hit.per,
    source: "open_food_facts", source_name: "Open Food Facts", confidence: "medium", estimated: true,
  };
}

function fromGuess(p: ParsedFood, g: ModelGuess): FoodItemEstimate | null {
  const ok = (v: unknown, max: number) => typeof v === "number" && Number.isFinite(v) && v >= 0 && v <= max ? v : null;
  const kcal = ok(g.calories, 5000);
  if (kcal === null || kcal <= 0) return null;
  const per: Nutrients = {
    calories: r0(kcal), protein_g: r1(ok(g.protein_g, 400) ?? 0), carbs_g: r1(ok(g.carbs_g, 1000) ?? 0), fat_g: r1(ok(g.fat_g, 500) ?? 0),
    fiber_g: 0, sugar_g: 0, sodium_mg: 0,
  };
  return {
    text: p.text, name: titleCase(p.name), brand: p.brand, servings: 1, serving_label: "as described",
    serving: p.amount ? `${fmt(p.amount.value)} ${p.amount.unit}` : (p.count !== 1 ? `${fmt(p.count)} × as described` : "as described"),
    assumption: "no label or database match; a rough AI estimate", grams: null,
    calories: per.calories, protein_g: ok(g.protein_g, 400) === null ? null : per.protein_g,
    carbs_g: ok(g.carbs_g, 1000) === null ? null : per.carbs_g, fat_g: ok(g.fat_g, 500) === null ? null : per.fat_g,
    fiber_g: null, sugar_g: null, sodium_mg: null, per_serving: per,
    source: "ai_estimate", source_name: "AI estimate", confidence: "low", estimated: true,
  };
}

const titleCase = (s: string) => s.replace(/\b[a-z]/g, (c) => c.toUpperCase());

/** One parsed food → an estimate, or null when nothing knows it. */
export async function resolveFood(p: ParsedFood, deps: ResolveDeps = {}, original = p.text): Promise<FoodItemEstimate | null> {
  const match = lookupReference(p.name, p.size);
  const good = match && match.coverage >= 0.5 && !match.brandMismatch;
  if (match && good) return fromRef(p, match.ref, original, false);
  // Branded or unusual: ask Open Food Facts before settling for a generic row.
  if (deps.useOpenFoodFacts) {
    const hit = await searchOpenFoodFacts([p.brand, p.name].filter(Boolean).join(" ").replace(/\s+/g, " "), deps.fetcher ?? fetch);
    if (hit) return fromOff(p, hit);
  }
  if (match && match.coverage >= 0.34) return fromRef(p, match.ref, original, true);
  if (deps.modelGuess) {
    const g = await deps.modelGuess(p);
    if (g) return fromGuess(p, g);
  }
  return null;
}

/** The whole pipeline for free text (or items the caller already split). */
export async function estimateFoods(text: string, deps: ResolveDeps = {}, parsed?: ParsedFood[]): Promise<EstimateResult> {
  const foods = parsed && parsed.length ? parsed : parseFoodText(text);
  const out = await Promise.all(foods.map((p) => resolveFood(p, deps, text)));
  const items: FoodItemEstimate[] = [];
  const unresolved: Unresolved[] = [];
  out.forEach((e, i) => {
    if (e) items.push(e);
    else unresolved.push({ text: foods[i].text, name: foods[i].name, question: `What was the ${foods[i].name || "food"} (brand or size), or its calories from the label?` });
  });
  return { items, unresolved, total: totals(items) };
}

/** "Logged ~370 kcal: Hershey's Cookies 'n' Creme bar 1 bar (1.55 oz, 43 g) 220 · Lay's Barbecue 1 bag (1 oz, 28 g) 150 (label values)." */
export function summaryLine(items: FoodItemEstimate[], verb = "Logged"): string {
  if (!items.length) return "";
  const parts = items.map((i) => `${i.name} ${i.serving} ${i.calories}`);
  const kinds = new Set(items.map((i) => i.source));
  const src = kinds.size === 1
    ? ({ label: "label values", usda: "USDA values", open_food_facts: "Open Food Facts", ai_estimate: "rough AI estimate" } as const)[items[0].source]
    : "label / USDA estimates";
  return `${verb} ~${totals(items).calories} kcal: ${parts.join(" · ")} (${src}). Tap to adjust.`;
}

// ---------------------------------------------------------------- model fallback (app endpoint)

/** The instruction for a last-resort model estimate (app composer only; the chat model passes its own guess). */
export const GUESS_PROMPT = `Estimate typical nutrition for each food the user ate, for the amount described (US portions). Reply with ONE JSON object only: {"items":[{"name":"...","calories":0,"protein_g":0,"carbs_g":0,"fat_g":0}]}. Use null for a food you can't estimate at all. No prose.`;

/** Parses the model's JSON reply into guesses by position. */
export function parseGuesses(reply: string, count: number): (ModelGuess | null)[] {
  const start = reply.indexOf("{"), end = reply.lastIndexOf("}");
  const out: (ModelGuess | null)[] = Array(count).fill(null);
  if (start < 0 || end <= start) return out;
  try {
    const items = (JSON.parse(reply.slice(start, end + 1)) as { items?: unknown[] }).items;
    if (!Array.isArray(items)) return out;
    for (let i = 0; i < Math.min(count, items.length); i++) {
      const it = items[i] as Record<string, unknown> | null;
      if (it && typeof it.calories === "number" && it.calories > 0) {
        out[i] = { calories: it.calories, protein_g: it.protein_g as number ?? null, carbs_g: it.carbs_g as number ?? null, fat_g: it.fat_g as number ?? null };
      }
    }
  } catch { /* unusable: no guesses */ }
  return out;
}

/** The app's "Log food" composer (mode food_estimate): estimates only, nothing is written. Foods no source knows get
 *  one batched model guess (low confidence, "AI estimate"); still-unknown ones come back with a question. */
export async function estimateForApp(
  text: string,
  deps: Omit<ResolveDeps, "modelGuess">,
  guessAll?: (foods: string[]) => Promise<(ModelGuess | null)[]>,
): Promise<EstimateResult & { meal: ReturnType<typeof mealSlotFrom> }> {
  const foods = parseFoodText(text);
  const first = await Promise.all(foods.map((p) => resolveFood(p, deps, text)));
  const missing = foods.filter((_, i) => !first[i]);
  let guesses: (ModelGuess | null)[] = [];
  if (missing.length && guessAll) {
    try {
      guesses = await guessAll(missing.map((p) => p.text));
    } catch {
      guesses = [];
    }
  }
  const items: FoodItemEstimate[] = [];
  const unresolved: Unresolved[] = [];
  let k = 0;
  foods.forEach((p, i) => {
    const hit = first[i] ?? (() => {
      const g = guesses[k++] ?? null;
      return g ? fromGuess(p, g) : null;
    })();
    if (hit) items.push(hit);
    else unresolved.push({ text: p.text, name: p.name, question: `What was the ${p.name || "food"} (brand or size), or its calories from the label?` });
  });
  return { items, unresolved, total: totals(items), meal: mealSlotFrom(text) };
}
