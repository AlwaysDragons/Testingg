// Concerts (Claude Duet) tools: validation and the database calls they make. No network, no database.
import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import { mergeSongs } from "./concerts.ts";
import { DEVICE_ONLY_TOOLS, runTool, TOOL_DEFINITIONS } from "./tools.ts";
import { MCP_TOOLS, toolAnnotations } from "../forge-mcp/mcp.ts";

type Call = [string, Record<string, unknown>];
const recorder = (data: unknown = { inserted: 1, updated: 0 }) => {
  const calls: Call[] = [];
  const rpc = (fn: string, args: Record<string, unknown>) => {
    calls.push([fn, args]);
    return Promise.resolve({ data, error: null });
  };
  return { calls, rpc };
};

const show = { artist: "Hozier", venue: "Oak Mountain Amphitheatre", show_date: "2027-01-09" };

Deno.test("concert tools are in the assistant and the MCP connector", () => {
  const names = TOOL_DEFINITIONS.map((t) => t.name);
  const mcp = MCP_TOOLS.map((t) => t.name);
  for (const n of ["add_concerts", "list_concert_decisions", "list_concerts"]) {
    assert(names.includes(n), n);
    assert(mcp.includes(n), `mcp ${n}`);
    assert(!DEVICE_ONLY_TOOLS.has(n), n);
  }
  assertEquals(toolAnnotations("list_concert_decisions"), { readOnlyHint: true });
  assertEquals(toolAnnotations("add_concerts"), { readOnlyHint: false, destructiveHint: false });
  const add = MCP_TOOLS.find((t) => t.name === "add_concerts")!;
  // deno-lint-ignore no-explicit-any
  const item = (add.inputSchema as any).properties.concerts.items;
  assertEquals(item.required.sort(), ["artist", "show_date", "venue"]);
  assert(!("decision" in item.properties) && !("decided_at" in item.properties));
});

Deno.test("add_concerts sends only the fields given, trimmed, with normalized songs", async () => {
  const { calls, rpc } = recorder();
  const out = await runTool("add_concerts", {
    concerts: [
      { ...show, artist: "  Hozier ", show_time: "19:30", recommended: true, why_fit: "big hooks",
        songs: [{ title: "Too Sweet" }, { title: "Work Song", spotify_track_id: "4uLU6hMCjMI75M1A2tKUQC", preview_url: null }] },
      { artist: "Luke Combs", venue: "Legacy Arena", show_date: "2027-02-01", skip_reason: "country" },
    ],
  }, rpc);
  assert(out.ok);
  assertEquals(out.result, { inserted: 1, updated: 0 });
  assertEquals(calls.length, 1);
  const [fn, args] = calls[0];
  assertEquals(fn, "ai_add_concerts");
  const rows = args.p_concerts as Record<string, unknown>[];
  assertEquals(rows[0], {
    artist: "Hozier", venue: "Oak Mountain Amphitheatre", show_date: "2027-01-09", show_time: "19:30", recommended: true,
    why_fit: "big hooks",
    songs: [
      { title: "Too Sweet", spotify_track_id: null, preview_url: null },
      { title: "Work Song", spotify_track_id: "4uLU6hMCjMI75M1A2tKUQC", preview_url: null },
    ],
  });
  // Keys not sent stay out, so the update leaves them as they are.
  assertEquals(Object.keys(rows[1]).sort(), ["artist", "show_date", "skip_reason", "venue"]);
});

Deno.test("add_concerts refuses bad input before the database", async () => {
  const { calls, rpc } = recorder();
  const bad: unknown[] = [
    {},
    { concerts: [] },
    { concerts: [{ ...show, show_date: "2027-02-30" }] },          // not a real date
    { concerts: [{ ...show, show_date: "01/09/2027" }] },
    { concerts: [{ ...show, show_time: "7:30pm" }] },
    { concerts: [{ ...show, artist: "   " }] },
    { concerts: [{ ...show, decision: "yes" }] },                   // the user's decision is never Duet's to set
    { concerts: [{ ...show, decided_at: "2027-01-01T00:00:00Z" }] },
    { concerts: [{ ...show, songs: [{ title: "a" }, { title: "b" }, { title: "c" }, { title: "d" }] }] },
    { concerts: [{ ...show, songs: [{ title: "a", preview_url: "http://insecure.example/a.m4a" }] }] },
    { concerts: Array.from({ length: 101 }, () => show) },
  ];
  for (const input of bad) assert(!(await runTool("add_concerts", input, rpc)).ok, JSON.stringify(input).slice(0, 80));
  assertEquals(calls.length, 0);
});

Deno.test("decisions and listing map to their functions", async () => {
  const { calls, rpc } = recorder([]);
  assert((await runTool("list_concert_decisions", {}, rpc)).ok);
  assert((await runTool("list_concert_decisions", { since: "2026-12-01" }, rpc)).ok);
  assert((await runTool("list_concerts", { from: "2027-01-08", to: "2027-01-10", decision: "pending" }, rpc)).ok);
  assert((await runTool("list_concerts", {}, rpc)).ok);
  assertEquals(calls, [
    ["ai_list_concert_decisions", { p_since: null }],
    ["ai_list_concert_decisions", { p_since: "2026-12-01" }],
    ["ai_list_concerts", { p_from: "2027-01-08", p_to: "2027-01-10", p_decision: "pending" }],
    ["ai_list_concerts", { p_from: null, p_to: null, p_decision: "all" }],
  ]);
  assert(!(await runTool("list_concerts", { from: "2027-02-01", to: "2027-01-01" }, rpc)).ok);
  assert(!(await runTool("list_concerts", { decision: "maybe" }, rpc)).ok);
  assert(!(await runTool("list_concert_decisions", { since: "yesterday" }, rpc)).ok);
});

Deno.test("songs merge keeps a preview the app already found", () => {
  const existing = [
    { title: "Too Sweet", spotify_track_id: null, preview_url: "https://audio-ssl.itunes.apple.com/a.m4a" },
    { title: "Dropped", spotify_track_id: null, preview_url: "https://x/b.m4a" },
  ];
  const merged = mergeSongs(existing, [
    { title: "too sweet ", spotify_track_id: "4uLU6hMCjMI75M1A2tKUQC", preview_url: null },
    { title: "Francesca", spotify_track_id: null, preview_url: null },
  ]);
  assertEquals(merged, [
    { title: "too sweet ", spotify_track_id: "4uLU6hMCjMI75M1A2tKUQC", preview_url: "https://audio-ssl.itunes.apple.com/a.m4a" },
    { title: "Francesca", spotify_track_id: null, preview_url: null },
  ]);
  // A preview the sender does have wins.
  assertEquals(mergeSongs(existing, [{ title: "Too Sweet", spotify_track_id: null, preview_url: "https://new/c.m4a" }])[0].preview_url, "https://new/c.m4a");
});
