// Unit tests (no network): consecutive read-only tool calls run at the same time; writes stay in order.
import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import { readBatches, runAgent } from "./agent.ts";

Deno.test("readBatches groups only consecutive read-only calls", () => {
  const n = (names: string[]) => names.map((name) => ({ name }));
  const out = readBatches(n(["query_area", "query_area", "upsert_item", "list_reminders", "recall", "hevy_create_workout"]));
  assertEquals(out.map((b) => b.map((u) => u.name)), [["query_area", "query_area"], ["list_reminders", "recall"]]);
  assertEquals(readBatches(n(["upsert_item", "log_entry"])), []);
  assertEquals(readBatches(n(["query_area"]), "query_area"), []);   // a finish tool is never batched
});

Deno.test("two reads in one round start together; a write waits for them, results keep their order", async () => {
  const events: string[] = [];
  let release!: () => void;
  const gate = new Promise<void>((r) => release = r);
  let step = 0;
  const result = await runAgent([], { role: "user", content: "gym and money?" }, {
    // deno-lint-ignore no-explicit-any
    createMessage: (_p: any) => {
      step++;
      if (step === 1) {
        return Promise.resolve({
          stop_reason: "tool_use",
          content: [
            { type: "tool_use", id: "a", name: "query_area", input: { area: "Gym" } },
            { type: "tool_use", id: "b", name: "query_area", input: { area: "Money" } },
            { type: "tool_use", id: "c", name: "log_entry", input: { area: "Gym", note: "x" } },
          ],
        // deno-lint-ignore no-explicit-any
        } as any);
      }
      // deno-lint-ignore no-explicit-any
      return Promise.resolve({ stop_reason: "end_turn", content: [{ type: "text", text: "Done." }] } as any);
    },
    runTool: async (name, input) => {
      const area = (input as { area: string }).area;
      events.push(`start ${name} ${area}`);
      if (name === "query_area" && area === "Gym") {
        await gate;
      }
      if (name === "query_area" && area === "Money") release();
      events.push(`end ${name} ${area}`);
      return { ok: true as const, result: { area }, deviceAction: null };
    },
  });
  assertEquals(result.reply, "Done.");
  assertEquals(events.slice(0, 2), ["start query_area Gym", "start query_area Money"]);
  assert(events.indexOf("start log_entry Gym") > events.indexOf("end query_area Gym"));
  assertEquals(result.toolCalls.map((c) => (c.input as { area: string }).area), ["Gym", "Money", "Gym"]);
});
