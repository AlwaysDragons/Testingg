// Task modes: one-shot jobs the app asks for (daily briefing, ...). Each has its own instructions,
// a narrower tool list and a schema-validated finish tool that returns a structured result.
// Task runs are not saved to the chat history.
import { z } from "npm:zod@4.6.7";
import type { FinishTool } from "./agent.ts";
import { stripPatterns, TOOL_DEFINITIONS, type ToolName } from "./tools.ts";

export const READ_ONLY_TOOLS: ToolName[] = [
  "query_area", "get_dashboard_summary", "get_daily_briefing", "list_reminders", "get_weekly_review", "get_day_digest", "get_streaks",
  "get_budget_status", "list_subscriptions", "get_insights", "search_all", "search_workouts",
  "list_upcoming_birthdays", "list_friends", "person_history",
];

// deno-lint-ignore no-explicit-any
type Db = any;

/** What a task can do after it finishes (e.g. mark the capture sorted). Its return value is sent as `result`. */
export type AfterTask = (ctx: {
  result: unknown;
  toolResults: { name: string; result: unknown }[];
  params: Record<string, unknown>;
  db: Db;
}) => Promise<unknown>;

export type Task = {
  /** Appended to the base system prompt. */
  instructions: string;
  /** The user turn, built from the request's params. */
  prompt: (params: Record<string, unknown>) => string;
  tools: ToolName[];
  finish: FinishTool;
  effort?: "low" | "medium" | "high";
  after?: AfterTask;
  /** An error code when the request's params can't make a run (checked before calling Claude). */
  check?: (params: Record<string, unknown>) => string | null;
};

/** Rows a task created, from its tool results (for undo). Updates of existing rows are not included. */
export function createdRows(toolResults: { name: string; result: unknown }[]) {
  const out: { table: string; id: string }[] = [];
  for (const { result } of toolResults) {
    // deno-lint-ignore no-explicit-any
    const r = result as any;
    if (r?.action === "created" && r.item?.id) out.push({ table: "items", id: r.item.id });
    else if (r?.action === "created" && r.reminder?.id) out.push({ table: "reminders", id: r.reminder.id });
    else if (r?.action === "created" && r.area?.id) out.push({ table: "areas", id: r.area.id });
    else if (r?.action === "logged" && r.log?.id) out.push({ table: "logs", id: r.log.id });
    else if (r?.action === "recorded" && r.metric?.id) out.push({ table: "metrics", id: r.metric.id });
    else if (r?.action === "food_logged" && Array.isArray(r.rows)) {
      for (const row of r.rows) if ((row?.table === "logs" || row?.table === "metrics") && typeof row.id === "string") out.push(row);
    }
    else if (r?.action === "logged" && r.interaction?.id) {
      out.push({ table: "interactions", id: r.interaction.id });
      if (r.person_created && r.person?.id) out.push({ table: "people", id: r.person.id });
    } else if (r?.action === "saved" && r.memory?.id) out.push({ table: "memories", id: r.memory.id });
  }
  return out;
}

function finishTool<S extends z.ZodType>(name: string, description: string, schema: S): FinishTool {
  // Same as the regular tools: `format` instead of zod's long uuid/date-time regexes (zod still validates).
  const { $schema: _ignored, ...input_schema } = stripPatterns(z.toJSONSchema(schema, { io: "input" })) as Record<string, unknown>;
  return {
    definition: { name, description, input_schema: { type: "object", ...input_schema } },
    validate: (input) => {
      const r = schema.safeParse(input);
      return r.success ? { ok: true, value: r.data } : { ok: false, error: `invalid_arguments: ${z.prettifyError(r.error)}` };
    },
  };
}

export const TASKS: Record<string, Task> = {
  briefing: {
    instructions: `Task: write the user's daily briefing. Call get_daily_briefing (and get_dashboard_summary or list_friends if useful), then call submit_briefing.
- Time: use the user's local time from the "Now:" line. Never mention an event that has already ended, and never say "before" a time that has passed; after the day's last event, talk about the rest of today or tomorrow.
- Gym: use the phone's "Gym:" line for today's workout exactly (it is picked from Hevy history); never name a different split.
- line: one calm sentence, at most 90 characters: the single most useful thing about today (what's due, what's behind, or a streak). No greeting.
  Home already lists the next event, reminders and gym day under it with live numbers, so give the takeaway in words (e.g. "Clear the Lawn Bros quotes before your shift").
- Never write counts or due times in line/detail; the app shows them (workouts this week, reminders, overdue, due times are drawn live under the briefing). Give wording only, e.g. "Clear the Lawn Bros quotes first" not "2 quotes due at 3 PM". Times of events are fine in 12-hour format (3 PM).
- Late at night (the phone's time is between 12 and 5 AM): no workout or productivity push; point to tomorrow's first event or rest.
- detail: up to 4 short lines, each "- Label: text" with a one-word label (Calendar, Overdue, Reminders, Gym, Lawn Bros, Friends, Yesterday) and at most 60 characters of text, only facts from the tools or the device. Times in 12-hour format ("8-11 AM", not "08:00-11:00"). Name the 2 most important overdue items (no count). Skip empty facts like "nothing logged yesterday". Omit detail if nothing to add.
- Never write counts or due times in line/detail; the app shows them. Use no other numbers either unless they appear in tool results or the phone context.`,
    prompt: (p) => `Write today's briefing.${typeof p.device_context === "string" ? `\nFrom the phone: ${p.device_context}` : ""}`,
    tools: READ_ONLY_TOOLS,
    finish: finishTool("submit_briefing", "Return the finished briefing.", z.strictObject({
      line: z.string().trim().min(1).max(160),
      detail: z.string().trim().max(1200).optional(),
    })),
    effort: "low",
  },
};

/** The optional area hint for a capture (the area the user tapped): one line of 1-60 characters, else null. */
export function captureArea(p: Record<string, unknown>): string | null {
  if (typeof p.area !== "string") return null;
  const a = p.area.trim();
  // deno-lint-ignore no-control-regex
  return a.length >= 1 && a.length <= 60 && !/[\u0000-\u001f\u007f]/.test(a) ? a : null;
}

const WRITE_TOOLS: ToolName[] = ["create_area", "upsert_item", "log_entry", "record_metric", "create_reminder", "log_expense", "log_interaction", "remember"];

TASKS.capture = {
  instructions: `Task: sort one quick capture into the right place, then call finish_capture.
- Decide what it is: a task (upsert_item), a reminder (create_reminder; only if it has a time, otherwise make it a task with a due date if one is given), an expense (log_expense with the amount and a category), a number to track (record_metric), a hangout or call with a friend (log_interaction), a fact or idea worth remembering (remember), or a note (log_entry).
- Use an existing area when one fits (check get_dashboard_summary). Only create an area if nothing fits and the capture clearly starts something new.
- Never invent amounts, dates or times. If it's too unclear to sort, call finish_capture with kind "unsorted".
- If the user picked an area ("File in area: ..."), put it in that area (create it only if it doesn't exist) and report that area name. If it's unclear what it is, log it there as a note instead of "unsorted".
- summary: at most 8 words, e.g. "Task in Home: buy milk".`,
  prompt: (p) => {
    const area = captureArea(p);
    return `Capture (${String(p.source ?? "text")}): ${String(p.text ?? "").trim()}${area ? `\nFile in area: ${area}` : ""}`;
  },
  // Nothing to sort: don't spend a Claude run (and possibly create rows) on an empty capture.
  check: (p) => {
    if (!(typeof p.text === "string" && p.text.trim())) return "text_required";
    return p.area === undefined || p.area === null || captureArea(p) ? null : "area_invalid";
  },
  tools: [...READ_ONLY_TOOLS, ...WRITE_TOOLS],
  finish: finishTool("finish_capture", "Report where the capture landed.", z.strictObject({
    kind: z.enum(["task", "reminder", "expense", "metric", "note", "hangout", "memory", "unsorted"]),
    area: z.string().max(60).optional().describe("Area name it went to"),
    item_id: z.uuid().optional(),
    summary: z.string().trim().min(1).max(120),
  })),
  effort: "low",
  after: async ({ result, toolResults, params, db }) => {
    // deno-lint-ignore no-explicit-any
    const r = result as any;
    const created = createdRows(toolResults);
    const id = typeof params.capture_id === "string" ? params.capture_id : null;
    let areaId: string | null = null;
    if (r.area) {
      // Exact, case-insensitive name match: escape LIKE wildcards in the area name.
      const name = String(r.area).replace(/[\\%_]/g, (c) => `\\${c}`);
      const { data } = await db.from("areas").select("id").ilike("name", name).limit(1);
      areaId = data?.[0]?.id ?? null;
    }
    const sorted = r.kind !== "unsorted" && created.length > 0;
    if (id) {
      await db.from("captures").update({
        status: sorted ? "sorted" : "inbox",
        routed_area_id: sorted ? areaId : null,
        routed_item_id: sorted ? (r.item_id ?? created.find((c) => c.table === "items")?.id ?? null) : null,
        data: { created, kind: r.kind, summary: r.summary },
      }).eq("id", id);
    }
    return { ...r, sorted, area_id: areaId, created };
  },
};

TASKS.weekly_review = {
  instructions: `Task: write the user's weekly review. Call get_weekly_review (pass week_start if given), then call submit_review.
- summary: 2 sentences max on how the week went.
- wins / misses: short phrases, only from completed / missed items, habit days and metrics in the tool result. Up to 5 each.
  Start each with its area name and a colon, e.g. "Gym: 3 of 4 workouts" or "Lawn Bros: 2 overdue jobs", so the week reads area by area. Cover each active area at most once per list.
- focus: one sentence suggesting next week's focus.
- suggestions: up to 5 concrete items for next week, each with an existing area name and a short title. Only suggest; don't create anything.
- areas: the same week grouped by area, one entry per active area that had something to report (up to 8), using the area's exact name.
  Each has wins and misses (up to 3 each, short phrases without the area prefix) and next: one short next step for that area. Leave a list empty rather than pad it.
- Never invent numbers; quote only what the tool returned.`,
  prompt: (p) => `Weekly review${typeof p.week_start === "string" ? ` for the week starting ${p.week_start}` : ""}.`,
  tools: READ_ONLY_TOOLS,
  finish: finishTool("submit_review", "Return the weekly review.", z.strictObject({
    summary: z.string().trim().min(1).max(400),
    wins: z.array(z.string().max(120)).max(5),
    misses: z.array(z.string().max(120)).max(5),
    focus: z.string().trim().max(240),
    suggestions: z.array(z.strictObject({ area: z.string().max(60), title: z.string().trim().min(1).max(120) })).max(5),
    // Optional so older prompts/results still validate; older apps ignore it.
    areas: z.array(z.strictObject({
      area: z.string().trim().min(1).max(60),
      wins: z.array(z.string().trim().min(1).max(120)).max(3),
      misses: z.array(z.string().trim().min(1).max(120)).max(3),
      next: z.string().trim().max(160),
    })).max(8).optional(),
  })),
  effort: "medium",
};

TASKS.journal = {
  instructions: `Task: write the user's journal entry for one day. Call get_day_digest for that date, then call submit_journal.
- content: first person, past tense, 3-6 short sentences, plain and warm, no headings or emoji. Mention what got done, workouts, how they felt (check-ins) and anything logged. Use only facts from the digest; if the day is empty, say it was a quiet day in one sentence.`,
  prompt: (p) => `Journal for ${isoDate(p.date) ?? "today"}.`,
  tools: ["get_day_digest"],
  finish: finishTool("submit_journal", "Return the journal entry.", z.strictObject({
    content: z.string().trim().min(1).max(2000),
  })),
  effort: "low",
  after: async ({ result, toolResults, params, db }) => {
    // deno-lint-ignore no-explicit-any
    const r = result as any;
    // The day the digest covered (the user's local today when no date was sent), never the server's UTC date.
    const digest = toolResults.findLast((t) => t.name === "get_day_digest")?.result as { date?: unknown } | undefined;
    let date = isoDate(params.date) ?? isoDate(digest?.date);
    if (!date) {
      const { data: ctx } = await db.rpc("ai_get_context", {});
      date = isoDate(String(ctx?.local_time ?? "").slice(0, 10));
    }
    // Still nothing → null, and the DB uses today in the user's timezone.
    const { data } = await db.rpc("ai_save_journal", { p_date: date ?? null, p_content: r.content });
    return { content: r.content, saved: data?.action === "saved" };
  },
};

TASKS.plan_day = {
  instructions: `Task: draft a time-blocked plan for the rest of the user's day, then call submit_plan.
- Use get_daily_briefing and query_area to see what's due and important.
- Place blocks only inside the free slots the device sent; never overlap calendar events. Leave short breaks.
- Prefer overdue and high-priority items; use the item's title and pass item_id when a block is for an item.
- start/end: ISO 8601 with the user's timezone offset. Up to 8 blocks. note: one short sentence, optional.
- This is a draft: the user approves before anything is written to their calendar.`,
  prompt: (p) => `Plan my day.\n${typeof p.device_context === "string" ? p.device_context : "No calendar data."}`,
  tools: READ_ONLY_TOOLS,
  finish: finishTool("submit_plan", "Return the drafted plan.", z.strictObject({
    blocks: z.array(z.strictObject({
      title: z.string().trim().min(1).max(120),
      start: z.iso.datetime({ offset: true }),
      end: z.iso.datetime({ offset: true }),
      item_id: z.uuid().optional(),
    }).refine((b) => Date.parse(b.end) > Date.parse(b.start), { message: "end must be after start" })).max(8)
      .refine((bs) => {
        // The app writes these to the calendar as-is: blocks must not overlap each other.
        const sorted = bs.map((b) => [Date.parse(b.start), Date.parse(b.end)]).sort((a, b) => a[0] - b[0]);
        return sorted.every(([start], i) => i === 0 || start >= sorted[i - 1][1]);
      }, { message: "blocks must not overlap" }),
    note: z.string().max(240).optional(),
  })),
  effort: "medium",
};

TASKS.next_action = {
  instructions: `Task: answer "What should I do now?". Look at what's due or overdue (get_daily_briefing), habits left (get_streaks) and today's latest check-in energy (in the briefing), plus the calendar gap the device sent. Then call submit_next.
- action: the single best next thing that fits the time until the next event and the user's energy (low energy → something small or a habit). Include item_id when it's an existing item, and minutes (how long it takes).
- alternates: exactly 2 other options, same shape.
- why: one short sentence. Never invent items; only use items from the tools.`,
  prompt: (p) => `What should I do now?\n${typeof p.device_context === "string" ? p.device_context : ""}`,
  tools: READ_ONLY_TOOLS,
  finish: finishTool("submit_next", "Return the suggestion.", z.strictObject({
    action: z.strictObject({ title: z.string().trim().min(1).max(120), item_id: z.uuid().optional(), area: z.string().max(60).optional(), minutes: z.number().int().min(1).max(480).optional() }),
    alternates: z.array(z.strictObject({ title: z.string().trim().min(1).max(120), item_id: z.uuid().optional(), area: z.string().max(60).optional(), minutes: z.number().int().min(1).max(480).optional() })).max(2),
    why: z.string().trim().max(200),
  })),
  effort: "low",
};

/** A YYYY-MM-DD string, or null for anything else (task params come straight from the request). */
export function isoDate(v: unknown): string | null {
  if (typeof v !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return null;
  const d = new Date(`${v}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v ? v : null;
}

/** The task for a request's mode; only TASKS' own entries (not "constructor", "__proto__", ...). */
export function taskFor(mode: string): Task | undefined {
  return Object.hasOwn(TASKS, mode) ? TASKS[mode] : undefined;
}

export function toolsFor(task: Task) {
  return TOOL_DEFINITIONS.filter((t) => (task.tools as string[]).includes(t.name));
}
