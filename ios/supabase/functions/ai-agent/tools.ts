// Tool definitions for the ai-agent Edge Function.
// One zod schema per tool is the single source of truth: it produces the JSON Schema Claude sees
// and validates Claude's arguments before anything touches the database.
import { z } from "npm:zod@4.6.7";
// Lawn Bros social (posting tasks report through the MCP connector): its own file, spread into TOOLS below.
import { SOCIAL_TOOLS } from "./social_tools.ts";
// Lawn Bros job photos (before / after, quote photos): list with signed URLs, mark saved to the computer.
import { JOB_PHOTO_TOOLS, type ToolExtras } from "./job_photos_tools.ts";
export type { ToolExtras } from "./job_photos_tools.ts";
import { CONCERT_TOOLS } from "./concerts.ts";
// AI round 3: charts in chat (chat only) and app areas the assistant can now change (concerts, packages, journal).
import { CHART_TOOLS } from "./chart_tool.ts";
import { type AppActionType, APP_TOOLS } from "./app_tools.ts";
// AI round 4: buttons under a reply that open a screen of the app (chat only).
import { SCREEN_TOOLS } from "./screen_tool.ts";
// Nutrition: log what the user ate with estimated calories / macros (food_estimate.ts + food_log.ts).
import { LOG_FOOD_DESCRIPTION, logFoodSchema, runLogFood } from "./food_log.ts";

// Strict RFC 3339 (real calendar date, an offset or Z), but also the ISO 8601 forms Postgres reads the same way:
// no seconds (09:00+01:00) and offsets without a colon or minutes (+0100, +01). A time without an offset is refused.
const isoDateTime = z.iso.datetime({ offset: true });
export const normalizeDateTime = (v: string) =>
  v.replace(/^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2})(?=Z|[+-])/i, "$1:00")
    .replace(/([+-]\d{2})(\d{2})$/, "$1:$2")
    .replace(/(T[\d:.]+[+-]\d{2})$/, "$1:00");
const dateTime = z.string()
  .refine((v) => isoDateTime.safeParse(normalizeDateTime(v)).success, { message: "Use ISO 8601 with a timezone offset" })
  .meta({ format: "date-time" })
  .describe("ISO 8601 with timezone offset, e.g. 2026-10-27T09:00:00+01:00");
const areaRef = z.string().min(1).describe("Area name (case-insensitive) or id");
const uuid = z.uuid();
const priorities = { none: 0, low: 1, medium: 2, high: 3 } as const;
const notifyMode = z.enum(["app", "reminders_app", "none"]);
// Area config keys the app reads are type-checked (null removes a key); other keys pass through.
const posNum = z.number().positive().max(1e9).nullable();
const areaConfig = z.object({
  weekly_target: z.int().min(1).max(14).nullable().optional(),
  targets: z.strictObject({ protein_g: posNum.optional(), calories: posNum.optional(), water_ml: posNum.optional() }).nullable().optional(),
  supplements: z.array(z.string().trim().min(1).max(60)).max(30).nullable().optional(),
  hero_metric: z.string().trim().min(1).max(60).nullable().optional(),
  monthly_budget: posNum.optional(),
  budgets: z.record(z.string().min(1).max(60), posNum).nullable().optional(),
  currency: z.string().regex(/^[A-Z]{3}$/).nullable().optional(),
}).catchall(z.unknown());

// A database call: the Postgres function name and its named arguments.
export type Rpc = { fn: string; args: Record<string, unknown> };
// Something the app must do on-device (EventKit writes never happen server-side).
// Reminder actions mirror a row the tool already wrote. Hevy and Calendar actions are proposals: nothing is written
// here, and the app runs them only after the user taps Confirm on the card (the Hevy key never leaves the phone).
export type ConfirmActionType = "hevy.workout.update" | "hevy.workout.create" | "hevy.routine.upsert" | "calendar.event.upsert" | "calendar.event.delete"
  | LawnBrosActionType | GmailActionType | AppActionType | "dashboard.delete";
// Gmail (the user's own Google account, signed in on the phone; tokens never leave it). A draft is saved, or an email
// sent, only after Confirm on the card; sending is its own card and can't be undone.
export type GmailActionType = "gmail.draft.create" | "gmail.send";
// Lawn Bros (the user's lawn care business; its data lives in the Lawn Bros Google Sheet backend, never in this database).
// The phone runs these with the Lawn Bros app's own saves after Confirm. Messages are only ever opened prefilled, never sent.
export type LawnBrosActionType =
  | "lawnbros.job.upsert" | "lawnbros.job.status" | "lawnbros.job.delete" | "lawnbros.job.repeat" | "lawnbros.jobs.mark_past_done"
  | "lawnbros.quote.add" | "lawnbros.quote.update" | "lawnbros.quote.delete"
  | "lawnbros.lead.stage" | "lawnbros.lead.delete" | "lawnbros.lead.test"
  | "lawnbros.customer.one_time" | "lawnbros.review.upsert" | "lawnbros.review.delete" | "lawnbros.goal.set"
  | "lawnbros.draft_message";
export type ConfirmAction = {
  type: ConfirmActionType;
  /** Unique per proposal, so the app tracks Confirm / Cancel / Undo for each card. */
  id: string;
  needs_confirmation: true;
  /** One line for the card, e.g. 'Rename your last Hevy workout to "Onelife day 31"'. */
  summary: string;
  /** The validated tool arguments (snake_case keys, times normalized to ISO 8601 with an offset). */
  payload: Record<string, unknown>;  /** "Apply edits without asking" (auto_apply.ts): the phone runs this edit without the Confirm card. */
  auto_apply?: true;
};
export type DeviceAction = { type: "reminder.upsert" | "reminder.delete"; reminder: unknown } | ConfirmAction;

// A device-only tool: validates its arguments and proposes an action instead of calling the database.
type Proposal = { type: ConfirmActionType; summary: string; payload: Record<string, unknown> };

type ToolSpec<S extends z.ZodType> = {
  description: string;
  schema: S;
  toRpc?: (input: z.infer<S>) => Rpc;
  deviceAction?: (result: any) => DeviceAction | null;
  /** Device-only tools (Hevy, Calendar): no database call; the app asks the user to confirm. */
  propose?: (input: z.infer<S>) => Proposal;
  /** No database call and no phone action: the validated result goes straight back (show_chart). */
  local?: (input: z.infer<S>) => unknown;
  /** Runs on the database result before it goes back (signed URLs for private job photos). */
  after?: (result: unknown, extras: ToolExtras) => Promise<unknown>;
  /** Several steps of its own (estimate, then write as the user): log_food. Errors become a failed outcome. */
  run?: (input: z.infer<S>, rpc: RpcCall, extras: ToolExtras) => Promise<unknown>;
};
type RpcCall = (fn: string, args: Record<string, unknown>) => PromiseLike<{ data: unknown; error: { message: string } | null }>;

const tool = <S extends z.ZodType>(spec: ToolSpec<S>) => spec;

// Reminder results carry the row; the app mirrors it into Apple Reminders.
const reminderAction = (result: any): DeviceAction | null =>
  result?.reminder
    ? { type: result.action === "deleted" || result.action === "pending_delete" ? "reminder.delete" : "reminder.upsert", reminder: result.reminder }
    : null;

// ---- Hevy and Calendar proposals (run on the phone after Confirm) ----
const quoted = (s: string) => `"${s.length > 60 ? s.slice(0, 59).trimEnd() + "…" : s}"`;
const plural = (n: number, w: string) => `${n} ${w}${n === 1 ? "" : "s"}`;
/** Drops undefined keys and normalizes times, so the payload is exactly what the user confirms. */
const payloadOf = (input: Record<string, unknown>, timeKeys: string[] = []) =>
  Object.fromEntries(Object.entries(input).filter(([, v]) => v !== undefined)
    .map(([k, v]) => [k, timeKeys.includes(k) && typeof v === "string" ? normalizeDateTime(v) : v]));
const timeOrder = (a?: string | null, b?: string | null) =>
  !a || !b || Date.parse(normalizeDateTime(b)) > Date.parse(normalizeDateTime(a));

// Hevy ids are opaque strings (UUIDs today); "last" means the newest workout by start time.
const hevyRef = z.string().trim().min(1).max(64).regex(/^(last|[A-Za-z0-9_-]{4,64})$/, { message: "Use \"last\" or the workout's hevy_id" })
  .describe("hevy_id from query_area, or \"last\" for the newest workout");
const hevySetType = z.enum(["warmup", "normal", "failure", "dropset"]);
const nonNeg = z.number().finite().nonnegative().max(100_000).nullable().optional();
// Hevy accepts RPE 6-10 in half steps.
const rpe = z.number().min(6).max(10).refine((v) => Number.isInteger(v * 2), { message: "RPE in half steps, 6-10" }).nullable().optional();
const hevySet = z.strictObject({
  type: hevySetType.default("normal"),
  weight_kg: nonNeg.describe("kg (convert lb: lb / 2.2046)"),
  reps: z.int().min(0).max(1000).nullable().optional(),
  distance_meters: nonNeg,
  duration_seconds: nonNeg,
  rpe,
});
// An exercise is named by its Hevy template id, or by title (the phone matches it to your Hevy exercise library).
const exerciseRef = {
  exercise_template_id: z.string().trim().min(1).max(64).optional(),
  title: z.string().trim().min(1).max(120).optional().describe("Exercise name as in Hevy, e.g. Bench Press (Barbell); used when the template id is unknown"),
  superset_id: z.int().min(0).max(100).nullable().optional(),
  notes: z.string().max(2000).optional(),
};
const hasExercise = (e: { exercise_template_id?: string; title?: string }) => Boolean(e.exercise_template_id || e.title);
const workoutExercise = z.strictObject({ ...exerciseRef, sets: z.array(hevySet).min(1).max(50) })
  .refine(hasExercise, { message: "Pass exercise_template_id or title" });
const routineSet = hevySet.omit({ rpe: true });
const routineExercise = z.strictObject({
  ...exerciseRef,
  rest_seconds: z.int().min(0).max(3600).nullable().optional(),
  sets: z.array(routineSet).min(1).max(50),
}).refine(hasExercise, { message: "Pass exercise_template_id or title" });

// Calendar events from "From the phone" carry short ids like ev-3fa9c1 (the app maps them back to EventKit).
const eventRef = z.string().trim().regex(/^ev-[0-9a-f]{6,8}$/, { message: "Use the event id from \"From the phone\", e.g. ev-3fa9c1" })
  .describe("The [ev-...] id shown with the event in \"From the phone\"");
const eventFields = {
  title: z.string().trim().min(1).max(200).optional(),
  start: dateTime.optional(),
  end: dateTime.optional(),
  all_day: z.boolean().optional(),
  location: z.string().max(300).nullable().optional().describe("null clears it"),
  notes: z.string().max(2000).nullable().optional().describe("null clears them"),
  calendar: z.string().trim().min(1).max(100).optional().describe("Calendar name; omit for the default calendar"),
};


// ---- Lawn Bros (device-only: ids come from the "Lawn Bros" block in "From the phone") ----
const lbJobId = z.string().trim().regex(/^[A-Za-z0-9_.-]{1,64}$/, { message: "Use the job id shown in brackets, e.g. job_1734567890123" })
  .describe("Job id from the Lawn Bros block, e.g. job_1734567890123");
const lbQuoteId = z.string().trim().min(1).max(120).regex(/^(q:)?[^\s\[\]]+$/, { message: "Use the [q:...] id of the website lead" })
  .describe("Website lead id from the Lawn Bros block ([q:...]; the q: prefix is optional)");
const lbLeadKey = z.string().trim().min(1).max(200).regex(/^(nd:)?[^\[\]]+$/, { message: "Use the [nd:...] key of the Nextdoor lead" })
  .describe("Nextdoor lead key from the Lawn Bros block ([nd:...]; the nd: prefix is optional)");
const lbStage = z.enum(["new", "contacted", "quoted", "won", "lost"]).describe("Pipeline stage (won = booked, lost = dead / not a fit)");
const lbDay = z.iso.date().describe("YYYY-MM-DD");
const lbTime = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, { message: "Use 24-hour HH:mm, e.g. 14:30" }).describe("24-hour HH:mm, e.g. 14:30");
const lbMoney = z.number().finite().min(0).max(100_000);
const lbText = (max: number) => z.string().trim().max(max);
const lbCrew = z.enum(["raoul", "braden", "ryder"]);
const lbName = (i: { current_customer?: string; customer?: string }) => i.current_customer || i.customer;
const lbStageWords: Record<string, string> = { new: "New", contacted: "Contacted", quoted: "Quoted", won: "Won (booked)", lost: "Lost" };
const lbJobFields = {
  customer: lbText(120).min(1).optional(),
  phone: lbText(40).optional(),
  address: lbText(200).optional(),
  service: lbText(80).min(1).optional().describe("e.g. Lawn Mowing, Leaf Removal, Gutter Cleaning"),
  date: lbDay.optional(),
  time: lbTime.optional(),
  price: lbMoney.optional().describe("Dollars; only a price the user stated"),
  cost: lbMoney.optional(),
  duration_minutes: z.int().min(5).max(24 * 60).optional(),
  notes: lbText(2000).optional(),
  assigned: z.array(lbCrew).max(3).optional().describe("Crew; omit for the signed-in member"),
};
/** "Sat, Dec 27 9:30 AM" (12-hour, like every time the user sees). */
const lbWhen = (i: { date?: string; time?: string }) => {
  const day = i.date && new Date(`${i.date}T12:00:00Z`).toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric", timeZone: "UTC" });
  let time = "";
  if (i.time) {
    const [h, m] = i.time.split(":").map(Number);
    time = `${h % 12 || 12}${m ? `:${String(m).padStart(2, "0")}` : ""} ${h < 12 ? "AM" : "PM"}`;
  }
  return [day, time].filter(Boolean).join(" ");
};

// ---- Gmail (device-only: the phone saves the draft or sends after Confirm) ----
const gmailAddress = z.string().trim().max(320).refine((v) => /^[^\s@<>,;]+@[^\s@<>,;]+\.[^\s@<>,;]+$/.test(v) || /^[^<>@,;]{1,100}<[^\s@<>,;]+@[^\s@<>,;]+\.[^\s@<>,;]+>$/.test(v), {
  message: "Use an email address (name@example.com or Name <name@example.com>)",
});
const gmailMessageId = z.string().trim().regex(/^[A-Za-z0-9]{6,64}$/, { message: "Use the Gmail message id from Recent emails (the m: id, without m:)" });
const gmailFields = {
  to: z.array(gmailAddress).min(1).max(20).optional().describe("Recipients; leave out for a reply to go back to the sender"),
  cc: z.array(gmailAddress).max(20).optional(),
  subject: z.string().trim().max(300).optional().describe("Leave out for a reply (Re: the original subject)"),
  body: z.string().trim().min(1).max(20000).describe("Plain text, written in the user's email style"),
  reply_to_message_id: gmailMessageId.optional().describe("Reply in that email's thread (id from Recent emails)"),
  to_name: z.string().trim().max(120).optional().describe("Who it's for, shown on the card"),
};
const gmailWho = (i: { to?: string[]; to_name?: string; reply_to_message_id?: string }) =>
  i.to_name || (i.to?.length ? i.to.join(", ") : i.reply_to_message_id ? "the sender" : "");
const gmailComplete = (i: { to?: string[]; subject?: string; reply_to_message_id?: string }) =>
  Boolean(i.reply_to_message_id) || (Boolean(i.to?.length) && Boolean(i.subject));


export const TOOLS = {
  create_area: tool({
    description: "Create a life area (e.g. Sleep, Finance). Returns the existing area if one with that name already exists.",
    schema: z.strictObject({
      name: z.string().trim().min(1).max(60),
      kind: z.enum(["gym", "tasks", "goals", "habits", "finance", "dev", "custom"]).default("custom"),
      icon: z.string().max(60).optional().describe("SF Symbol name, e.g. bed.double"),
    }),
    toRpc: (i) => ({ fn: "ai_create_area", args: { p_name: i.name, p_kind: i.kind, p_icon: i.icon ?? null } }),
  }),

  upsert_item: tool({
    description:
      "Create or update an item (task, goal, habit, list entry). Pass id to update a known item; without id, an open item with the same title in the area is updated instead of duplicated. Only the fields you pass change; pass null to clear due.",
    schema: z.strictObject({
      id: uuid.optional(),
      area: areaRef.optional().describe("Required when creating"),
      title: z.string().trim().min(1).max(200).optional(),
      status: z.enum(["not_started", "in_progress", "done", "blocked"]).optional(),
      progress: z.number().int().min(0).max(100).optional(),
      priority: z.enum(["none", "low", "medium", "high"]).optional(),
      due: dateTime.nullable().optional(),
      recurrence: z.string().max(200).nullable().optional().describe("RRULE, e.g. FREQ=DAILY"),
      tags: z.array(z.string().max(40)).max(20).optional(),
      parent_id: uuid.nullable().optional().describe("Goal this item is a milestone of"),
      data: z.record(z.string(), z.unknown()).optional().describe("Extra fields, merged into existing data"),
    }).refine((i) => i.id || (i.area && i.title), { message: "Pass id, or area and title" }),
    toRpc: (i) => {
      const { priority, ...rest } = i;
      return { fn: "ai_upsert_item", args: { p: priority ? { ...rest, priority: priorities[priority] } : rest } };
    },
  }),

  complete_item: tool({
    description: "Mark an item done.",
    schema: z.strictObject({ id: uuid }),
    toRpc: (i) => ({ fn: "ai_complete_item", args: { p_id: i.id } }),
  }),

  delete_item: tool({
    description: "Delete an item permanently. Only when the user clearly asks to delete it.",
    schema: z.strictObject({ id: uuid }),
    toRpc: (i) => ({ fn: "ai_delete_item", args: { p_id: i.id } }),
  }),

  log_food: tool({
    description: LOG_FOOD_DESCRIPTION,
    schema: logFoodSchema,
    run: (i, rpc, extras) => runLogFood(i, rpc, extras),
  }),

  log_entry: tool({
    description: "Add a timestamped note to an area (what happened, a habit completion via item_id, a meal).",
    schema: z.strictObject({
      area: areaRef,
      note: z.string().trim().min(1).max(2000),
      item_id: uuid.optional(),
      logged_at: dateTime.optional().describe("Defaults to now"),
    }),
    toRpc: (i) => ({ fn: "ai_log_entry", args: { p_area: i.area, p_note: i.note, p_item_id: i.item_id ?? null, p_logged_at: i.logged_at ?? null } }),
  }),

  record_metric: tool({
    description: "Record a number in a time series (bodyweight, sleep_hours, savings, expense). Only record values the user stated.",
    schema: z.strictObject({
      area: areaRef,
      name: z.string().trim().min(1).max(60).describe("snake_case, e.g. bodyweight"),
      value: z.number().finite(),
      unit: z.string().max(20).optional(),
      recorded_at: dateTime.optional().describe("Defaults to now"),
    }),
    toRpc: (i) => ({
      fn: "ai_record_metric",
      args: { p_area: i.area, p_name: i.name, p_value: i.value, p_unit: i.unit ?? null, p_recorded_at: i.recorded_at ?? null },
    }),
  }),

  query_area: tool({
    description: "Read an area's items, logs and metrics in a date range (default last 30 days). Gym areas also return Hevy workouts with per-exercise sets, top weight and volume.",
    schema: z.strictObject({
      area: areaRef,
      from: dateTime.optional(),
      to: dateTime.optional(),
      status: z.enum(["not_started", "in_progress", "done", "blocked"]).optional(),
      tag: z.string().optional(),
      limit: z.number().int().min(1).max(200).optional(),
    }),
    toRpc: (i) => ({
      fn: "ai_query_area",
      args: { p_area: i.area, p_from: i.from ?? null, p_to: i.to ?? null, p_status: i.status ?? null, p_tag: i.tag ?? null, p_limit: i.limit ?? 50 },
    }),
  }),

  get_dashboard_summary: tool({
    description: "Overview of all visible areas (or one): open and overdue items, recent activity, latest metrics.",
    schema: z.strictObject({ area: areaRef.optional() }),
    toRpc: (i) => ({ fn: "ai_dashboard_summary", args: { p_area: i.area ?? null } }),
  }),

  get_daily_briefing: tool({
    description: "Today in the user's timezone: what's due, what's overdue, reminders today, what was done yesterday.",
    schema: z.strictObject({}),
    toRpc: () => ({ fn: "ai_daily_briefing", args: {} }),
  }),

  create_reminder: tool({
    description: "Create a reminder; the app adds it to Apple Reminders. Needs a time: if the user gave none, ask instead of calling this.",
    schema: z.strictObject({
      title: z.string().trim().min(1).max(200),
      remind_at: dateTime,
      repeat: z.string().max(200).optional().describe("RRULE, e.g. FREQ=WEEKLY;BYDAY=MO"),
      area: areaRef.optional(),
      item_id: uuid.optional(),
      notify_mode: notifyMode.optional().describe("Omit to use the user's default"),
      notes: z.string().max(2000).optional(),
    }),
    toRpc: (i) => ({ fn: "ai_create_reminder", args: { p: i } }),
    deviceAction: reminderAction,
  }),

  update_reminder: tool({
    description: "Change a reminder. Only the fields you pass change.",
    schema: z.strictObject({
      id: uuid,
      title: z.string().trim().min(1).max(200).optional(),
      remind_at: dateTime.nullable().optional(),
      repeat: z.string().max(200).nullable().optional(),
      area: areaRef.nullable().optional(),
      notify_mode: notifyMode.optional(),
      notes: z.string().max(2000).nullable().optional(),
    }),
    toRpc: (i) => ({ fn: "ai_update_reminder", args: { p: i } }),
    deviceAction: reminderAction,
  }),

  complete_reminder: tool({
    description: "Mark a reminder done. A repeating reminder moves to its next occurrence instead (the result says when).",
    schema: z.strictObject({ id: uuid }),
    toRpc: (i) => ({ fn: "ai_complete_reminder", args: { p_id: i.id } }),
    deviceAction: reminderAction,
  }),

  delete_reminder: tool({
    description: "Delete a reminder. Only when the user clearly asks to delete it.",
    schema: z.strictObject({ id: uuid }),
    toRpc: (i) => ({ fn: "ai_delete_reminder", args: { p_id: i.id } }),
    deviceAction: reminderAction,
  }),

  list_reminders: tool({
    description: "List open reminders, optionally for one area or a time range.",
    schema: z.strictObject({
      area: areaRef.optional(),
      from: dateTime.optional(),
      to: dateTime.optional(),
      include_done: z.boolean().optional(),
    }),
    toRpc: (i) => ({
      fn: "ai_list_reminders",
      args: { p_area: i.area ?? null, p_from: i.from ?? null, p_to: i.to ?? null, p_include_done: i.include_done ?? false },
    }),
  }),

  capture: tool({
    description: "Park a thought in the inbox to sort later (when the user says to note something without deciding where it goes).",
    schema: z.strictObject({
      text: z.string().trim().min(1).max(2000),
      source: z.enum(["text", "voice", "siri", "widget"]).default("text"),
    }),
    toRpc: (i) => ({ fn: "ai_capture", args: { p_text: i.text, p_source: i.source } }),
  }),

  submit_checkin: tool({
    description: "Save a morning or evening check-in (mood and energy 1-5). Submitting again the same day updates it.",
    schema: z.strictObject({
      type: z.enum(["morning", "evening"]),
      mood: z.number().int().min(1).max(5).optional(),
      energy: z.number().int().min(1).max(5).optional(),
      wins: z.string().max(1000).optional().describe("Evening: wins. Morning: top priority."),
      notes: z.string().max(2000).optional(),
      date: z.iso.date().optional().describe("Default today; set it to back-fill an earlier day."),
    }),
    toRpc: (i) => ({ fn: "ai_submit_checkin", args: { p: i } }),
  }),

  get_weekly_review: tool({
    description: "Facts for a week (default: this week): per area completed and missed items, logs, metric stats, habit days; workouts; check-in averages.",
    schema: z.strictObject({ week_start: z.iso.date().optional().describe("Monday, YYYY-MM-DD") }),
    toRpc: (i) => ({ fn: "ai_weekly_review", args: { p_week_start: i.week_start ?? null } }),
  }),

  get_day_digest: tool({
    description: "Everything from one day (default today): completed items, logs, metrics, health, workouts, check-ins.",
    schema: z.strictObject({ date: z.iso.date().optional() }),
    toRpc: (i) => ({ fn: "ai_day_digest", args: { p_date: i.date ?? null } }),
  }),

  log_habit: tool({
    description: "Mark a habit done for a day (default today). Safe to repeat: one completion per day. Returns the streak.",
    schema: z.strictObject({ item_id: uuid, date: z.iso.date().optional() }),
    toRpc: (i) => ({ fn: "ai_log_habit", args: { p_item_id: i.item_id, p_date: i.date ?? null } }),
  }),

  get_streaks: tool({
    description: "Current and longest streak (in days, or weeks/months when `unit` says so), done today (this period), and last-7-day count for every habit (optionally one area).",
    schema: z.strictObject({ area: areaRef.optional() }),
    toRpc: (i) => ({ fn: "ai_streaks", args: { p_area: i.area ?? null } }),
  }),

  start_focus_session: tool({
    description: "Start a focus session for an area (ends any running one). The app shows the timer.",
    schema: z.strictObject({ area: areaRef, minutes: z.number().int().min(1).max(240).default(25) }),
    toRpc: (i) => ({ fn: "ai_start_focus", args: { p_area: i.area, p_minutes: i.minutes } }),
  }),

  end_focus_session: tool({
    description: "End the running focus session and log its minutes.",
    schema: z.strictObject({}),
    toRpc: () => ({ fn: "ai_end_focus", args: {} }),
  }),

  log_measurement: tool({
    description: "Record a body measurement (waist, chest, arm, thigh, hips, neck, body_fat...). Only values the user stated.",
    schema: z.strictObject({
      type: z.string().trim().min(1).max(40),
      value: z.number().finite().positive(),
      unit: z.string().trim().min(1).max(10).describe("cm, in, %, kg"),
      recorded_at: dateTime.optional(),
    }),
    toRpc: (i) => ({ fn: "ai_log_measurement", args: { p_type: i.type, p_value: i.value, p_unit: i.unit, p_recorded_at: i.recorded_at ?? null } }),
  }),

  log_expense: tool({
    description: "Log money spent (\"spent 12 on lunch\"). Pick a short lowercase category (food, groceries, transport, fun, home, health, bills, other); ask if unclear. Never guess the amount.",
    schema: z.strictObject({
      amount: z.number().positive().finite(),
      category: z.string().trim().min(1).max(40),
      note: z.string().max(200).optional(),
      spent_at: dateTime.optional(),
      currency: z.string().length(3).optional().describe("Omit to use the finance area's currency"),
    }),
    toRpc: (i) => ({ fn: "ai_log_expense", args: { p_amount: i.amount, p_category: i.category, p_note: i.note ?? null,
      p_spent_at: i.spent_at ?? null, p_currency: i.currency ?? null } }),
  }),

  get_budget_status: tool({
    description: "Spending for a month (default this month): total, per category vs budget, days left, subscriptions per month.",
    schema: z.strictObject({ month: z.iso.date().optional().describe("Any date in the month, YYYY-MM-DD") }),
    toRpc: (i) => ({ fn: "ai_budget_status", args: { p_month: i.month ?? null } }),
  }),

  upsert_subscription: tool({
    description: "Add or update a subscription (matched by name). amount is required when adding a new one; ask if the user didn't say. Keeps a renewal reminder 2 days before it renews.",
    schema: z.strictObject({
      name: z.string().trim().min(1).max(80),
      amount: z.number().nonnegative().finite().optional(),
      currency: z.string().length(3).optional(),
      billing_cycle: z.enum(["weekly", "monthly", "quarterly", "yearly"]).optional(),
      renews_on: z.iso.date().optional(),
      notes: z.string().max(500).optional(),
    }),
    toRpc: (i) => ({ fn: "ai_upsert_subscription", args: { p: i } }),
    deviceAction: () => ({ type: "reminder.upsert", reminder: null }),
  }),

  delete_subscription: tool({
    description: "Delete a subscription and its renewal reminder. Only when the user clearly asks.",
    schema: z.strictObject({ id: uuid }),
    toRpc: (i) => ({ fn: "ai_delete_subscription", args: { p_id: i.id } }),
  }),

  list_subscriptions: tool({
    description: "All subscriptions with amount, cycle and next renewal.",
    schema: z.strictObject({}),
    toRpc: () => ({ fn: "ai_list_subscriptions", args: {} }),
  }),

  get_insights: tool({
    description: "Cross-area findings computed from the user's data (each with its sample size). Quote them as given; never invent correlations.",
    schema: z.strictObject({ refresh: z.boolean().optional().describe("Recompute first") }),
    toRpc: (i) => ({ fn: i.refresh ? "ai_compute_insights_then_get" : "ai_get_insights", args: {} }),
  }),

  dismiss_insight: tool({
    description: "Hide an insight so it doesn't come back.",
    schema: z.strictObject({ id: uuid }),
    toRpc: (i) => ({ fn: "ai_dismiss_insight", args: { p_id: i.id } }),
  }),

  search_all: tool({
    description: "Search everything stored (items, logs, reminders, journal, captures, workouts, exercises, people, documents, subscriptions).",
    schema: z.strictObject({ query: z.string().trim().min(2).max(100), limit: z.number().int().min(1).max(100).optional() }),
    toRpc: (i) => ({ fn: "ai_search_all", args: { p_query: i.query, p_limit: i.limit ?? 30 } }),
  }),

  search_workouts: tool({
    description: "Find sets of an exercise, newest first, optionally at least a weight (kg) or reps. E.g. \"when did I last deadlift 200?\" (convert lb to kg).",
    schema: z.strictObject({
      exercise: z.string().trim().min(2).max(80),
      min_weight_kg: z.number().positive().optional(),
      min_reps: z.number().int().positive().optional(),
      limit: z.number().int().min(1).max(50).optional(),
    }),
    toRpc: (i) => ({ fn: "ai_search_workouts", args: { p_exercise: i.exercise, p_min_weight_kg: i.min_weight_kg ?? null,
      p_min_reps: i.min_reps ?? null, p_limit: i.limit ?? 10 } }),
  }),

  add_person: tool({
    description: "Add or update a person (matched by name): phone, birthday (YYYY-MM-DD; use 1900 as the year if unknown), notes, gift ideas (merged), how often to stay in touch. Keeps a yearly birthday reminder.",
    schema: z.strictObject({
      name: z.string().trim().min(1).max(80),
      birthday: z.iso.date().nullable().optional(),
      notes: z.string().max(2000).optional(),
      gift_ideas: z.array(z.string().max(120)).max(20).optional(),
      contact_every_days: z.number().int().min(1).max(365).nullable().optional(),
      phone: z.string().trim().max(40).optional().describe("Phone number as the user said it; empty string clears it"),
    }),
    toRpc: (i) => ({ fn: "ai_add_person", args: { p: i } }),
    deviceAction: () => ({ type: "reminder.upsert", reminder: null }),
  }),

  log_contact: tool({
    description: "Record that the user was in touch with someone today, with an optional short note.",
    schema: z.strictObject({ person: z.string().trim().min(1).max(80), note: z.string().max(300).optional() }),
    toRpc: (i) => ({ fn: "ai_log_contact", args: { p_person: i.person, p_note: i.note ?? null } }),
  }),

  log_interaction: tool({
    description: "Log time with a friend: a hangout, call or text, with what you did. Matches the person by name (case-insensitive) and adds them if new unless create=false. Use for 'saw Jake, we went bowling'.",
    schema: z.strictObject({
      person: z.string().trim().min(1).max(80),
      kind: z.enum(["hangout", "call", "text", "other"]).optional(),
      note: z.string().max(2000).optional(),
      happened_at: dateTime.optional(),
      create: z.boolean().optional(),
    }),
    toRpc: (i) => ({ fn: "ai_log_interaction", args: { p: i } }),
  }),

  list_friends: tool({
    description: "Friends sorted by who the user hasn't talked to longest: days since last contact, the last thing done together, and whether they're due (past their keep-in-touch cadence, default every N days).",
    schema: z.strictObject({ default_days: z.number().int().min(1).max(365).optional(), limit: z.number().int().min(1).max(200).optional() }),
    toRpc: (i) => ({ fn: "ai_list_friends", args: { p_default_days: i.default_days ?? 30, p_limit: i.limit ?? 50 } }),
  }),

  person_history: tool({
    description: "One person's recent interactions (newest first): what you did and when, plus their notes, birthday and keep-in-touch cadence.",
    schema: z.strictObject({ person: z.string().trim().min(1).max(80), limit: z.number().int().min(1).max(100).optional() }),
    toRpc: (i) => ({ fn: "ai_person_history", args: { p_person: i.person, p_limit: i.limit ?? 20 } }),
  }),

  list_upcoming_birthdays: tool({
    description: "Birthdays in the next N days (default 30), with the age they turn and gift ideas.",
    schema: z.strictObject({ days: z.number().int().min(1).max(366).optional() }),
    toRpc: (i) => ({ fn: "ai_upcoming_birthdays", args: { p_days: i.days ?? 30 } }),
  }),

  save_document: tool({
    description: "Save a document note (matched by title): category, where it is (location_note), expiry date. Adds a reminder 30 days before it expires.",
    schema: z.strictObject({
      title: z.string().trim().min(1).max(120),
      category: z.string().max(40).optional(),
      location_note: z.string().max(300).optional(),
      expires_at: z.iso.date().nullable().optional(),
      notes: z.string().max(2000).optional(),
    }),
    toRpc: (i) => ({ fn: "ai_save_document", args: { p: i } }),
    deviceAction: () => ({ type: "reminder.upsert", reminder: null }),
  }),

  delete_document: tool({
    description: "Delete a saved document and its attached file (id from search_all). Only when the user clearly asks.",
    schema: z.strictObject({ id: uuid }),
    toRpc: (i) => ({ fn: "ai_delete_document", args: { p_id: i.id } }),
  }),

  remember: tool({
    description: "Save one durable, important fact to long-term memory (a client and their details, someone to call or text, a job, a gym milestone, an idea worth keeping). Not for small talk or one-off details. Pass id (from the memory list) to update an existing memory instead of adding a near-duplicate.",
    schema: z.strictObject({
      text: z.string().trim().min(1).max(500).describe("One short self-contained fact, e.g. 'Mrs. Lopez (Oak St): mows every other Friday, $45'"),
      category: z.enum(["business", "people", "gym", "health", "ideas", "personal", "other"]).optional(),
      importance: z.number().int().min(1).max(3).optional().describe("3 = must not forget, 2 = useful (default), 1 = minor"),
      id: uuid.optional(),
    }),
    toRpc: (i) => ({ fn: "ai_remember", args: { p_text: i.text, p_category: i.category ?? null, p_importance: i.importance ?? null, p_id: i.id ?? null } }),
  }),

  recall: tool({
    description: "Search long-term memory by words and/or category (beyond the memories already shown with each message).",
    schema: z.strictObject({
      query: z.string().max(200).optional(),
      category: z.enum(["business", "people", "gym", "health", "ideas", "personal", "other"]).optional(),
      limit: z.number().int().min(1).max(100).optional(),
    }),
    toRpc: (i) => ({ fn: "ai_recall", args: { p_query: i.query ?? null, p_category: i.category ?? null, p_limit: i.limit ?? 30 } }),
  }),

  forget: tool({
    description: "Delete a memory by id, when it is outdated or the user asks you to forget it.",
    schema: z.strictObject({ id: uuid }),
    toRpc: (i) => ({ fn: "ai_forget", args: { p_id: i.id } }),
  }),

  // ---- Changing what's already stored (Phase 21) ----
  update_area: tool({
    description: "Change an area: rename, icon, color, pin/hide on Home, or settings merged into its config. Config keys the app reads: weekly_target (gym workouts per week), targets ({protein_g, calories, water_ml} daily goals; only the keys you pass change), supplements (list of names), hero_metric (metric name shown on the card, or 'job_revenue' for a job board), monthly_budget, budgets ({category: amount}), currency. A config key set to null is removed.",
    schema: z.strictObject({
      area: areaRef,
      name: z.string().trim().min(1).max(60).optional(),
      icon: z.string().max(60).optional().describe("SF Symbol name; empty string clears"),
      color: z.string().regex(/^#[0-9A-Fa-f]{6}$/).optional().describe("#RRGGBB"),
      pinned: z.boolean().optional(),
      hidden: z.boolean().optional(),
      config: areaConfig.optional(),
    }),
    toRpc: ({ area, ...p }) => ({ fn: "ai_update_area", args: { p_area: area, p } }),
  }),

  update_interaction: tool({
    description: "Fix a logged hangout/call/text (wrong day, note or kind). Get its id from person_history. Last contacted updates automatically.",
    schema: z.strictObject({
      id: uuid,
      kind: z.enum(["hangout", "call", "text", "other"]).optional(),
      note: z.string().max(2000).optional().describe("Empty string clears"),
      happened_at: dateTime.optional(),
    }),
    toRpc: ({ id, ...p }) => ({ fn: "ai_update_interaction", args: { p_id: id, p } }),
  }),

  delete_interaction: tool({
    description: "Delete one logged interaction (id from person_history). Only when the user clearly asks.",
    schema: z.strictObject({ id: uuid }),
    toRpc: (i) => ({ fn: "ai_delete_interaction", args: { p_id: i.id } }),
  }),

  delete_person: tool({
    description: "Delete a person and their whole interaction history. Only when the user clearly asks to remove them.",
    schema: z.strictObject({ person: z.string().trim().min(1).max(80) }),
    toRpc: (i) => ({ fn: "ai_remove_person", args: { p_person: i.person } }),
  }),

  correct_metric: tool({
    description: "Correct a recorded number (\"my weight yesterday was 80, not 85\"): changes the newest entry with that name, on the given local date if passed. Values from Apple Health or Hevy may be overwritten by the next sync (the result says synced_source).",
    schema: z.strictObject({
      name: z.string().trim().min(1).max(60),
      value: z.number(),
      unit: z.string().max(20).optional(),
      area: areaRef.optional(),
      date: z.iso.date().optional().describe("YYYY-MM-DD in the user's timezone"),
    }),
    toRpc: (i) => ({ fn: "ai_correct_metric", args: { p_name: i.name, p_value: i.value, p_unit: i.unit ?? null, p_area: i.area ?? null, p_date: i.date ?? null } }),
  }),

  delete_metric: tool({
    description: "Delete a wrongly recorded number: the newest entry with that name (on the given local date if passed). Only when the user clearly asks.",
    schema: z.strictObject({ name: z.string().trim().min(1).max(60), area: areaRef.optional(), date: z.iso.date().optional() }),
    toRpc: (i) => ({ fn: "ai_delete_metric", args: { p_name: i.name, p_area: i.area ?? null, p_date: i.date ?? null } }),
  }),

  update_log: tool({
    description: "Edit a log entry's note or time (id from query_area).",
    schema: z.strictObject({ id: uuid, note: z.string().max(2000).optional(), logged_at: dateTime.optional() }),
    toRpc: ({ id, ...p }) => ({ fn: "ai_update_log", args: { p_id: id, p } }),
  }),

  delete_log: tool({
    description: "Delete a log entry (id from query_area). Only when the user clearly asks.",
    schema: z.strictObject({ id: uuid }),
    toRpc: (i) => ({ fn: "ai_delete_log", args: { p_id: i.id } }),
  }),

  // ---- Lawn Bros social: log_social_posts, update_social_metrics, list_social_posts, get_social_summary (social_tools.ts) ----
  ...SOCIAL_TOOLS,
  // ---- Lawn Bros job photos: list_job_photos, mark_job_photos_saved (job_photos_tools.ts) ----
  ...JOB_PHOTO_TOOLS,

  // ---- Hevy and Calendar (device-only: proposed in chat, applied on the phone after the user taps Confirm) ----
  hevy_update_workout: tool({
    description: "Propose a change to a logged Hevy workout: rename it, change its description or times, or replace its exercises. Nothing changes until the user taps Confirm on the phone. workout_id is the hevy_id from query_area (gym area) or \"last\" for the newest workout. Without exercises, every exercise and set is kept as it is.",
    schema: z.strictObject({
      workout_id: hevyRef,
      current_title: z.string().trim().max(200).optional().describe("The workout's title now (from query_area), shown on the card"),
      title: z.string().trim().min(1).max(200).optional(),
      description: z.string().max(2000).nullable().optional(),
      start_time: dateTime.optional(),
      end_time: dateTime.optional(),
      exercises: z.array(workoutExercise).min(1).max(40).optional().describe("Full new exercise list (replaces all). Only sets the user stated."),
    }).refine((i) => i.title !== undefined || i.description !== undefined || i.start_time || i.end_time || i.exercises,
      { message: "Pass at least one change" })
      .refine((i) => timeOrder(i.start_time, i.end_time), { message: "end_time must be after start_time" }),
    propose: (i) => {
      const which = i.workout_id === "last" ? "your last Hevy workout" : i.current_title ? `Hevy workout ${quoted(i.current_title)}` : "the Hevy workout";
      const others = [i.description !== undefined && "description", (i.start_time || i.end_time) && "times",
        i.exercises && plural(i.exercises.length, "exercise")].filter(Boolean);
      const summary = i.title
        ? `Rename ${which} to ${quoted(i.title)}${others.length ? ` and update ${others.join(", ")}` : ""}`
        : `Update ${which}: ${others.join(", ")}`;
      return { type: "hevy.workout.update", summary, payload: payloadOf(i, ["start_time", "end_time"]) };
    },
  }),

  hevy_create_workout: tool({
    description: "Propose logging a finished workout in Hevy. Nothing is saved until the user taps Confirm on the phone. Use only exercises, sets, weights and times the user stated; ask for anything missing (never invent completion data).",
    schema: z.strictObject({
      title: z.string().trim().min(1).max(200),
      description: z.string().max(2000).optional(),
      start_time: dateTime,
      end_time: dateTime,
      is_private: z.boolean().optional(),
      exercises: z.array(workoutExercise).min(1).max(40),
    }).refine((i) => timeOrder(i.start_time, i.end_time), { message: "end_time must be after start_time" }),
    propose: (i) => ({
      type: "hevy.workout.create",
      summary: `Log Hevy workout ${quoted(i.title)} (${plural(i.exercises.length, "exercise")})`,
      payload: payloadOf(i, ["start_time", "end_time"]),
    }),
  }),

  hevy_create_routine: tool({
    description: "Propose a new Hevy routine (a workout plan). Nothing is saved until the user taps Confirm on the phone.",
    schema: z.strictObject({
      title: z.string().trim().min(1).max(200),
      notes: z.string().max(2000).optional(),
      folder_id: z.int().positive().nullable().optional(),
      exercises: z.array(routineExercise).min(1).max(40),
    }),
    propose: (i) => ({
      type: "hevy.routine.upsert",
      summary: `Create Hevy routine ${quoted(i.title)} (${plural(i.exercises.length, "exercise")})`,
      payload: payloadOf(i),
    }),
  }),

  hevy_update_routine: tool({
    description: "Propose a change to a Hevy routine: rename it, change its notes, or replace its exercises. routine is the routine's id or its exact title. Without exercises, its exercises are kept. from_history: true (alone) updates its weights, reps and rest from the user's recent workouts with the app's progression rule, keeping every exercise; use it for \"update my push routine from my last workouts\" and never pass numbers for it. Nothing changes until the user taps Confirm.",
    schema: z.strictObject({
      routine: z.string().trim().min(1).max(200).describe("Routine id or exact title"),
      title: z.string().trim().min(1).max(200).optional(),
      notes: z.string().max(2000).nullable().optional(),
      exercises: z.array(routineExercise).min(1).max(40).optional(),
      from_history: z.boolean().optional(),
    }).refine((i) => i.title !== undefined || i.notes !== undefined || i.exercises || i.from_history, { message: "Pass at least one change" })
      .refine((i) => !i.from_history || (i.title === undefined && i.notes === undefined && !i.exercises),
        { message: "from_history updates weights, reps and rest only: pass it alone with routine" }),
    propose: (i) => {
      if (i.from_history) {
        return { type: "hevy.routine.upsert", summary: `Update Hevy routine ${quoted(i.routine)} from your recent workouts`,
          payload: { routine: i.routine, from_history: true } };
      }
      const others = [i.notes !== undefined && "notes", i.exercises && plural(i.exercises.length, "exercise")].filter(Boolean);
      const summary = i.title
        ? `Rename Hevy routine ${quoted(i.routine)} to ${quoted(i.title)}${others.length ? ` and update ${others.join(", ")}` : ""}`
        : `Update Hevy routine ${quoted(i.routine)}: ${others.join(", ")}`;
      return { type: "hevy.routine.upsert", summary, payload: payloadOf(i) };
    },
  }),

  calendar_create_event: tool({
    description: "Propose a new Calendar event. Nothing is added until the user taps Confirm on the phone. Without end, it lasts an hour (all-day events: that day).",
    schema: z.strictObject({ ...eventFields, title: z.string().trim().min(1).max(200), start: dateTime })
      .refine((i) => timeOrder(i.start, i.end), { message: "end must be after start" }),
    propose: (i) => ({ type: "calendar.event.upsert", summary: `Add ${quoted(i.title)} to your calendar`, payload: payloadOf(i, ["start", "end"]) }),
  }),

  calendar_update_event: tool({
    description: "Propose a change to a Calendar event listed in \"From the phone\" (by its ev- id): move it, rename it, change place or notes. Only the fields you pass change. Nothing changes until the user taps Confirm.",
    schema: z.strictObject({
      event_id: eventRef,
      current_title: z.string().trim().max(200).optional().describe("The event's title now, shown on the card"),
      ...eventFields,
    }).refine((i) => Object.keys(eventFields).some((k) => (i as Record<string, unknown>)[k] !== undefined), { message: "Pass at least one change" })
      .refine((i) => timeOrder(i.start, i.end), { message: "end must be after start" }),
    propose: (i) => {
      const name = i.current_title || i.title;
      const what = i.start || i.end ? "Move" : "Update";
      const summary = i.title && i.current_title && i.title !== i.current_title && !(i.start || i.end)
        ? `Rename ${quoted(i.current_title)} to ${quoted(i.title)} in your calendar`
        : `${what} ${name ? quoted(name) : "the event"} in your calendar`;
      return { type: "calendar.event.upsert", summary, payload: payloadOf(i, ["start", "end"]) };
    },
  }),

  calendar_delete_event: tool({
    description: "Propose deleting a Calendar event listed in \"From the phone\" (by its ev- id). Only when the user clearly asks. Nothing is deleted until the user taps Confirm.",
    schema: z.strictObject({ event_id: eventRef, current_title: z.string().trim().max(200).optional() }),
    propose: (i) => ({
      type: "calendar.event.delete",
      summary: `Delete ${i.current_title ? quoted(i.current_title) : "the event"} from your calendar`,
      payload: payloadOf(i),
    }),
  }),

  // ---- Lawn Bros (device-only: proposed in chat, saved to the Lawn Bros sheet by the phone after Confirm) ----
  lawnbros_save_job: tool({
    description: "Propose adding or changing a Lawn Bros job (the Lawn Bros admin's Jobs). Without job_id it creates a job (customer and date required); with job_id (from the Lawn Bros block) only the fields passed change. Never guess a price. Nothing changes until the user taps Confirm.",
    schema: z.strictObject({
      job_id: lbJobId.optional(),
      current_customer: lbText(120).optional().describe("The job's customer now, shown on the card"),
      ...lbJobFields,
    }).refine((i) => i.job_id || (i.customer && i.date), { message: "A new job needs customer and date (or pass job_id to change one)" })
      .refine((i) => !i.job_id || Object.keys(lbJobFields).some((k) => (i as Record<string, unknown>)[k] !== undefined), { message: "Pass at least one change" }),
    propose: (i) => {
      const who = lbName(i);
      const when = lbWhen(i);
      const summary = i.job_id
        ? `${i.date || i.time ? "Move" : "Update"} the Lawn Bros job${who ? ` for ${quoted(who)}` : ""}${when ? ` to ${when}` : ""}`
        : `Add Lawn Bros job: ${quoted(i.customer!)}${i.service ? ` ${i.service}` : ""} on ${when}${i.price !== undefined ? ` ($${i.price})` : ""}`;
      return { type: "lawnbros.job.upsert", summary, payload: payloadOf(i) };
    },
  }),

  lawnbros_set_job_status: tool({
    description: "Propose marking a Lawn Bros job completed, cancelled, in progress or scheduled again (job_id from the Lawn Bros block). Nothing changes until the user taps Confirm.",
    schema: z.strictObject({ job_id: lbJobId, status: z.enum(["scheduled", "in-progress", "completed", "cancelled"]), current_customer: lbText(120).optional() }),
    propose: (i) => {
      const verb = { scheduled: "Reopen", "in-progress": "Start", completed: "Complete", cancelled: "Cancel" }[i.status];
      return { type: "lawnbros.job.status", summary: `${verb} the Lawn Bros job${i.current_customer ? ` for ${quoted(i.current_customer)}` : ""}`, payload: payloadOf(i) };
    },
  }),

  lawnbros_delete_job: tool({
    description: "Propose deleting a Lawn Bros job (job_id from the Lawn Bros block). Only when the user clearly asks; to call a job off prefer lawnbros_set_job_status cancelled. Nothing is deleted until Confirm.",
    schema: z.strictObject({ job_id: lbJobId, current_customer: lbText(120).optional() }),
    propose: (i) => ({ type: "lawnbros.job.delete", summary: `Delete the Lawn Bros job${i.current_customer ? ` for ${quoted(i.current_customer)}` : ""}`, payload: payloadOf(i) }),
  }),

  lawnbros_repeat_job: tool({
    description: "Propose repeat visits of a Lawn Bros job (same customer, time, price and crew): count more visits, every every_days days after it. Nothing is added until Confirm.",
    schema: z.strictObject({ job_id: lbJobId, every_days: z.int().min(1).max(90), count: z.int().min(1).max(26), current_customer: lbText(120).optional() }),
    propose: (i) => ({
      type: "lawnbros.job.repeat",
      summary: `Repeat the Lawn Bros job${i.current_customer ? ` for ${quoted(i.current_customer)}` : ""} every ${plural(i.every_days, "day")}, ${plural(i.count, "more visit")}`,
      payload: payloadOf(i),
    }),
  }),

  lawnbros_mark_past_jobs_done: tool({
    description: "Propose marking every past Lawn Bros job that is still open as completed (the Jobs screen's \"Mark past done\"). Nothing changes until Confirm.",
    schema: z.strictObject({}),
    propose: () => ({ type: "lawnbros.jobs.mark_past_done", summary: "Mark past Lawn Bros jobs as completed", payload: {} }),
  }),

  lawnbros_add_website_lead: tool({
    description: "Propose adding a Lawn Bros lead to the Quotes sheet (website leads), e.g. from a call or a referral. Nothing is added until Confirm.",
    schema: z.strictObject({
      name: lbText(120).min(1), phone: lbText(40).optional(), address: lbText(200).optional(),
      services: lbText(200).optional(), notes: lbText(2000).optional(),
    }),
    propose: (i) => ({ type: "lawnbros.quote.add", summary: `Add Lawn Bros lead ${quoted(i.name)}${i.services ? ` (${i.services})` : ""}`, payload: payloadOf(i) }),
  }),

  lawnbros_update_website_lead: tool({
    description: "Propose changing a Lawn Bros website lead (a \"website quote\", [q:...] id): its stage and/or its admin notes (add_note appends a line; admin_notes replaces them). Nothing changes until Confirm.",
    schema: z.strictObject({
      quote_id: lbQuoteId, current_name: lbText(120).optional(),
      stage: lbStage.optional(), add_note: lbText(1000).min(1).optional(), admin_notes: lbText(4000).optional(),
    }).refine((i) => i.stage || i.add_note || i.admin_notes !== undefined, { message: "Pass stage, add_note or admin_notes" })
      .refine((i) => !(i.add_note && i.admin_notes !== undefined), { message: "Pass add_note or admin_notes, not both" }),
    propose: (i) => {
      const who = i.current_name ? `Lawn Bros lead ${quoted(i.current_name)}` : "a Lawn Bros website lead";
      const summary = i.stage ? `Move ${who} to ${lbStageWords[i.stage]}${i.add_note || i.admin_notes !== undefined ? " and update notes" : ""}`
        : `Update notes on ${who}`;
      return { type: "lawnbros.quote.update", summary, payload: payloadOf(i) };
    },
  }),

  lawnbros_delete_website_lead: tool({
    description: "Propose deleting a Lawn Bros website lead from the Quotes sheet ([q:...] id). Only when the user clearly asks; otherwise move it to lost. Nothing is deleted until Confirm.",
    schema: z.strictObject({ quote_id: lbQuoteId, current_name: lbText(120).optional() }),
    propose: (i) => ({ type: "lawnbros.quote.delete", summary: `Delete Lawn Bros lead ${i.current_name ? quoted(i.current_name) : "(website)"}`, payload: payloadOf(i) }),
  }),

  lawnbros_update_nextdoor_lead: tool({
    description: "Propose moving a Lawn Bros Nextdoor lead ([nd:...] key) to a stage: contacted = replied, won = booked, lost = not a fit, new = open again. Nothing changes until Confirm. This never replies on Nextdoor.",
    schema: z.strictObject({ lead_key: lbLeadKey, stage: lbStage, current_name: lbText(120).optional() }),
    propose: (i) => ({
      type: "lawnbros.lead.stage",
      summary: `Move Nextdoor lead${i.current_name ? ` ${quoted(i.current_name)}` : ""} to ${lbStageWords[i.stage]}`,
      payload: payloadOf(i),
    }),
  }),

  lawnbros_delete_nextdoor_lead: tool({
    description: "Propose deleting a Lawn Bros Nextdoor lead from the sheet ([nd:...] key). Only when the user clearly asks; otherwise move it to lost. Nothing is deleted until Confirm.",
    schema: z.strictObject({ lead_key: lbLeadKey, current_name: lbText(120).optional() }),
    propose: (i) => ({ type: "lawnbros.lead.delete", summary: `Delete Nextdoor lead${i.current_name ? ` ${quoted(i.current_name)}` : ""}`, payload: payloadOf(i) }),
  }),

  lawnbros_mark_test_lead: tool({
    description: "Propose flagging a Lawn Bros lead as a test (left out of counts, alerts and your context) or unflagging it. Pass quote_id for a website lead or lead_key for a Nextdoor lead. This flag stays on the phone.",
    schema: z.strictObject({ quote_id: lbQuoteId.optional(), lead_key: lbLeadKey.optional(), is_test: z.boolean(), current_name: lbText(120).optional() })
      .refine((i) => Boolean(i.quote_id) !== Boolean(i.lead_key), { message: "Pass quote_id or lead_key (one)" }),
    propose: (i) => ({
      type: "lawnbros.lead.test",
      summary: `${i.is_test ? "Mark" : "Unmark"} Lawn Bros lead${i.current_name ? ` ${quoted(i.current_name)}` : ""} as a test`,
      payload: payloadOf(i),
    }),
  }),

  lawnbros_set_customer_one_time: tool({
    description: "Propose marking a Lawn Bros customer as one-time (left off the Rebook list) or as a repeat customer again. customer is the name from the Lawn Bros block. Nothing changes until Confirm.",
    schema: z.strictObject({ customer: lbText(120).min(1), one_time: z.boolean() }),
    propose: (i) => ({ type: "lawnbros.customer.one_time", summary: `Mark ${quoted(i.customer)} as ${i.one_time ? "a one-time" : "a repeat"} Lawn Bros customer`, payload: payloadOf(i) }),
  }),

  lawnbros_save_review: tool({
    description: "Propose adding a Lawn Bros website review (without review_id) or changing one (review_id from the Lawn Bros block; only fields passed change). Use only the words and rating the customer gave. Nothing changes until Confirm.",
    schema: z.strictObject({
      review_id: z.string().trim().regex(/^[A-Za-z0-9_.-]{1,64}$/).optional(),
      name: lbText(120).min(1).optional(), area: lbText(120).optional(), text: lbText(3000).optional(),
      rating: z.int().min(1).max(5).optional(), services: lbText(200).optional(),
      source: z.enum(["Google", "Facebook", "Nextdoor", "Yelp", "In Person", "Text Message", "Other"]).optional(),
    }).refine((i) => i.review_id || (i.name && i.text), { message: "A new review needs name and text" })
      .refine((i) => !i.review_id || ["name", "area", "text", "rating", "services", "source"].some((k) => (i as Record<string, unknown>)[k] !== undefined), { message: "Pass at least one change" }),
    propose: (i) => ({
      type: "lawnbros.review.upsert",
      summary: i.review_id ? `Update the Lawn Bros review${i.name ? ` from ${quoted(i.name)}` : ""}` : `Add a ${i.rating ?? 5}-star Lawn Bros review from ${quoted(i.name!)}`,
      payload: payloadOf(i),
    }),
  }),

  lawnbros_delete_review: tool({
    description: "Propose deleting a Lawn Bros website review (review_id from the Lawn Bros block). Only when the user clearly asks. Nothing is deleted until Confirm.",
    schema: z.strictObject({ review_id: z.string().trim().regex(/^[A-Za-z0-9_.-]{1,64}$/), current_name: lbText(120).optional() }),
    propose: (i) => ({ type: "lawnbros.review.delete", summary: `Delete the Lawn Bros review${i.current_name ? ` from ${quoted(i.current_name)}` : ""}`, payload: payloadOf(i) }),
  }),

  lawnbros_set_goal: tool({
    description: "Propose the Lawn Bros season money goal for a year (amount in dollars; 0 clears it). Kept on the phone, like the admin's goal.",
    schema: z.strictObject({ year: z.int().min(2020).max(2100), amount: lbMoney }),
    propose: (i) => ({
      type: "lawnbros.goal.set",
      summary: i.amount > 0 ? `Set the Lawn Bros ${i.year} goal to $${i.amount.toLocaleString("en-US")}` : `Clear the Lawn Bros ${i.year} goal`,
      payload: payloadOf(i),
    }),
  }),

  lawnbros_draft_message: tool({
    description: "Draft a text, email or Nextdoor reply for a Lawn Bros customer or lead. After Confirm the phone opens Messages, Mail or the Nextdoor post with the words filled in (Nextdoor: copied to paste); the user presses send. It never sends anything. Say who it's for with quote_id, lead_key, customer or job_id, or give phone/email.",
    schema: z.strictObject({
      channel: z.enum(["text", "email", "nextdoor"]),
      body: z.string().trim().min(1).max(1500),
      quote_id: lbQuoteId.optional(), lead_key: lbLeadKey.optional(), customer: lbText(120).min(1).optional(), job_id: lbJobId.optional(),
      phone: lbText(40).optional(), email: z.email().max(200).optional(),
      to_name: lbText(120).optional().describe("Who it's for, shown on the card"),
      subject: lbText(150).optional().describe("Email only"),
    }).refine((i) => i.channel !== "nextdoor" || i.lead_key, { message: "A Nextdoor reply needs lead_key" }),
    propose: (i) => {
      const where = { text: "a text", email: "an email", nextdoor: "a Nextdoor reply" }[i.channel];
      const who = i.to_name || i.customer;
      return { type: "lawnbros.draft_message", summary: `Open ${where}${who ? ` to ${quoted(who)}` : ""} with your draft (you press send)`, payload: payloadOf(i) };
    },
  }),

  // ---- Gmail (device-only: proposed in chat; the phone saves the draft or sends only after Confirm) ----
  gmail_create_draft: tool({
    description: "Save an email as a draft in the user's Gmail, written in their email style (\"Email style\" in \"From the phone\"). Nothing is saved until the user taps Confirm; nothing is sent. For a reply pass reply_to_message_id (the m: id from Recent emails) and it is threaded under that email; to and subject may then be left out.",
    schema: z.strictObject(gmailFields).refine(gmailComplete, { message: "A new email needs to and subject (or pass reply_to_message_id)" }),
    propose: (i) => {
      const who = gmailWho(i);
      return {
        type: "gmail.draft.create",
        summary: `Save a Gmail draft${who ? ` to ${quoted(who)}` : ""}${i.subject ? `: ${quoted(i.subject)}` : ""}`,
        payload: payloadOf(i),
      };
    },
  }),

  gmail_send: tool({
    description: "Send an email from the user's Gmail. Only when the user clearly asks to send (not just draft). Pass draft_id to send a saved draft, or the same fields as gmail_create_draft. It is sent only after the user taps Confirm on the card, and a sent email can't be undone.",
    schema: z.strictObject({
      draft_id: z.string().trim().regex(/^[A-Za-z0-9_-]{4,64}$/).optional(),
      ...gmailFields,
      body: gmailFields.body.optional(),
    }).refine((i) => i.draft_id || (i.body && gmailComplete(i)), { message: "Pass draft_id, or body with to and subject (or reply_to_message_id)" })
      .refine((i) => !(i.draft_id && i.body), { message: "Pass draft_id or the email fields, not both" }),
    propose: (i) => {
      const who = gmailWho(i);
      return { type: "gmail.send", summary: who ? `Send email to ${quoted(who)}?` : "Send your saved Gmail draft?", payload: payloadOf(i) };
    },
  }),

  // ---- Concerts (Claude Duet; see concerts.ts) ----
  ...CONCERT_TOOLS,

  // ---- Charts in chat (chart_tool.ts) and concerts / packages / journal (app_tools.ts) ----
  ...CHART_TOOLS,
  ...APP_TOOLS,
  ...SCREEN_TOOLS,
} satisfies Record<string, ToolSpec<any>>;

/** Tools that only make sense with the phone (the app confirms and runs them); the MCP connector leaves them out. */
export const DEVICE_ONLY_TOOLS: ReadonlySet<string> = new Set(
  Object.entries(TOOLS).filter(([, t]) => "propose" in t).map(([name]) => name),
);

/** Tools only the in-app chat can use (it draws charts; Claude chat over MCP can't), so the connector leaves them out too. */
export const CHAT_ONLY_TOOLS: ReadonlySet<string> = new Set(
  Object.entries(TOOLS).filter(([, t]) => "local" in t).map(([name]) => name),
);

/** Deletes only the app can finish (it also removes the stored file), so they always go through its Confirm card:
 *  the connector leaves them out and a chat without `confirm_deletes` refuses them. */
export const APP_CONFIRM_ONLY_TOOLS: ReadonlySet<string> = new Set(["delete_document"]);

export type ToolName = keyof typeof TOOLS;

// zod emits long regexes for uuid/date-time; `format` says the same in far fewer tokens and zod
// still enforces the exact rule.
export const stripPatterns = (v: unknown): unknown =>
  Array.isArray(v) ? v.map(stripPatterns)
  : v && typeof v === "object" ? Object.fromEntries(Object.entries(v).filter(([k]) => k !== "pattern").map(([k, x]) => [k, stripPatterns(x)]))
  : v;

// Tool list in the shape the Messages API expects. Built once, so it is byte-stable (prompt cache).
export const TOOL_DEFINITIONS = Object.entries(TOOLS).map(([name, t]) => {
  const { $schema: _ignored, ...input_schema } = stripPatterns(z.toJSONSchema(t.schema, { io: "input" })) as Record<string, unknown>;
  return { name, description: t.description, input_schema: { type: "object" as const, ...input_schema } };
});

export type ToolOutcome = { ok: true; result: unknown; deviceAction: DeviceAction | null } | { ok: false; error: string };

// Validate, then run. `rpc` performs the database call as the signed-in user.
export async function runTool(
  name: string,
  input: unknown,
  rpc: (fn: string, args: Record<string, unknown>) => PromiseLike<{ data: unknown; error: { message: string } | null }>,
  extras: ToolExtras = {},
): Promise<ToolOutcome> {
  const spec = (TOOLS as Record<string, ToolSpec<any>>)[name];
  if (!spec) return { ok: false, error: `unknown_tool: ${name}` };

  const parsed = spec.schema.safeParse(input);
  if (!parsed.success) return { ok: false, error: `invalid_arguments: ${z.prettifyError(parsed.error)}` };

  if (spec.propose) {
    const p = spec.propose(parsed.data);
    const action: ConfirmAction = { type: p.type, id: crypto.randomUUID(), needs_confirmation: true, summary: p.summary, payload: p.payload };
    // Tell the model plainly that nothing has happened yet, so it doesn't claim the change is done.
    return {
      ok: true,
      result: { action: "proposed", needs_confirmation: true, summary: p.summary,
        note: "Not applied yet. The phone shows a card; the change runs only after the user taps Confirm." },
      deviceAction: action,
    };
  }
  if (spec.local) return { ok: true, result: spec.local(parsed.data), deviceAction: null };
  if (spec.run) {
    try {
      return { ok: true, result: await spec.run(parsed.data, rpc, extras), deviceAction: null };
    } catch (err) {
      return { ok: false, error: err instanceof Error ? err.message : String(err) };
    }
  }
  if (!spec.toRpc) return { ok: false, error: `unknown_tool: ${name}` };
  const call = spec.toRpc(parsed.data);
  const { data, error } = await rpc(call.fn, call.args);
  if (error) return { ok: false, error: error.message };
  const result = spec.after ? await spec.after(data, extras) : data;
  return { ok: true, result, deviceAction: spec.deviceAction?.(result) ?? null };
}
