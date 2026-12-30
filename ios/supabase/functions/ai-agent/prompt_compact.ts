// Token savings for every model call (AI round 5). Pure, so the tests can measure it.
//
// Tool schemas: zod still validates every argument with the full rules (tools.ts), so the JSON Schema the model reads
// can drop what only repeats those limits: `additionalProperties: false`, string length limits, very large maximums,
// and `anyOf [X, null]` written as `type: [X, "null"]`. The date-time and area descriptions that every tool repeats
// are said once in the system prompt instead ("Conventions"), and so is "Nothing changes until Confirm". Tool names, descriptions, enums, required keys and
// small numeric ranges (RPE 6-10, weekly target 1-14) stay exactly as they are.
//
// Tool results: nulls and empty strings are dropped (a missing field reads as unknown, which is what null meant),
// and very large results are cut (see agent.ts clipResult).
//
// History: each earlier message is clipped to MAX_HISTORY_MESSAGE_CHARS. The clip depends only on the message
// itself, never on its position, so the prompt-cache prefix of earlier turns stays byte-stable.

type Json = unknown;
type ToolDef = { name: string; description: string; input_schema: { type: "object"; [k: string]: unknown } };

/** Descriptions the system prompt's "Conventions" line already states. */
export const STOCK_DESCRIPTIONS: ReadonlySet<string> = new Set([
  "ISO 8601 with timezone offset, e.g. 2026-10-27T09:00:00+01:00",
  "Area name (case-insensitive) or id",
]);

const DROP_KEYS = new Set(["additionalProperties", "maxLength", "minLength", "maxItems"]);
/** A maximum at or above this is a sanity limit (zod keeps it), not something the model needs to plan around. */
const BIG_MAX = 1000;

function isPlainNullable(v: Json): v is { anyOf: [Record<string, unknown>, { type: "null" }] } {
  if (!v || typeof v !== "object" || !Array.isArray((v as { anyOf?: unknown }).anyOf)) return false;
  const a = (v as { anyOf: unknown[] }).anyOf;
  if (a.length !== 2) return false;
  const [x, n] = a as Record<string, unknown>[];
  return !!n && n.type === "null" && Object.keys(n).length === 1 && !!x && typeof x.type === "string";
}

/** The schema with the redundant parts removed (see the file comment). Never changes names, enums or required. */
export function compactSchema(v: Json, inProperties = false): Json {
  if (Array.isArray(v)) return v.map((x) => compactSchema(x));
  if (!v || typeof v !== "object") return v;
  const src = v as Record<string, unknown>;
  // Under "properties" every key is a field name, never a schema keyword: keep them all.
  if (inProperties) return Object.fromEntries(Object.entries(src).map(([k, x]) => [k, compactSchema(x)]));
  let o: Record<string, unknown> = src;
  if (isPlainNullable(o)) {
    const { anyOf, ...rest } = o as { anyOf: [Record<string, unknown>, unknown] } & Record<string, unknown>;
    const inner = anyOf[0];
    o = { ...rest, ...inner, type: [inner.type, "null"] };
  }
  const out: Record<string, unknown> = {};
  for (const [k, x] of Object.entries(o)) {
    if (DROP_KEYS.has(k)) continue;
    if (k === "maximum" && typeof x === "number" && x >= BIG_MAX) continue;
    if (k === "description" && typeof x === "string" && STOCK_DESCRIPTIONS.has(x)) continue;
    out[k] = compactSchema(x, k === "properties");
  }
  return out;
}

/**
 * "Nothing changes until the user taps Confirm." is in ~20 proposal tools; the system prompt says it once for all of
 * them (Hevy, Calendar, Lawn Bros, packages), so the tool lists drop the repeat. Every other word stays.
 */
export const CONFIRM_SENTENCE = /\s*Nothing (?:changes|is (?:saved|added|deleted))(?: on the phone)? until (?:the user taps )?Confirm(?: on the phone)?\./g;
export function compactDescription(s: string): string {
  return s.replace(CONFIRM_SENTENCE, "").replace(/\s+/g, " ").trim();
}

const cache = new WeakMap<readonly ToolDef[], ToolDef[]>();
/** The tool list as the model reads it. Memoized per list, so every request sends the same bytes (prompt cache). */
export function compactTools<T extends ToolDef>(defs: readonly T[]): T[] {
  const hit = cache.get(defs);
  if (hit) return hit as T[];
  const out = defs.map((d) => ({ ...d, description: compactDescription(d.description),
    input_schema: compactSchema(d.input_schema) as T["input_schema"] }));
  cache.set(defs, out);
  return out;
}

/** A tool result without nulls, empty strings, or objects and arrays left empty by that. Arrays keep their order. */
export function dropEmpty(v: Json): Json {
  if (Array.isArray(v)) return v.map(dropEmpty).filter((x) => x !== undefined);
  if (v && typeof v === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, x] of Object.entries(v as Record<string, unknown>)) {
      const c = dropEmpty(x);
      if (c === undefined) continue;
      out[k] = c;
    }
    return out;
  }
  if (v === null || v === "") return undefined;
  return v;
}

/** Earlier messages longer than this are clipped (the newest reply rarely is; a pasted email or a long list is). */
export const MAX_HISTORY_MESSAGE_CHARS = 1500;

export function clipHistoryText(s: string): string {
  if (s.length <= MAX_HISTORY_MESSAGE_CHARS) return s;
  return `${s.slice(0, MAX_HISTORY_MESSAGE_CHARS).trimEnd()}… [earlier message shortened]`;
}

/** Clips every text message of the history (role order and count unchanged). */
export function clipHistory<M extends { role: string; content?: unknown }>(history: M[]): M[] {
  return history.map((m) => (typeof m.content === "string" ? { ...m, content: clipHistoryText(m.content) } as M : m));
}
