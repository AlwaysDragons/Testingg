import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";
import { finishQuote, MAX_QUOTE_IMAGES, parseQuoteImages, QUOTE_SYSTEM, quoteContent, quoteLead, type QuoteResult, roundUp5, runQuote, SUBMIT_QUOTE_TOOL } from "./lb_quote.ts";
import { LB_QUOTE_RULES } from "./lb_quote_rules.ts";

const IMG = { media_type: "image/jpeg", data: "QUJDREVGR0hJSktMTU5PUA==" };
const base: QuoteResult = {
  status: "quote", service_summary: "Pine straw, 2 front beds", assumptions: ["Beds ~4 x 40 ft and ~4 x 25 ft"],
  lines: [{ service: "Pine straw", qty: "7 bales", rate: "$13", amount: 91 }], modifiers: ["Raised to $150 minimum"],
  profit_check: "~1.25 hr incl. supply run -> $150 = $120/hr OK", price: 148, price_high: null, price_label: "$150",
  flags: [], question: null, message: "For both front beds I'd figure about 7 bales of longleaf, installed for $150. I've got [day 1] or [day 2] open, does either work?",
  sheet_line: "2026-12-30 | Sam | Greystone | Pine straw | $150 | Status: Quoted",
};

Deno.test("rules carry the 2027 mowing rates, gates and profit check", () => {
  assertMatch(LB_QUOTE_RULES, /standard 1\/4 acre: \$55 \/ \$65/);
  assertMatch(LB_QUOTE_RULES, /\$60 per working hour/);
  assertMatch(LB_QUOTE_RULES, /Never quote: tree work/);
  assertMatch(LB_QUOTE_RULES, /ONE question/);
  assert(QUOTE_SYSTEM.includes(LB_QUOTE_RULES));
  assertMatch(QUOTE_SYSTEM, /Never invent a measurement silently/);
  assertEquals(SUBMIT_QUOTE_TOOL.name, "submit_quote");
});

Deno.test("prices round up to $5; no price unless quoted; high above low", () => {
  assertEquals(roundUp5(148), 150);
  assertEquals(roundUp5(150), 150);
  assertEquals(roundUp5(302.5), 305);
  assertEquals(finishQuote(base).price, 150);
  assertEquals(finishQuote({ ...base, price: 110, price_high: 172 }).price_high, 175);
  assertEquals(finishQuote({ ...base, price: 110, price_high: 100 }).price_high, null);
  const ask = finishQuote({ ...base, status: "needs_info", question: "One story or two?", price: 120, price_high: 175 });
  assertEquals([ask.price, ask.price_high], [null, null]);
});

Deno.test("images: 1 to 14 valid pictures", () => {
  assertEquals(parseQuoteImages(undefined), "images_required");
  assertEquals(parseQuoteImages([]), "images_required");
  assertEquals(parseQuoteImages(Array(MAX_QUOTE_IMAGES + 1).fill(IMG)), "too_many_images");
  assertEquals(parseQuoteImages([{ media_type: "image/tiff", data: IMG.data }]), "image_invalid");
  const ok = parseQuoteImages([IMG, IMG]);
  assert(Array.isArray(ok) && ok.length === 2);
});

Deno.test("lead details: known fields only", () => {
  assert(quoteLead.safeParse({ name: "Sam", address: "Greystone", notes: "two beds", video_frames: 5 }).success);
  assert(!quoteLead.safeParse({ name: "Sam", pin: "1234" }).success);
});

Deno.test("user turn: pictures first, then the facts and which pictures are video frames", () => {
  const content = quoteContent({ name: "Sam", address: "Greystone", video_frames: 2, notes: "Fresh install" }, parseQuoteImages([IMG, IMG, IMG]) as never);
  assertEquals(content.length, 4);
  assertEquals(content[0].type, "image");
  // deno-lint-ignore no-explicit-any
  const text = (content[3] as any).text as string;
  assertMatch(text, /3 pictures \(the last 2 are frames from a video\)/);
  assertMatch(text, /Address\/area: Greystone/);
  assertMatch(text, /Notes:\nFresh install/);
});

Deno.test("runQuote forces submit_quote, retries once on a bad answer", async () => {
  const seen: Record<string, unknown>[] = [];
  let n = 0;
  const create = async (p: Record<string, unknown>) => {
    seen.push(p);
    n++;
    return { content: [{ type: "tool_use", id: `t${n}`, name: "submit_quote", input: n === 1 ? { status: "quote" } : base }] };
  };
  const out = await runQuote(create, "test-model", { name: "Sam" }, parseQuoteImages([IMG]) as never);
  assert(out.ok);
  if (out.ok) assertEquals(out.quote.price, 150);
  assertEquals(seen.length, 2);
  assertEquals(seen[0].tool_choice, { type: "tool", name: "submit_quote" });
  assertEquals((seen[1].messages as unknown[]).length, 3);
  assertEquals(seen[0].cache_control, { type: "ephemeral" });   // a retry re-reads rules + pictures from the cache
  const never = await runQuote(async () => ({ content: [{ type: "text" }] }), "m", {}, parseQuoteImages([IMG]) as never);
  assertEquals(never, { ok: false, error: "quote_failed" });
  const bad = await runQuote(async () => ({ content: [{ type: "tool_use", id: "x", name: "submit_quote", input: {} }] }), "m", {}, parseQuoteImages([IMG]) as never);
  assertEquals(bad, { ok: false, error: "quote_invalid" });
});
