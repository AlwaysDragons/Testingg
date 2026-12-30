// AI round 5: the system prompt and the tool list the model reads got smaller without losing a tool or a rule.
// Before (round 4): system prompt 14,484 chars, tool list 63,088 chars (JSON) = 77,572 chars (~19.4k tokens).
import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import { runAgent, SYSTEM_PROMPT } from "./agent.ts";
import { TOOL_DEFINITIONS } from "./tools.ts";
import { clipHistory, compactDescription, compactSchema, compactTools, dropEmpty, MAX_HISTORY_MESSAGE_CHARS } from "./prompt_compact.ts";

const BEFORE = { system: 14_484, tools: 63_088 };

Deno.test("size: system prompt + compacted tool list are well under the round 4 sizes", () => {
  const tools = JSON.stringify(compactTools(TOOL_DEFINITIONS)).length;
  console.log(`system ${BEFORE.system} -> ${SYSTEM_PROMPT.length}, tools ${BEFORE.tools} -> ${tools}`);
  assert(SYSTEM_PROMPT.length < BEFORE.system * 0.9, `system prompt ${SYSTEM_PROMPT.length}`);
  assert(tools < BEFORE.tools * 0.85, `tools ${tools}`);
  assert(SYSTEM_PROMPT.length + tools < (BEFORE.system + BEFORE.tools) * 0.85);
});

Deno.test("compaction keeps every tool, name, enum, required key and small range", () => {
  const c = compactTools(TOOL_DEFINITIONS);
  assertEquals(c.map((t) => t.name), TOOL_DEFINITIONS.map((t) => t.name));
  const keys = (v: unknown, out: string[] = []): string[] => {
    if (Array.isArray(v)) v.forEach((x) => keys(x, out));
    else if (v && typeof v === "object") {
      for (const [k, x] of Object.entries(v)) {
        if (k === "properties") out.push(...Object.keys(x as object));
        if (k === "enum" || k === "required") out.push(JSON.stringify(x));
        keys(x, out);
      }
    }
    return out;
  };
  for (let i = 0; i < c.length; i++) {
    assertEquals(keys(c[i].input_schema).sort(), keys(TOOL_DEFINITIONS[i].input_schema).sort(), c[i].name);
    assert(c[i].description.length > 10, c[i].name);
  }
  const rpe = JSON.stringify(c.find((t) => t.name === "hevy_update_workout")!.input_schema);
  assert(rpe.includes('"minimum":6,"maximum":10'), "RPE range kept");
  assert(!rpe.includes("additionalProperties") && !rpe.includes("maxLength") && !rpe.includes("anyOf"));
  // Memoized: the same bytes every request (prompt cache).
  assert(compactTools(TOOL_DEFINITIONS) === c);
});

Deno.test("compactSchema: nullable unions, stock descriptions, big limits; field names are never touched", () => {
  assertEquals(compactSchema({ anyOf: [{ type: "string", maxLength: 9 }, { type: "null" }], description: "x" }),
    { description: "x", type: ["string", "null"] });
  assertEquals(compactSchema({ type: "string", format: "date-time", description: "ISO 8601 with timezone offset, e.g. 2026-10-27T09:00:00+01:00" }),
    { type: "string", format: "date-time" });
  assertEquals(compactSchema({ type: "number", minimum: 0, maximum: 100_000 }), { type: "number", minimum: 0 });
  assertEquals(compactSchema({ type: "object", properties: { maxLength: { type: "string" }, description: { type: "string" } } }),
    { type: "object", properties: { maxLength: { type: "string" }, description: { type: "string" } } });
  assertEquals(compactDescription("Propose X. Nothing changes until the user taps Confirm on the phone. Use ids."), "Propose X. Use ids.");
  assertEquals(compactDescription("Delete it. Nothing is deleted until Confirm."), "Delete it.");
});

Deno.test("rules survive the shorter prompt", () => {
  for (const phrase of ["Never invent numbers", "Tap Confirm to apply.", "Deletes only on a clear request", "Never send texts",
    "never say a sent email can be undone", "Forge", "Conventions", "**bold**", "More than 2 items → bullets", "Apply edits without asking"]) {
    assert(SYSTEM_PROMPT.includes(phrase), phrase);
  }
});

Deno.test("tool results: nulls and empty strings dropped, order kept; history clipped per message", async () => {
  assertEquals(dropEmpty({ a: null, b: "", c: 0, d: [1, null, { e: null, f: false }], g: {} }), { c: 0, d: [1, { f: false }], g: {} });
  const long = "x".repeat(MAX_HISTORY_MESSAGE_CHARS + 50);
  const h = clipHistory([{ role: "user", content: long }, { role: "assistant", content: "ok" }]);
  assertEquals(h.length, 2);
  assert((h[0].content as string).length < long.length && (h[0].content as string).endsWith("[earlier message shortened]"));
  assertEquals(h[1].content, "ok");
  // Stable: clipping the same message again gives the same bytes.
  assertEquals(clipHistory([{ role: "user", content: long }])[0].content, h[0].content);

  // The model sees the compact tools and the compact result.
  // deno-lint-ignore no-explicit-any
  const requests: any[] = [];
  let n = 0;
  await runAgent([], { role: "user", content: "x" }, {
    // deno-lint-ignore no-explicit-any
    createMessage: (p: any) => {
      requests.push(structuredClone(p));
      n++;
      return Promise.resolve(n === 1
        ? { content: [{ type: "tool_use", id: "t1", name: "list_reminders", input: {} }], stop_reason: "tool_use" }
        // deno-lint-ignore no-explicit-any
        : { content: [{ type: "text", text: "Done." }], stop_reason: "end_turn" }) as any;
    },
    runTool: () => Promise.resolve({ ok: true, result: { reminders: [{ title: "A", notes: null }] }, deviceAction: null }),
  });
  assert(!JSON.stringify(requests[0].tools).includes("additionalProperties"));
  const sent = requests[1].messages.at(-1).content[0].content;
  assertEquals(sent, JSON.stringify({ reminders: [{ title: "A" }] }));
});
