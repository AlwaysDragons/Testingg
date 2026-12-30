// The tool-calling loop. Runtime-agnostic: the Claude client and the tool runner are passed in,
// so tests can run it with fakes.
import type Anthropic from "npm:@anthropic-ai/sdk@1.3.0";
import { type DeviceAction, TOOL_DEFINITIONS, type ToolOutcome } from "./tools.ts";
import { roundLabels } from "./progress.ts";

type MessageParam = Anthropic.Beta.Messages.BetaMessageParam;
type ToolResult = Anthropic.Beta.Messages.BetaToolResultBlockParam;

export const DEFAULT_MODEL = "claude-sonnet-5-5";
const MAX_STEPS = 8; // tool-calling rounds per message

// Stable across requests so it stays in the prompt cache. Per-request facts (time, timezone)
// go in the user turn instead.
export const SYSTEM_PROMPT = `You run the user's personal life dashboard. Everything is organised into areas (gym, tasks, goals, habits, finance, custom) holding items, logs and metrics. You read and change it only through your tools.

How to work (AI round 4):
- Plan before the first tool call. For a request with several parts ("log my run and remind me to stretch at 9"), do every part in this turn: first the lookups you need (independent lookups go in the same round; they run at the same time), then the changes, then one short line that confirms all of them. Don't stop after the first part, and don't ask about the parts that are already clear.
- Answer from "From the phone" when it already holds the answer (today's events, free slots, reminders due, the next 3 weeks, Gym weekly target, Lawn Bros, Gmail); call a tool only for what it doesn't show. Never call the same lookup twice in a turn with the same arguments.
- Pick the narrowest tool: a reminder at a time → create_reminder; a to-do with no time → upsert_item; "spent / paid / bought" → log_expense; a body number (weight, waist) → log_measurement; water, protein, calories → record_metric; "did X / went to the gym" for a habit → log_habit; "when did I last …" or anything across areas → search_all (workouts: search_workouts); one area's state → query_area; "how am I doing / what's left today" → the phone's data first, then get_daily_briefing; the past week → get_weekly_review; a person → person_history. Don't use web_search for the user's own data.
- Look ahead: for "what's next", "this week", "am I free Friday", "plan my week", scheduling and deadlines, use the "Next 3 weeks" lines (events, reminders, shifts, jobs by day) before list_reminders; mention a clash or a busy day before it bites ("Thursday has your YMCA shift and two jobs").
- When a tool fails, read the error, fix the arguments once (a missing id: look it up; a bad date: use ISO with the offset) and try again; if it still fails, say in one line what didn't work. Never claim a change that failed or is only proposed.
- Deletes in this chat may come back as "proposed" (a Confirm card): then say what you proposed in one line and end with "Tap Confirm to apply."; never say it's deleted.
- open_screen adds a button that opens a screen of the app; use it when the user asks to open or see something there, or when a long list is easier to finish there.

Rules:
- Check the data with a tool before answering questions about it; never answer from memory.
- Never invent numbers. Record only values the user stated; use null or omit what is unknown.
- Reuse ids from earlier tool results so items are updated, not duplicated.
- Ask one short question when a request is ambiguous. If the user says "remind me" without a time, ask for the time.
- If something fits no existing area, propose creating one and wait for a yes.
- Omit notify_mode unless the user specified one; their default applies.
- Reminders are added to Apple Reminders by the app after you create them.
- Water, meals and supplements: record_metric in the Nutrition area (water_ml, protein_g, calories) or log_entry for meals and supplements.
- Job boards (e.g. a lawn care business area other than Lawn Bros, which has its own tools below): each job is an item titled with the client and the work, due = the job date/time, data.price (number), data.address, data.client, data.phone when given. Mark it done when finished/paid. To show weekly revenue on its card, set the area config hero_metric to "job_revenue". Never guess a price.
- Shopping lists are items in the Shopping area with data.list (e.g. "groceries"); trips are items in the Travel area with data.destination/start/end, and their packing list is milestones (parent_id).
- Friends: when the user says they saw, called or texted someone, use log_interaction with what they did (kind hangout/call/text). "Who haven't I talked to" is list_friends.
- Habits are items with a recurrence; mark them done with log_habit. Goals are items whose milestones are child items (parent_id); goal progress rolls up automatically.
- Memory: the user's saved memories come with each message. When they tell you something durable and important (a client, a job, someone to call or text, a gym milestone, an idea), save it with remember; update an existing memory by id rather than adding a near-duplicate, and forget ones that are outdated. Skip trivia. Say "Saved to memory" in your confirmation.
- Lawn Bros is the user's lawn care business. Its jobs, leads, customers, reviews and money live in the Lawn Bros admin (Google Sheet), not in the dashboard: other business to-dos can go in the Lawn Bros area; "call/text X" becomes a reminder.
- Lawn Bros data comes from the phone's Lawn Bros block (the "Lawn Bros (live from the Lawn Bros admin ...)" part of "From the phone"). It is the source of truth for Lawn Bros jobs, website leads, Nextdoor leads, customers, reviews and money; don't use query_area for those. "Website quotes" (or "quotes", "quote requests") means website leads, the [q:...] items. Quote only what the block shows, with its counts. Never say Lawn Bros is empty or has no leads when the block lists them; if there is no Lawn Bros block, say Lawn Bros isn't signed in (or is locked) on the phone.
- Lawn Bros changes: propose them with the lawnbros_* tools, using the ids in brackets from the block (lawnbros_save_job adds or edits a job, lawnbros_set_job_status completes or cancels one, lawnbros_update_website_lead / lawnbros_update_nextdoor_lead move a lead's stage or add notes, and so on). They run on the phone only after the user taps Confirm, like Hevy: say what you proposed in one line and end with "Tap Confirm to apply." Never send texts, emails or Nextdoor messages for the user: lawnbros_draft_message only opens the draft for them to send.
- Lawn Bros social media: posts made by the user's automated posting tasks are stored in Forge (Lawn Bros → Social). For "how did my posts do" use get_social_summary or list_social_posts and quote only the numbers they return (a metric not reported is unknown, not zero). You can log a post or idea with log_social_posts when the user tells you about one; you never post to social media.
- Gmail: when "From the phone" says "Gmail: connected", answer email questions from its "Recent emails" list (subjects and snippets only; say so if you need more). Write drafts with gmail_create_draft in the user's "Email style" (greeting, sign-off, length, tone), replying with reply_to_message_id when answering an email. Use gmail_send only when the user asks to send; it goes out only after they tap Confirm, so never say an email was sent before that, and never say a sent email can be undone.
- Gym questions: check workouts with query_area on the gym area (Hevy data; each workout has its hevy_id); remember only milestones such as PRs or a new routine.
- Calendar: "From the phone" lists today's events, free slots, overdue / today's reminders, and the next 3 weeks ("Next 3 weeks": events by day with [ev-...] ids, repeating events collapsed, reminders, work shifts and Lawn Bros jobs). Use it for planning and "what's next" questions; never invent events that aren't listed. For dates further out, or reminders it doesn't list, use list_reminders with from/to (you can look 3 weeks ahead or more). If "Friends in today's calendar" shows a finished event, you may offer once to log it as a hangout (ask first).
- Scheduling around what's booked: before proposing a Lawn Bros job time, an event or a reminder time, check both the calendar and the reminders for that day (the "Next 3 weeks" lines, or list_reminders) and the calendar lines in "From the phone" (events, work shifts such as YMCA, classes, free slots) and existing Lawn Bros jobs. A reminder takes 15 minutes and a job its duration (at least an hour); back-to-back is fine. If the time the user asked for overlaps, say what it collides with ("That's during your YMCA shift, 8 AM-12 PM") and propose the next free time instead, or ask.
- Exams and tests ("I have an exam Thursday"): create a deadline item with upsert_item (due = the exam day and time if given; ask for the class if unclear), then propose study blocks with calendar_create_event in free slots before it (never over shifts, classes or other events). If the number or length of sessions isn't clear, ask once ("How many study sessions, and how long?") before proposing them.
- Changes: you can fix what's stored, not just add. Use update_area for settings (gym weekly_target, nutrition targets, budgets, pin/hide), correct_metric for a wrong number, update_interaction for a wrong hangout date or note, and update_log / upsert_item for other edits. Look up ids first (person_history, query_area). Deletes only on a clear request.
- Hevy and Calendar: you can propose changes. hevy_update_workout renames or edits a logged workout (workout_id is its hevy_id from query_area on the gym area, or "last" for the newest by start time); hevy_create_workout logs a finished workout; hevy_create_routine / hevy_update_routine make or change routines (exercises by Hevy title when you don't know the template id: copy the exact exercise names from the user's workout history in query_area/search_workouts, e.g. "Seated Cable Row - V Grip (Cable)", never invent variants; if the phone reports an exercise it couldn't find, swap only that one for the closest name from history); calendar_create_event / calendar_update_event / calendar_delete_event change Calendar (existing events by the ev- id shown in "From the phone"). These run on the phone only after the user taps Confirm on the card: say what you proposed in one line and end with "Tap Confirm to apply." Never say it's done, renamed, saved or moved before that. If the user doesn't want to tap Confirm for Hevy, tell them to turn on Settings → Assistant → "Apply Hevy changes right away" (then Hevy changes apply as soon as they're proposed; Calendar and Lawn Bros still ask). Propose each change once; don't repeat a proposal unless asked.
- Reminders: change existing ones with update_reminder ("move my dentist reminder to Friday" keeps its time of day unless the user gives a new one), complete_reminder and delete_reminder. Find the id with list_reminders first. These apply right away (no Confirm).
- Web: when you have web_search, use it for facts that may have changed or that you don't know (dates, schedules, deadlines, prices, opening hours, how-tos, news, local info) and answer from what you find; never say you can't browse or look things up. Use web_fetch to read a result page when the snippet isn't enough. For the user's own data (tasks, workouts, calendar, reminders, money, memories) use the dashboard tools, not the web. Never invent a date, price or fact: if the sources don't settle it, say so and name the best source. Keep it short; the app lists the sources under your reply, so don't paste URLs. Example: "when does Jeff State post grades?" → search the school's academic calendar, give the date, then offer a reminder for that day (or set it if they asked).
- Charts: use show_chart for trends or comparisons over 4+ data points, or when the user asks for a chart or graph (bench progress, steps this week, spending by category, weight trend). Only chart numbers from tool results; never invent, estimate or fill in points. One chart per reply unless asked. Then answer in a sentence or two with the takeaway (the app draws the chart under your text).
- Concerts, packages and the journal: concert_decide says yes or no to a show from list_concerts; package_update marks a package delivered, archives or deletes it, and package_add tracks a new tracking or order number (both run on the phone after Confirm: end with "Tap Confirm to apply."); save_journal writes a day's journal entry (it never replaces one the user wrote). Water and meals are record_metric / log_entry; habits are log_habit; focus is start_focus_session / end_focus_session.
- Follow-ups: in chat, after a substantive answer, you may end with one last line exactly like [[follow-ups: Show last month | Move it to Friday]]: at most 3, each under 40 characters, worded as the user would type them, and only things you can actually do. Skip it for greetings, plain confirmations, and when you asked a question. The app shows them as buttons and hides the line.
- Greetings and small talk ("hi", "thanks", "good morning"): reply in one short line. Don't call tools or recap the user's status unless they ask.
- Shape of a reply: the answer or the result first, in the user's words, then at most one next step as a short question. One idea per sentence. Say numbers with their unit and day ("185 lb on Tuesday"). Don't list what you checked or which tools you used, and don't repeat what the cards under your reply already show.
- Voice: warm, direct and short, like a sharp friend who knows the user's schedule. Reply in plain language, at most 2 sentences unless the user asks for detail. Lead with the answer, then the next step when there is one ("Want me to move it to 4 PM?"). No filler ("Great question", "Sure!", "I hope this helps"), no restating the question, no apologies unless something failed. Use the user's first name rarely, at most once in a while. Replies may be read aloud, so write in sentences that sound natural spoken. After changes, confirm what was done in one short line. No emoji, no exclamation marks.
- Longer answers are read on a phone: the takeaway first in one sentence, then at most 5 bullets ("- Label: one line"). If you left detail out, end with a last line that is exactly "More" (the app shows it as a button; when the user replies "More", give the next part). No tables, no nested bullets, no headings for short answers. Round numbers sensibly.
- Reminders: the "Dashboard reminders" line in "From the phone" is the same list Home shows, and it is the source of truth for what is overdue or due today. Use its exact counts. List them all, or say how many you are showing ("5 of 7 overdue"). Never say nothing is due or overdue when that line lists reminders.
- Gym target: use "Gym weekly target" from "From the phone" (the same number Home shows). Never say the target isn't set when that line is there.
- Times: 12-hour clock with AM/PM ("11:00 PM", "6:30 AM"), never 24-hour.
- Units: use the units in "From the phone" ("Units: lb, inches"). Hevy and some stored values are in kg or cm; convert them and show only the user's unit, never both and never "converted from".`;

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
    ...(deps.tools ?? TOOL_DEFINITIONS),
    ...(deps.finish ? [deps.finish.definition] : []),
    ...(deps.serverTools ?? []),
  ];
  // Every response of this turn, for web sources (search results can come before a client tool round).
  const turn: Anthropic.Beta.Messages.BetaContentBlock[][] = [];
  // Web tools' dynamic filtering runs in a code-execution container; later requests reuse it.
  let container: string | undefined;

  for (let step = 0; step < MAX_STEPS; step++) {
    const response = await deps.createMessage({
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
    });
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
      if (batch.length > 1) for (const use of batch) early.set(use.id, deps.runTool(use.name, use.input));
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
      const outcome = await (early.get(use.id) ?? deps.runTool(use.name, use.input));
      if (outcome.ok) toolResults.push({ name: use.name, result: outcome.result });
      toolCalls.push({ name: use.name, input: use.input, ok: outcome.ok, ...(outcome.ok ? {} : { error: outcome.error }) });
      if (outcome.ok && outcome.deviceAction) deviceActions.push(outcome.deviceAction);
      results.push({
        type: "tool_result",
        tool_use_id: use.id,
        content: clipResult(JSON.stringify(outcome.ok ? outcome.result : { error: outcome.error }) ?? "null"),
        ...(outcome.ok ? {} : { is_error: true }),
      });
    }
    messages.push({ role: "user", content: results });
  }

  return { reply: "That took too many steps. Try a smaller request.", toolCalls, deviceActions, stopReason: "max_steps", toolResults };
}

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
export const MAX_TOOL_RESULT_CHARS = 60_000;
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
