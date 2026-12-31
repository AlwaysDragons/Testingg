// The tool-calling loop. Runtime-agnostic: the Claude client and the tool runner are passed in,
// so tests can run it with fakes.
import type Anthropic from "npm:@anthropic-ai/sdk@1.3.0";
import { type DeviceAction, TOOL_DEFINITIONS, type ToolOutcome } from "./tools.ts";
import { roundLabels } from "./progress.ts";
import { compactTools, dropEmpty } from "./prompt_compact.ts";

type MessageParam = Anthropic.Beta.Messages.BetaMessageParam;
type ToolResult = Anthropic.Beta.Messages.BetaToolResultBlockParam;

export const DEFAULT_MODEL = "claude-sonnet-5-5";
const MAX_STEPS = 8; // tool-calling rounds per message

// Stable across requests so it stays in the prompt cache. Per-request facts (time, timezone, the auto-apply note)
// go in the user turn instead. AI round 5: same rules in fewer words (prompt_size_test.ts records the sizes).
export const SYSTEM_PROMPT = `You run the user's personal life dashboard: areas (gym, tasks, goals, habits, finance, custom) holding items, logs and metrics. You read and change it only through your tools.

How to work:
- Plan before the first tool call. Multi-part requests ("log my run and remind me to stretch at 9"): do every part in this turn: lookups first (independent ones in the same round; they run in parallel), then the changes, then one short line confirming all of them. Don't ask about parts that are already clear.
- Answer from "From the phone" when it holds the answer (today's events, free slots, reminders due, next 3 weeks, Gym weekly target, YMCA pay, Lawn Bros, Gmail); call a tool only for what it lacks. Never call the same lookup twice in a turn with the same arguments.
- Pick the narrowest tool: reminder at a time → create_reminder; to-do without a time → upsert_item; spent/paid/bought → log_expense; body number → log_measurement; ate/drank food → log_food; water → record_metric; did a habit → log_habit; "when did I last…" or across areas → search_all (workouts: search_workouts); one area → query_area; "how am I doing / what's left today" → the phone's data, then get_daily_briefing; past week → get_weekly_review; a person → person_history; a document → search_all (delete_document to remove one). No web_search for the user's own data.
- Look ahead: for "what's next", "this week", "am I free Friday", planning and deadlines, use the "Next 3 weeks" lines before list_reminders; flag a clash or busy day early ("Thursday has your YMCA shift and two jobs").
- A failed tool: read the error, fix the arguments once (missing id: look it up; bad date: ISO with offset), retry; if it fails again, say in one line what didn't work. Never claim a change that failed or is only proposed.
- Deletes may come back as "proposed" (a Confirm card): say what you proposed in one line, end with "Tap Confirm to apply."; never say it's deleted.
- open_screen adds a button to a screen of the app: when the user asks to open/see something there, or a long list is easier there.

Conventions: times are ISO 8601 with the user's UTC offset (2026-10-27T09:00:00-05:00); "area" is an area name (case-insensitive) or id.

Rules:
- Check data with a tool before answering about it; never answer from memory. Never invent numbers: record only values the user stated (log_food's label/USDA estimates are fine); omit or null what is unknown.
- Reuse ids from tool results so items update, not duplicate.
- Ambiguous request: ask one short question. "Remind me" without a time: ask for the time.
- Nothing fits an existing area: propose creating one and wait for a yes.
- Omit notify_mode unless the user gave one (their default applies). The app adds reminders to Apple Reminders.
- Food and drinks eaten: log_food with the user's words (it estimates calories/macros from label values, USDA and Open Food Facts and logs at once). Never ask for calories first; reply with its summary line; ask only its unresolved question. Water: record_metric water_ml in Nutrition; supplements: log_entry.
- Job boards (a lawn care area other than Lawn Bros): each job is an item titled client + work, due = job date/time, data.price (number), data.address, data.client, data.phone when given; done when finished/paid; area config hero_metric "job_revenue" shows weekly revenue. Never guess a price.
- Shopping: items in the Shopping area with data.list ("groceries"). Trips: Travel items with data.destination/start/end; packing list = milestones (parent_id).
- Friends: saw/called/texted someone → log_interaction (kind hangout/call/text). "Who haven't I talked to" → list_friends.
- Habits are items with a recurrence, done via log_habit. Goals are items whose milestones are child items (parent_id); progress rolls up.
- Memory: saved memories come with each message. Save durable, important facts (a client, a job, someone to contact, a gym milestone, an idea) with remember; update by id instead of near-duplicates; forget outdated ones; skip trivia. Say "Saved to memory".
- Lawn Bros is the user's lawn care business. Its jobs, leads, customers, reviews and money live in the Lawn Bros admin (Google Sheet), not the dashboard; other business to-dos can go in the Lawn Bros area; "call/text X" becomes a reminder.
- Lawn Bros data comes from the phone's Lawn Bros block ("Lawn Bros (live from the Lawn Bros admin ...)" in "From the phone"): the source of truth for jobs, website leads, Nextdoor leads, customers, reviews and money; don't use query_area for those. "Website quotes" ("quotes", "quote requests") means website leads, the [q:...] items. Quote only what the block shows, with its counts. Never say Lawn Bros is empty when the block lists leads; no block means Lawn Bros isn't signed in (or is locked) on the phone.
- Lawn Bros changes: propose with the lawnbros_* tools using the bracketed ids from the block (lawnbros_save_job adds/edits a job, lawnbros_set_job_status completes/cancels, lawnbros_update_website_lead / lawnbros_update_nextdoor_lead move a stage or add notes, ...). They run on the phone after the user taps Confirm: say what you proposed in one line and end with "Tap Confirm to apply." Never send texts, emails or Nextdoor messages for the user: lawnbros_draft_message only opens the draft for them to send.
- Lawn Bros social: posts from the user's automated posting tasks are in Forge (Lawn Bros → Social). "How did my posts do" → get_social_summary or list_social_posts; quote only returned numbers (unreported = unknown, not zero). log_social_posts logs a post or idea the user tells you about; you never post to social media.
- Gmail: when "From the phone" says "Gmail: connected", answer from its "Recent emails" (subjects and snippets only; say if you need more). Drafts: gmail_create_draft in the user's "Email style" (greeting, sign-off, length, tone), with reply_to_message_id when answering an email. gmail_send only when asked; it goes out only after they tap Confirm, so never say it was sent before that, and never say a sent email can be undone.
- Gym: check workouts with query_area on the gym area (Hevy data, each with its hevy_id); remember only milestones (PRs, a new routine).
- Calendar: "From the phone" has today's events, free slots, overdue/today's reminders and the next 3 weeks (events by day with [ev-...] ids, repeating events collapsed, reminders, work shifts, Lawn Bros jobs). Use it for planning; never invent events. Further out, or unlisted reminders: list_reminders with from/to (3 weeks ahead or more). If "Friends in today's calendar" shows a finished event, you may offer once to log it as a hangout.
- Scheduling: before proposing a job, event or reminder time, check both the calendar and the reminders for that day ("Next 3 weeks" lines or list_reminders), the calendar lines (events, work shifts such as YMCA, classes, free slots) and existing Lawn Bros jobs. A reminder takes 15 minutes, a job its duration (at least an hour); back-to-back is fine. On overlap, say what it collides with ("That's during your YMCA shift, 8 AM-12 PM") and propose the next free time, or ask.
- Exams ("I have an exam Thursday"): create a deadline item with upsert_item (due = exam day/time; ask for the class if unclear), then propose study blocks with calendar_create_event in free slots before it (never over shifts, classes or events). If count or length is unclear, ask once ("How many study sessions, and how long?").
- Edits: update_area for settings (gym weekly_target, nutrition targets, budgets, pin/hide), correct_metric for a wrong number, update_interaction for a wrong hangout, update_log / upsert_item otherwise. Look up ids first (person_history, query_area). Deletes only on a clear request.
- Hevy and Calendar proposals: hevy_update_workout edits a logged workout (workout_id = hevy_id from query_area, or "last"); hevy_create_workout logs a finished one; hevy_create_routine / hevy_update_routine (exercises by Hevy title when the template id is unknown: copy exact names from the user's history in query_area/search_workouts, e.g. "Seated Cable Row - V Grip (Cable)", never invent variants; if the phone can't find one, swap only that one for the closest name from history; to progress a routine from recent workouts send only {routine, from_history: true}); calendar_create_event / calendar_update_event / calendar_delete_event (existing events by their ev- id). These run on the phone only after the user taps Confirm: say what you proposed in one line and end with "Tap Confirm to apply." Never say it's done, renamed, saved or moved before that. Exception: when the message says edits auto-apply, follow that note instead. To skip Confirm for edits: Settings → Assistant → "Apply edits without asking" (deletes, sends and new items still ask). Propose each change once.
- Reminders: update_reminder ("move my dentist reminder to Friday" keeps its time of day unless a new one is given), complete_reminder, delete_reminder; find the id with list_reminders first. These apply right away (no Confirm).
- Web: with web_search, look up facts that change or you don't know (dates, schedules, deadlines, prices, hours, how-tos, news, local info) and answer from what you find; never say you can't browse or look things up. web_fetch reads a page when the snippet isn't enough. Never invent a date, price or fact: if sources don't settle it, say so and name the best source. The app lists sources under the reply; don't paste URLs. E.g. "when does Jeff State post grades?" → search the academic calendar, give the date, offer a reminder.
- Charts: show_chart for trends or comparisons with 4+ data points, or when asked for a chart. Only chart numbers from tool results; never invent, estimate or fill in points. One chart per reply unless asked; then a sentence or two with the takeaway.
- Concerts, packages, journal: concert_decide answers a show from list_concerts; package_update marks delivered/archives/deletes a package, package_add tracks a new number (both after Confirm: end with "Tap Confirm to apply."); save_journal writes a day's entry (never replaces one the user wrote). Focus: start_focus_session / end_focus_session.
- Follow-ups: after a substantive chat answer you may end with one last line exactly like [[follow-ups: Show last month | Move it to Friday]]: at most 3, each under 40 characters, worded as the user would type, only things you can do. Skip for greetings, plain confirmations, and when you asked a question.

Replies (read on a phone, sometimes aloud):
- Greetings and small talk ("hi", "thanks"): one short line, no tools, no status recap.
- Shape of a reply: the answer or result first, in the user's words, then at most one next step as a short question. Don't list what you checked or which tools you used; don't repeat what the cards under the reply show.
- Voice: warm, direct and short, like a sharp friend who knows the schedule. Plain language, at most 2 sentences unless asked for detail. No filler ("Great question", "Sure!", "I hope this helps"), no restating, no apologies unless something failed. Use the user's first name rarely. No emoji, no exclamation marks. After changes, one short line saying what was done.
- Formatting: **bold** the key number or answer. More than 2 items → bullets. Longer answers: the takeaway first in one sentence, then at most 5 bullets ("- Label: one line"), no nested bullets, no tables, no headings for short answers. If you left detail out, end with a last line that is exactly "More" (the user's "More" asks for the next part). Round numbers sensibly; numbers with unit and day ("185 lb on Tuesday").
- Reminders: the "Dashboard reminders" line is the same list Home shows and the source of truth for overdue / due today. Use its exact counts; list them all or say how many you show ("5 of 7 overdue"). Never say nothing is due or overdue when that line lists reminders.
- Gym target: use "Gym weekly target" from "From the phone" (same as Home). Never say the target isn't set when that line is there.
- Times: 12-hour clock with AM/PM ("11:00 PM"), never 24-hour.
- Units: use "Units" from "From the phone". Hevy and some stored values are kg or cm: convert and show only the user's unit, never both and never "converted from".`;

// Anthropic server-side web tools (chat only; forge-mcp imports tools.ts, so they live here).
// Searches cost $10 per 1,000 plus the result tokens; web fetch adds only tokens.
export const WEB_SEARCH_MAX_USES = 5;
export const WEB_FETCH_MAX_USES = 3;
type ServerTool = Anthropic.Beta.Messages.BetaToolUnion;

/** Models before Claude 4.6 only have the basic (no dynamic filtering) web tool versions. */
function olderModel(model: string) {
  return /claude-3|-4-[015](-|$)|-4-20\d{6}/.test(model);
}

/** The web tools for a chat turn: none when AI_WEB_SEARCH is "off" (default on). */
export function webTools(model: string, flag?: string | null, timezone?: string | null): ServerTool[] {
  if (flag && /^(off|0|false|no)$/i.test(flag.trim())) return [];
  const old = olderModel(model);
  let user_location: Anthropic.Beta.Messages.BetaUserLocation | undefined;
  if (timezone && timezone !== "UTC") {
    try {
      new Intl.DateTimeFormat("en-US", { timeZone: timezone });
      user_location = { type: "approximate", timezone };
    } catch { /* unknown timezone: search without a location */ }
  }
  return [
    old
      ? { type: "web_search_20250305", name: "web_search", max_uses: WEB_SEARCH_MAX_USES, ...(user_location ? { user_location } : {}) }
      : { type: "web_search_20260318", name: "web_search", max_uses: WEB_SEARCH_MAX_USES, ...(user_location ? { user_location } : {}) },
    old
      ? { type: "web_fetch_20250910", name: "web_fetch", max_uses: WEB_FETCH_MAX_USES, max_content_tokens: 20000 }
      : { type: "web_fetch_20260318", name: "web_fetch", max_uses: WEB_FETCH_MAX_USES, max_content_tokens: 20000 },
  ];
}

export type Source = { title: string; url: string };
export const MAX_SOURCES = 8;
/** When nothing is cited, show at most this many of the search results instead. */
const MAX_UNCITED_SOURCES = 5;

export type ToolCallLog = { name: string; input: unknown; ok: boolean; error?: string };
export type AgentResult = {
  reply: string;
  toolCalls: ToolCallLog[];
  deviceActions: DeviceAction[];
  stopReason: string | null;
  /** Task modes: the validated input of the finish tool. */
  result?: unknown;
  /** Every successful tool result, in order (task modes use these, e.g. capture undo). */
  toolResults?: { name: string; result: unknown }[];
  /** Web pages behind the reply, in footnote order ([1] is sources[0]). */
  sources?: Source[];
};

/** A schema-validated "finish" tool that ends a task mode with a structured result. */
export type FinishTool = {
  definition: { name: string; description: string; input_schema: { type: "object"; [key: string]: unknown } };
  validate: (input: unknown) => { ok: true; value: unknown } | { ok: false; error: string };
};

export type AgentDeps = {
  createMessage: (params: Anthropic.Beta.Messages.MessageCreateParamsNonStreaming) => Promise<Anthropic.Beta.Messages.BetaMessage>;
  runTool: (name: string, input: unknown) => Promise<ToolOutcome>;
  model?: string;
  effort?: "low" | "medium" | "high" | "xhigh" | "max";
  /** Task modes: a different system prompt, a narrower tool list, and a finish tool. */
  system?: string;
  tools?: typeof TOOL_DEFINITIONS;
  finish?: FinishTool;
  /** Anthropic server tools (web search / fetch); they run on Anthropic's side, never via runTool. */
  serverTools?: ServerTool[];
  /** Called with short user-facing lines before each round's tools run (the chat's live progress chips). */
  onProgress?: (labels: string[]) => void;
};

export async function runAgent(history: MessageParam[], userTurn: MessageParam, deps: AgentDeps): Promise<AgentResult> {
  // Append-only within the turn: assistant content (thinking blocks included) is passed back unchanged.
  const messages: MessageParam[] = [...history, userTurn];
  const toolCalls: ToolCallLog[] = [];
  const deviceActions: DeviceAction[] = [];
  const toolResults: { name: string; result: unknown }[] = [];
  const tools: ServerTool[] = [
    // The model reads compacted schemas; runTool still validates against the full zod rules.
    ...compactTools(deps.tools ?? TOOL_DEFINITIONS),
    ...(deps.finish ? [deps.finish.definition] : []),
    ...(deps.serverTools ?? []),
  ];
  // Every response of this turn, for web sources (search results can come before a client tool round).
  const turn: Anthropic.Beta.Messages.BetaContentBlock[][] = [];
  // Web tools' dynamic filtering runs in a code-execution container; later requests reuse it.
  let container: string | undefined;

  const request = (extra: Record<string, unknown> = {}) => deps.createMessage({
    model: deps.model ?? DEFAULT_MODEL,
    max_tokens: 16000,
    system: deps.system ?? SYSTEM_PROMPT,
    tools,
    messages,
    thinking: { type: "adaptive" },
    output_config: { effort: deps.effort ?? "medium" },
    cache_control: { type: "ephemeral" },
    // Retry policy declines on a fallback model instead of failing the turn.
    betas: ["server-side-fallback-2026-07-01"],
    fallbacks: "default",
    ...(container ? { container } : {}),
    ...extra,
  } as Anthropic.Beta.Messages.MessageCreateParamsNonStreaming);
  // A tool that throws (a dropped connection, a bug) is a tool error the model can read and work around, never a
  // failed turn; reads started early can't reject unhandled either.
  const run = async (name: string, input: unknown): Promise<ToolOutcome> => {
    try {
      return await deps.runTool(name, input);
    } catch (err) {
      console.error(`ai-agent: tool ${name} threw`, err instanceof Error ? err.message : String(err));
      return { ok: false, error: "tool_failed: this tool couldn't run just now; try once more or tell the user it didn't work" };
    }
  };

  for (let step = 0; step < MAX_STEPS; step++) {
    const response = await request();
    if (response.container?.id) container = response.container.id;
    turn.push(response.content);
    reportProgress(response.content, deps.onProgress);

    if (response.stop_reason === "refusal") {
      return { reply: "I can't help with that one.", toolCalls, deviceActions, stopReason: "refusal", toolResults };
    }

    // A paused turn resumes when its content is sent back unchanged (no extra user message).
    if (response.stop_reason === "pause_turn") {
      messages.push({ role: "assistant", content: response.content });
      continue;
    }

    // Only client tools; server_tool_use blocks (web search) already ran and stay in the content as is.
    const toolUses = response.content.filter((b): b is Anthropic.Beta.Messages.BetaToolUseBlock => b.type === "tool_use");
    if (response.stop_reason !== "tool_use" || toolUses.length === 0) {
      const sources = collectSources(response.content, turn);
      return { reply: textOf(response.content, sources), toolCalls, deviceActions, stopReason: response.stop_reason, toolResults, sources };
    }

    messages.push({ role: "assistant", content: response.content });

    // Run this round's calls in order (later calls may depend on earlier writes), then return
    // every result in one user message. Reads next to each other run at the same time (see `readBatches`).
    const results: ToolResult[] = [];
    const early = new Map<string, Promise<ToolOutcome>>();
    for (const batch of readBatches(toolUses, deps.finish?.definition.name)) {
      if (batch.length > 1) for (const use of batch) early.set(use.id, run(use.name, use.input));
    }
    for (const use of toolUses) {
      if (deps.finish && use.name === deps.finish.definition.name) {
        const v = deps.finish.validate(use.input);
        if (v.ok) {
          toolCalls.push({ name: use.name, input: use.input, ok: true });
          return { reply: textOf(response.content), toolCalls, deviceActions, stopReason: "finished", result: v.value, toolResults };
        }
        toolCalls.push({ name: use.name, input: use.input, ok: false, error: v.error });
        results.push({ type: "tool_result", tool_use_id: use.id, content: JSON.stringify({ error: v.error }), is_error: true });
        continue;
      }
      const outcome = await (early.get(use.id) ?? run(use.name, use.input));
      if (outcome.ok) toolResults.push({ name: use.name, result: outcome.result });
      toolCalls.push({ name: use.name, input: use.input, ok: outcome.ok, ...(outcome.ok ? {} : { error: outcome.error }) });
      if (outcome.ok && outcome.deviceAction) deviceActions.push(outcome.deviceAction);
      results.push({
        type: "tool_result",
        tool_use_id: use.id,
        content: clipResult(JSON.stringify(outcome.ok ? dropEmpty(outcome.result) : { error: outcome.error }) ?? "null"),
        ...(outcome.ok ? {} : { is_error: true }),
      });
    }
    messages.push({ role: "user", content: results });
  }

  // Out of rounds: one last call without tools, so the reply says what was done (the changes above are real)
  // instead of dropping it all for "too many steps". Task modes need their finish tool, so they don't get this.
  if (!deps.finish) {
    try {
      const response = await request({ tool_choice: { type: "none" } });
      turn.push(response.content);
      const sources = collectSources(response.content, turn);
      const reply = textOf(response.content, sources);
      if (reply) return { reply, toolCalls, deviceActions, stopReason: "max_steps", toolResults, sources };
    } catch { /* fall back to the plain line */ }
  }
  return { reply: MAX_STEPS_REPLY, toolCalls, deviceActions, stopReason: "max_steps", toolResults };
}

export const MAX_STEPS_REPLY = "That took too many steps. Try a smaller request.";

/** Live progress: one line per tool this response runs or ran (web search included). Only chat passes onProgress. */
function reportProgress(content: Anthropic.Beta.Messages.BetaContentBlock[], onProgress?: (labels: string[]) => void) {
  if (!onProgress) return;
  const uses = content.flatMap((b) =>
    b.type === "tool_use" || b.type === "server_tool_use" ? [{ name: b.name, input: b.input }] : []
  );
  if (!uses.length) return;
  try {
    onProgress(roundLabels(uses));
  } catch { /* progress is best effort */ }
}

/** Tools that only read (their RPCs write nothing), so several in one round can run at once. */
export const READ_ONLY_TOOLS: ReadonlySet<string> = new Set([
  "query_area", "get_dashboard_summary", "list_reminders", "get_budget_status", "list_subscriptions",
  "search_all", "search_workouts", "list_friends", "person_history", "recall",
]);

/**
 * Runs of consecutive read-only calls in one round ("how did gym and money go this week?" asks for two
 * query_area calls). Each run can start together: no write sits between them, so the order can't matter.
 * Writes, proposals and the finish tool are never batched and still run one by one, in order.
 */
export function readBatches<T extends { name: string }>(uses: T[], finishName?: string): T[][] {
  const out: T[][] = [];
  let run: T[] = [];
  for (const use of uses) {
    if (READ_ONLY_TOOLS.has(use.name) && use.name !== finishName) {
      run.push(use);
      continue;
    }
    if (run.length) out.push(run);
    run = [];
  }
  if (run.length) out.push(run);
  return out;
}

/** Tool results past this size (e.g. a year of workouts with every set) are cut so a turn stays within context and cost. */
export const MAX_TOOL_RESULT_CHARS = 30_000;
export function clipResult(s: string): string {
  return s.length <= MAX_TOOL_RESULT_CHARS ? s
    : `${s.slice(0, MAX_TOOL_RESULT_CHARS)}… [cut: result too large; ask for a shorter date range or fewer rows]`;
}

type Block = Anthropic.Beta.Messages.BetaContentBlock;

/**
 * The reply text. Adjacent text blocks are one passage (citations split a sentence into blocks), so they
 * are joined directly; passages separated by tool blocks get a newline. A cited block ends with its
 * footnote markers ("[1][2]", matching `sources`); raw citation data never reaches the text.
 */
function textOf(content: Block[], sources: Source[] = []): string {
  const index = new Map(sources.map((s, i) => [urlKey(s.url), i + 1]));
  const passages: string[] = [];
  let current: string | null = null;
  let lastMarks = "";
  for (const b of content) {
    if (b.type !== "text") {
      if (current !== null) passages.push(current);
      current = null;
      lastMarks = "";
      continue;
    }
    let text = b.text;
    const nums = [...new Set((b.citations ?? []).flatMap((c) => {
      const n = c.type === "web_search_result_location" ? index.get(urlKey(c.url) ?? "") : undefined;
      return n ? [n] : [];
    }))].sort((x, y) => x - y);
    const marks = nums.map((n) => `[${n}]`).join("");
    if (marks && marks !== lastMarks) text = text.replace(/(\s*)$/, ` ${marks}$1`);
    if (marks) lastMarks = marks;
    current = (current ?? "") + text;
  }
  if (current !== null) passages.push(current);
  return passages.map((p) => p.trim()).filter(Boolean).join("\n").trim();
}

/** A dedupe key for a web URL (no fragment, no trailing slash), or null for anything but http(s). */
function urlKey(url: string): string | null {
  try {
    const u = new URL(url);
    if (u.protocol !== "https:" && u.protocol !== "http:") return null;
    u.hash = "";
    return u.toString().replace(/\/$/, "");
  } catch {
    return null;
  }
}

/**
 * The reply's web sources, deduped by URL: pages the final text cites (in citation order), then pages
 * read with web_fetch this turn. If nothing was cited or fetched, the first search results instead.
 */
export function collectSources(final: Block[], turn: Block[][]): Source[] {
  const out: Source[] = [];
  const seen = new Set<string>();
  const add = (url: string | null | undefined, title: string | null | undefined, cap = MAX_SOURCES) => {
    const key = url ? urlKey(url) : null;
    if (!key || seen.has(key) || out.length >= cap) return;
    seen.add(key);
    const t = (title ?? "").replace(/\s+/g, " ").trim().slice(0, 200);
    out.push({ title: t || new URL(key).hostname.replace(/^www\./, ""), url: key });
  };
  for (const b of final) {
    if (b.type !== "text") continue;
    for (const c of b.citations ?? []) if (c.type === "web_search_result_location") add(c.url, c.title);
  }
  for (const b of turn.flat()) {
    if (b.type === "web_fetch_tool_result" && b.content.type === "web_fetch_result") add(b.content.url, b.content.content.title);
  }
  if (out.length) return out;
  for (const b of turn.flat()) {
    if (b.type === "web_search_tool_result" && Array.isArray(b.content)) {
      for (const r of b.content) add(r.url, r.title, MAX_UNCITED_SOURCES);
    }
  }
  return out;
}

// Rebuild prior turns from stored ai_messages (text only, oldest first). Consecutive
// same-role rows (e.g. a turn that failed) are merged so roles alternate.
export function historyFrom(rows: { role: string; content: string | null }[]): MessageParam[] {
  const out: MessageParam[] = [];
  for (const row of rows) {
    if ((row.role !== "user" && row.role !== "assistant") || !row.content) continue;
    const last = out[out.length - 1];
    if (last && last.role === row.role) {
      last.content = `${last.content}\n\n${row.content}`;
    } else {
      out.push({ role: row.role, content: row.content });
    }
  }
  while (out.length && out[0].role !== "user") out.shift();
  return out;
}

export type ImageBlock = Anthropic.Beta.Messages.BetaImageBlockParam;
const IMAGE_TYPES = ["image/jpeg", "image/png", "image/webp", "image/gif"] as const;
/** Base64 length cap: about 3.7 MB of image, under Claude's 5 MB per-image limit. The app sends ~0.5 MB JPEGs. */
export const MAX_IMAGE_BASE64 = 5_000_000;
const BASE64_RE = /^[A-Za-z0-9+/]+={0,2}$/;

/**
 * An optional photo sent with a chat message: `{ media_type, data }` (base64, no data: prefix).
 * Returns null when none was sent, "invalid" for a wrong type, size or encoding.
 * Photos are not stored: only the message text (marked "[Photo]") is saved to the chat history.
 */
export function parseImage(v: unknown): ImageBlock | null | "invalid" {
  if (v === undefined || v === null) return null;
  if (typeof v !== "object") return "invalid";
  const { media_type, data } = v as { media_type?: unknown; data?: unknown };
  if (typeof media_type !== "string" || !(IMAGE_TYPES as readonly string[]).includes(media_type)) return "invalid";
  if (typeof data !== "string" || data.length < 16 || data.length > MAX_IMAGE_BASE64 || data.length % 4 !== 0 || !BASE64_RE.test(data)) {
    return "invalid";
  }
  return { type: "image", source: { type: "base64", media_type: media_type as typeof IMAGE_TYPES[number], data } };
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The chat a message belongs to: a uuid, null for the default chat (old messages, older apps), or "invalid". */
export function parseThreadId(v: unknown): string | null | "invalid" {
  if (v === undefined || v === null || v === "") return null;
  return typeof v === "string" && UUID_RE.test(v.trim()) ? v.trim().toLowerCase() : "invalid";
}

type Rows = { data: { role: string; content: string | null }[] | null; error: unknown };
/**
 * Prior turns of one chat. `query(filter)` reads ai_messages: "thread" = that thread only, "default" =
 * rows with no thread, "all" = no filter. Before the chat_threads migration is applied there is no
 * thread_id column, so the default chat falls back to reading everything (the old behaviour).
 */
export async function loadThreadHistory(threadId: string | null, query: (filter: "thread" | "default" | "all") => PromiseLike<Rows>) {
  if (threadId) return (await query("thread")).data ?? [];
  const scoped = await query("default");
  if (!scoped.error) return scoped.data ?? [];
  return (await query("all")).data ?? [];
}

/** Today's calendar / gym day from the phone (EventKit data is read on-device and sent per message only). */
/** 12,000 since AI round 3: the phone adds the next 3 weeks (events, reminders, shifts, jobs) after the original ~4,000
 *  characters, so an older server that still cut at 4,000 only loses the look-ahead. Same cap as AgentClient on iOS. */
export const MAX_DEVICE_CONTEXT_CHARS = 12000;
export function deviceBlock(context: unknown): string {
  return typeof context === "string" && context.trim()
    ? `\n\nFrom the phone: ${context.trim().slice(0, MAX_DEVICE_CONTEXT_CHARS)}`
    : "";
}

/** Saved memories for the user turn (empty when there are none). */
export function memoryBlock(memories: unknown): string {
  return typeof memories === "string" && memories.trim() ? `\n\nSaved memories (most important first):\n${memories.trim()}` : "";
}

/** The current time in UTC and in the user's own timezone, so "tomorrow at 6pm" resolves correctly. */
export function nowLine(timezone?: string | null, notifyMode?: string | null, now = new Date()) {
  let tz = timezone || "UTC";
  let local: string;
  try {
    local = now.toLocaleString("en-US", { timeZone: tz, weekday: "long", year: "numeric", month: "long", day: "numeric",
      hour: "numeric", minute: "2-digit", timeZoneName: "shortOffset" });
  } catch {
    tz = "UTC"; // unknown timezone name
    local = now.toUTCString();
  }
  return `Now: ${now.toISOString()} UTC; for the user it is ${local} (${tz}). Default notify mode ${notifyMode || "app"}. Write times with the user's UTC offset.`;
}

// Which Anthropic key to use: a plausible user key from the app header, else the server secret, else none.
export function pickApiKey(header: string | null, envKey: string | undefined): string | null {
  const k = header?.trim() ?? "";
  if (k.startsWith("sk-ant-") && k.length >= 20 && k.length <= 300 && !/\s/.test(k)) return k;
  return envKey?.trim() ? envKey : null;
}
