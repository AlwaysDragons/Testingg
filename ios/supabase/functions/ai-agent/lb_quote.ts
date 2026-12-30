// "Get AI quote" for a Lawn Bros lead or customer: the app sends up to 14 pictures (quote photos plus frames
// pulled from a short video on the phone) and the lead's details; Claude prices it with the Lawn Bros rules
// (lb_quote_rules.ts) and must answer through submit_quote. Nothing is saved or sent here: the app shows the
// quote and, only when the user taps "Use this quote", fills the existing quote message for them to send.
// POST { mode: "lawnbros_quote", params: { lead }, images: [{ media_type, data }] } → { quote }.
import { z } from "npm:zod@4.6.7";
import { type ImageBlock, parseImage } from "./agent.ts";
import { LB_QUOTE_RULES } from "./lb_quote_rules.ts";
import { stripPatterns } from "./tools.ts";

export const MAX_QUOTE_IMAGES = 14;
/** All pictures together (base64 characters); ~14 pictures at ~1024 px fit well under it. */
export const MAX_QUOTE_IMAGE_TOTAL = 12_000_000;

const field = (max: number) => z.string().trim().max(max).optional();
export const quoteLead = z.strictObject({
  name: field(120),
  address: field(300),
  service: field(300).describe("What they asked for"),
  notes: field(3000).describe("Lead notes, their message, anything the user typed"),
  source: field(40).describe("nextdoor, website, customer, ..."),
  existing_rate: field(120).describe("Set rate for an existing customer, if any"),
  photo_count: z.int().min(0).max(30).optional(),
  video_frames: z.int().min(0).max(12).optional(),
  today: field(20).describe("YYYY-MM-DD on the phone, for seasonal pricing"),
});
export type QuoteLead = z.infer<typeof quoteLead>;

const money = z.number().finite().min(0).max(100_000);
export const quoteResult = z.strictObject({
  status: z.enum(["quote", "needs_info", "declined"]).describe("quote = priced; needs_info = one question first; declined = nothing Lawn Bros does"),
  service_summary: z.string().trim().min(1).max(200).describe("e.g. 'Pine straw, 2 front beds'"),
  assumptions: z.array(z.string().trim().min(1).max(300)).max(12).describe("Every size and condition you inferred from the pictures"),
  lines: z.array(z.strictObject({
    service: z.string().trim().min(1).max(120),
    qty: z.string().trim().max(60).describe("e.g. '7 bales', '~750 sq ft', '1'"),
    rate: z.string().trim().max(60),
    amount: money,
  })).max(15),
  modifiers: z.array(z.string().trim().min(1).max(200)).max(10),
  profit_check: z.string().trim().max(200).describe("e.g. '~2.5 hr incl. drive -> $150 = $60/hr OK'"),
  price: money.nullable().describe("The one price; with a two-tier quote the lower one. Null when status isn't quote"),
  price_high: money.nullable().describe("Two-tier or range: the higher price, else null"),
  price_label: z.string().trim().max(120).describe("How the price reads, e.g. '$150' or '$110 one story / $175 two'"),
  flags: z.array(z.string().trim().min(1).max(200)).max(10).describe("Off-route, ladder / 2-story, needs in-person look, materials, excluded services"),
  question: z.string().trim().max(300).nullable().describe("The ONE question to ask first, else null"),
  message: z.string().trim().min(1).max(1200).describe("Ready-to-send text for the customer"),
  sheet_line: z.string().trim().max(300).describe("Date | Name | Address/area | Service(s) | $Price | Status: Quoted"),
});
export type QuoteResult = z.infer<typeof quoteResult>;

/** Prices end in 0 or 5: rounded up to the next $5 (never down, so the profit check still holds). */
export const roundUp5 = (v: number) => Math.ceil(Math.round(v * 100) / 100 / 5) * 5;

/** Cleans a validated result: prices rounded up to $5, a high price never below the low one, no price unless quoted. */
export function finishQuote(q: QuoteResult): QuoteResult {
  if (q.status !== "quote") return { ...q, price: null, price_high: null };
  const price = q.price === null ? null : roundUp5(q.price);
  let high = q.price_high === null ? null : roundUp5(q.price_high);
  if (high !== null && (price === null || high <= price)) high = null;
  return { ...q, price, price_high: high };
}

/** The images of a request: 1 to 14 valid pictures under the total size, or an error code. */
export function parseQuoteImages(v: unknown): ImageBlock[] | string {
  if (!Array.isArray(v) || v.length === 0) return "images_required";
  if (v.length > MAX_QUOTE_IMAGES) return "too_many_images";
  const out: ImageBlock[] = [];
  let total = 0;
  for (const raw of v) {
    const img = parseImage(raw);
    if (!img || img === "invalid") return "image_invalid";
    total += "data" in img.source ? img.source.data.length : 0;
    out.push(img);
  }
  return total > MAX_QUOTE_IMAGE_TOTAL ? "images_too_large" : out;
}

export const QUOTE_SYSTEM = `You are the quoting engine for Lawn Bros Exterior Care. The owner took these pictures of a job on his phone
(the last pictures may be frames from a short video). Size the job from the pictures, run the gates, price it from the
rules, run the profit check, then call submit_quote exactly once. Never invent a measurement silently: every size you
assume goes in assumptions. If the pictures can't settle it, set status needs_info with ONE question, or give a two-tier
price (price and price_high). Never quote a service the rules exclude. The message is only a draft: the owner reads it
and sends it himself.

${LB_QUOTE_RULES}`;

/** The user turn: the pictures, then the lead's details. */
export function quoteContent(lead: QuoteLead, images: ImageBlock[]) {
  const facts = [
    lead.name && `Name: ${lead.name}`,
    lead.address && `Address/area: ${lead.address}`,
    lead.service && `Asked for: ${lead.service}`,
    lead.source && `Source: ${lead.source}`,
    lead.existing_rate && `Existing customer rate: ${lead.existing_rate}`,
    lead.today && `Today: ${lead.today}`,
    lead.notes && `Notes:\n${lead.notes}`,
  ].filter(Boolean).join("\n");
  const pics = `${images.length} picture${images.length === 1 ? "" : "s"}` +
    (lead.video_frames ? ` (the last ${lead.video_frames} are frames from a video)` : "");
  return [...images, { type: "text" as const, text: `${pics} of the job.\n${facts || "No details given."}\nPrice it and call submit_quote.` }];
}

const { $schema: _ignored, ...quoteInputSchema } = stripPatterns(z.toJSONSchema(quoteResult, { io: "input" })) as Record<string, unknown>;
export const SUBMIT_QUOTE_TOOL = {
  name: "submit_quote",
  description: "Return the Lawn Bros quote: internal breakdown, price and the ready-to-send message.",
  input_schema: { type: "object", ...quoteInputSchema },
};

// deno-lint-ignore no-explicit-any
type CreateMessage = (params: any) => Promise<{ content: { type: string; name?: string; input?: unknown }[] }>;

/** Asks Claude once (a second time if the first answer doesn't validate). */
export async function runQuote(create: CreateMessage, model: string, lead: QuoteLead, images: ImageBlock[]):
  Promise<{ ok: true; quote: QuoteResult } | { ok: false; error: string }> {
  const messages: unknown[] = [{ role: "user", content: quoteContent(lead, images) }];
  for (let attempt = 0; attempt < 2; attempt++) {
    const res = await create({
      model,
      max_tokens: 3000,
      system: QUOTE_SYSTEM,
      tools: [SUBMIT_QUOTE_TOOL],
      tool_choice: { type: "tool", name: "submit_quote" },
      messages,
      // The rules, tool and pictures are the same on a retry: the second ask reads them from the cache.
      cache_control: { type: "ephemeral" },
    });
    const use = res.content.find((b) => b.type === "tool_use" && b.name === "submit_quote") as { id?: string; input?: unknown } | undefined;
    if (!use) return { ok: false, error: "quote_failed" };
    const parsed = quoteResult.safeParse(use.input);
    if (parsed.success) return { ok: true, quote: finishQuote(parsed.data) };
    messages.push({ role: "assistant", content: res.content });
    messages.push({ role: "user", content: [{ type: "tool_result", tool_use_id: use.id ?? "", is_error: true, content: `invalid_arguments: ${z.prettifyError(parsed.error)}` }] });
  }
  return { ok: false, error: "quote_invalid" };
}
