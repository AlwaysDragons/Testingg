// Web search / web fetch (Anthropic server tools) in the chat loop. No network.
// deno-lint-ignore-file no-explicit-any
import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import { collectSources, MAX_SOURCES, runAgent, SYSTEM_PROMPT, webTools } from "./agent.ts";

const cite = (url: string, title: string | null) =>
  ({ type: "web_search_result_location", url, title, cited_text: "…", encrypted_index: "x" });
const result = (url: string, title: string) => ({ type: "web_search_result", url, title, encrypted_content: "e", page_age: null });
const searchUse = (id: string) => ({ type: "server_tool_use", id, name: "web_search", input: { query: "jeff state grades" } });
const searchResult = (id: string, results: unknown) => ({ type: "web_search_tool_result", tool_use_id: id, content: results });

const CAL = "https://www.jeffersonstate.edu/academic-calendar/";
const REG = "https://www.jeffersonstate.edu/registrar";

Deno.test("web tools: current versions with max_uses, the user's timezone, and AI_WEB_SEARCH=off", () => {
  const tools = webTools("claude-sonnet-5-5", undefined, "America/Chicago") as any[];
  assertEquals(tools.map((t) => [t.type, t.name, t.max_uses]), [
    ["web_search_20260318", "web_search", 5],
    ["web_fetch_20260318", "web_fetch", 3],
  ]);
  assertEquals(tools[0].user_location, { type: "approximate", timezone: "America/Chicago" });
  assert(!("user_location" in (webTools("claude-sonnet-5-5", "on", "Not/AZone")[0] as any)));
  assertEquals(webTools("claude-sonnet-5-5", "off"), []);
  assertEquals(webTools("claude-sonnet-5-5", " OFF "), []);
  assertEquals(webTools("claude-sonnet-5-5", "false"), []);
  assertEquals((webTools("claude-haiku-4-5", null) as any[]).map((t) => t.type), ["web_search_20250305", "web_fetch_20250910"]);
  assertEquals((webTools("claude-opus-4-6", null) as any[])[0].type, "web_search_20260318");
});

Deno.test("sources: cited pages in citation order, deduped, with footnote markers in the reply", async () => {
  const final = [
    searchUse("s1"),
    searchResult("s1", [result(CAL, "Academic Calendar"), result("https://example.com/other", "Other")]),
    { type: "text", text: "Final grades post on ", citations: null },
    { type: "text", text: "May 12", citations: [cite(CAL + "#spring", "Academic Calendar | Jeff State")] },
    { type: "text", text: ", and transcripts update a week later.", citations: [cite(REG, null), cite(CAL, "dup")] },
  ];
  const r = await runAgent([], { role: "user", content: "when do grades post" }, {
    createMessage: () => Promise.resolve({ stop_reason: "end_turn", content: final } as any),
    runTool: () => Promise.reject(new Error("not called")),
    serverTools: webTools("claude-sonnet-5-5"),
  });
  assertEquals(r.sources, [
    { title: "Academic Calendar | Jeff State", url: "https://www.jeffersonstate.edu/academic-calendar" },
    { title: "jeffersonstate.edu", url: "https://www.jeffersonstate.edu/registrar" },
  ]);
  assertEquals(r.reply, "Final grades post on May 12 [1], and transcripts update a week later. [1][2]");
  assert(!r.reply.includes("encrypted") && !r.reply.includes("http"));
});

Deno.test("sources: uncited search results are a fallback, error results and non-http URLs are skipped, capped", () => {
  const many = Array.from({ length: 12 }, (_, i) => result(`https://site${i}.com/page`, `Site ${i}`));
  const turn = [[searchUse("a"), searchResult("a", { type: "web_search_tool_result_error", error_code: "max_uses_exceeded" })],
    [searchUse("b"), searchResult("b", [result("javascript:alert(1)", "bad"), ...many])]];
  const s = collectSources([{ type: "text", text: "Here is what I found.", citations: null }] as any, turn as any);
  assertEquals(s.length, 5);
  assertEquals(s[0], { title: "Site 0", url: "https://site0.com/page" });

  const cited = Array.from({ length: 12 }, (_, i) => ({ type: "text", text: `fact ${i}. `, citations: [cite(`https://c${i}.org/`, `C${i}`)] }));
  assertEquals(collectSources(cited as any, [cited] as any).length, MAX_SOURCES);
  assertEquals(collectSources([{ type: "text", text: "hi", citations: null }] as any, []), []);
});

Deno.test("sources: pages read with web_fetch are listed after cited ones", () => {
  const fetched = { type: "web_fetch_tool_result", tool_use_id: "f1", content: { type: "web_fetch_result", url: REG,
    retrieved_at: null, content: { type: "document", title: "Registrar", citations: null, source: { type: "text", media_type: "text/plain", data: "…" } } } };
  const final = [fetched, { type: "text", text: "May 12.", citations: [cite(CAL, "Calendar")] }];
  assertEquals(collectSources(final as any, [final] as any).map((s) => s.title), ["Calendar", "Registrar"]);
});

Deno.test("pause_turn with server tools: resumes with the paused content and the container, no runTool", async () => {
  const requests: any[] = [];
  const paused = [{ type: "thinking", thinking: "", signature: "s" }, searchUse("s1")];
  const replies = [
    { stop_reason: "pause_turn", container: { id: "cnt_1" }, content: paused },
    { stop_reason: "end_turn", container: null, content: [searchResult("s1", [result(CAL, "Academic Calendar")]),
      { type: "text", text: "Grades post May 12.", citations: [cite(CAL, "Academic Calendar")] }] },
  ];
  const r = await runAgent([], { role: "user", content: "grades?" }, {
    createMessage: (p) => { requests.push(structuredClone(p)); return Promise.resolve(replies.shift() as any); },
    runTool: () => Promise.reject(new Error("server tools never go to runTool")),
    serverTools: webTools("claude-sonnet-5-5"),
  });
  assertEquals(r.reply, "Grades post May 12. [1]");
  assertEquals(r.sources?.length, 1);
  assertEquals(r.toolCalls, []);
  assertEquals(requests.length, 2);
  assert(!("container" in requests[0]));
  assertEquals(requests[1].container, "cnt_1");
  assertEquals(requests[1].messages.length, 2);
  assertEquals(requests[1].messages[1], { role: "assistant", content: paused });
  assert(requests[0].tools.some((t: any) => t.type === "web_search_20260318"));
});

Deno.test("server tool blocks are kept in the assistant turn and only client tool_use goes to runTool", async () => {
  const requests: any[] = [];
  const ran: string[] = [];
  const first = [
    searchUse("s1"),
    searchResult("s1", [result(CAL, "Academic Calendar")]),
    { type: "text", text: "Grades post May 12.", citations: [cite(CAL, "Academic Calendar")] },
    { type: "tool_use", id: "tu1", name: "create_reminder", input: { title: "Check grades" } },
  ];
  const replies = [
    { stop_reason: "tool_use", content: first },
    { stop_reason: "end_turn", content: [{ type: "text", text: "Reminder set for May 12." }] },
  ];
  const r = await runAgent([], { role: "user", content: "remind me when grades post" }, {
    createMessage: (p) => { requests.push(structuredClone(p)); return Promise.resolve(replies.shift() as any); },
    runTool: (name) => { ran.push(name); return Promise.resolve({ ok: true, result: { id: 1 }, deviceAction: null }); },
    serverTools: webTools("claude-sonnet-5-5"),
  });
  assertEquals(ran, ["create_reminder"]);
  assertEquals(requests[1].messages[1], { role: "assistant", content: first });
  assertEquals(requests[1].messages[2].content.map((b: any) => b.tool_use_id), ["tu1"]);
  assertEquals(r.reply, "Reminder set for May 12.");
  // The final text cites nothing, but the turn searched: the search results back the answer.
  assertEquals(r.sources, [{ title: "Academic Calendar", url: "https://www.jeffersonstate.edu/academic-calendar" }]);
});

Deno.test("flag off / task modes: no server tools in the request and no sources", async () => {
  const requests: any[] = [];
  const r = await runAgent([], { role: "user", content: "hi" }, {
    createMessage: (p) => { requests.push(p); return Promise.resolve({ stop_reason: "end_turn", content: [{ type: "text", text: "Hi." }] } as any); },
    runTool: () => Promise.reject(new Error("not called")),
    serverTools: webTools("claude-sonnet-5-5", "off"),
  });
  assert(!requests[0].tools.some((t: any) => String(t.type ?? "").startsWith("web_")));
  assertEquals(r.sources, []);
  assertEquals(r.reply, "Hi.");
});

Deno.test("system prompt tells the assistant to search instead of refusing", () => {
  assert(SYSTEM_PROMPT.includes("web_search"));
  assert(SYSTEM_PROMPT.includes("never say you can't browse"));
  assert(!/can't browse the web\./i.test(SYSTEM_PROMPT));
});
