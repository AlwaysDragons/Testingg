// Round 8: new chats get a short title from the assistant (chat_title.ts).
import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import { cleanTitle, MAX_TITLE_CHARS, NAME_THREAD_CONTEXT, parseNameThread, saveTitle, splitTitle } from "./chat_title.ts";
import { splitFollowUps } from "./chart_tool.ts";
import { SYSTEM_PROMPT } from "./agent.ts";

Deno.test("splitTitle: cuts the title line off the end and keeps the reply", () => {
  const out = splitTitle("You have 3 things tomorrow.\n[[title: Tomorrow's plan]]");
  assertEquals(out, { reply: "You have 3 things tomorrow.", title: "Tomorrow's plan" });
});

Deno.test("splitTitle + follow-ups: either order leaves clean text and both parts", () => {
  for (const raw of [
    "Moved it.\n[[title: Gym move]]\n[[follow-ups: Show my week | Undo]]",
    "Moved it.\n[[follow-ups: Show my week | Undo]]\n[[title: Gym move]]",
  ]) {
    const t = splitTitle(raw);
    const f = splitFollowUps(t.reply);
    assertEquals(t.title, "Gym move");
    assertEquals(f.reply, "Moved it.");
    assertEquals(f.followUps, ["Show my week", "Undo"]);
  }
});

Deno.test("splitTitle: no line, a title inside a sentence, or an empty title changes nothing / gives no title", () => {
  assertEquals(splitTitle("Plain reply."), { reply: "Plain reply.", title: null });
  const inline = "Use [[title: x]] like this in text";
  assertEquals(splitTitle(inline).title, null);
  assertEquals(splitTitle("Ok.\n[[title:   ]]"), { reply: "Ok.", title: null });
});

Deno.test("cleanTitle: quotes, end punctuation, spaces, length", () => {
  assertEquals(cleanTitle('  "Budget   check."  '), "Budget check");
  assertEquals(cleanTitle("“Lawn Bros quote”"), "Lawn Bros quote");
  assertEquals(cleanTitle("!!!"), null);
  const long = cleanTitle("A very long title that keeps going well past what fits in the history list");
  assert(long !== null && long.length <= MAX_TITLE_CHARS && long.endsWith("…"));
});

Deno.test("parseNameThread: only a non-empty string", () => {
  assertEquals(parseNameThread(" Plan my day "), "Plan my day");
  assertEquals(parseNameThread(""), null);
  assertEquals(parseNameThread(true), null);
  assertEquals(parseNameThread("x".repeat(201)), null);
});

Deno.test("saveTitle: writes only when there's a new title, only while the chat keeps the saved title", async () => {
  const calls: string[][] = [];
  const ok = (data: unknown[]) => (id: string, t: string, ifTitle: string) => {
    calls.push([id, t, ifTitle]);
    return Promise.resolve({ data, error: null });
  };
  assertEquals(await saveTitle("t1", "plan my day", "Day plan", ok([{ id: "t1" }])), "Day plan");
  assertEquals(calls, [["t1", "Day plan", "plan my day"]]);
  // Renamed meanwhile: nothing matched, the app keeps your name.
  assertEquals(await saveTitle("t1", "plan my day", "Day plan", ok([])), null);
  // Nothing to do.
  assertEquals(await saveTitle(null, "a", "b", ok([{}])), null);
  assertEquals(await saveTitle("t1", "Same", "Same", ok([{}])), null);
  assertEquals(await saveTitle("t1", "a", null, ok([{}])), null);
  // A database error or a throw never fails the reply.
  assertEquals(await saveTitle("t1", "a", "b", () => Promise.resolve({ data: null, error: { message: "nope" } })), null);
  assertEquals(await saveTitle("t1", "a", "b", () => Promise.reject(new Error("down"))), null);
});

Deno.test("the title instruction lives in the user turn, not the cached system prompt", () => {
  assert(NAME_THREAD_CONTEXT.includes("[[title:"));
  assert(!SYSTEM_PROMPT.includes("[[title:"));
});
