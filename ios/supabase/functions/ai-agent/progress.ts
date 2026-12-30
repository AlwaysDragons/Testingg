// ---- Live progress for the chat (AI round 4) ----
// While a turn runs, the app can ask for a stream (`stream: true`): before each tool round the function sends one
// short line per step ("Checking your reminders", "Searching the web"), shown as chips under the typing dots, then
// the usual reply JSON at the end. Labels are plain, user-facing and never include ids or numbers from arguments.

const clip = (s: string, n = 28) => (s.length > n ? s.slice(0, n - 1).trimEnd() + "…" : s);

/** Words of an area name or a person the user would recognise ("gym", "Nutrition"); ids and long strings are dropped. */
function name(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const t = v.trim();
  if (!t || /^[0-9a-f-]{32,36}$/i.test(t) || t.length > 40) return null;
  return clip(t);
}

const FIXED: Record<string, string> = {
  get_dashboard_summary: "Checking the dashboard",
  get_daily_briefing: "Reading today",
  list_reminders: "Checking reminders",
  get_budget_status: "Checking the budget",
  list_subscriptions: "Checking subscriptions",
  search_all: "Searching everything",
  search_workouts: "Looking through workouts",
  list_friends: "Checking friends",
  recall: "Checking memory",
  remember: "Saving to memory",
  forget: "Updating memory",
  get_weekly_review: "Reading the week",
  get_streaks: "Checking streaks",
  get_insights: "Looking for patterns",
  list_upcoming_birthdays: "Checking birthdays",
  get_social_summary: "Checking social posts",
  list_social_posts: "Checking social posts",
  list_job_photos: "Checking job photos",
  mark_job_photos_saved: "Updating job photos",
  list_concerts: "Checking concerts",
  list_concert_decisions: "Checking concerts",
  create_reminder: "Adding a reminder",
  update_reminder: "Updating a reminder",
  complete_reminder: "Completing a reminder",
  delete_reminder: "Preparing a delete",
  upsert_item: "Saving",
  complete_item: "Marking it done",
  delete_item: "Preparing a delete",
  log_entry: "Logging it",
  record_metric: "Recording it",
  log_expense: "Logging the expense",
  log_habit: "Checking off the habit",
  submit_checkin: "Saving the check-in",
  start_focus_session: "Starting focus",
  end_focus_session: "Ending focus",
  log_interaction: "Logging time together",
  show_chart: "Drawing a chart",
  open_screen: "Adding a shortcut",
  save_journal: "Writing the journal",
  web_search: "Searching the web",
  web_fetch: "Reading a page",
  code_execution: "Working it out",
};

/** One short line for a tool the turn is about to run. */
export function progressLabel(tool: string, input?: unknown): string {
  const i = (input && typeof input === "object" ? input : {}) as Record<string, unknown>;
  if (tool === "query_area") {
    const area = name(i.area);
    return area ? `Checking ${area}` : "Checking an area";
  }
  if (tool === "person_history") {
    const who = name(i.person);
    return who ? `Checking ${who}` : "Checking a friend";
  }
  if (FIXED[tool]) return FIXED[tool];
  if (tool.startsWith("hevy_")) return "Preparing a Hevy change";
  if (tool.startsWith("calendar_")) return "Preparing a calendar change";
  if (tool.startsWith("lawnbros_")) return "Preparing a Lawn Bros change";
  if (tool.startsWith("gmail_")) return "Preparing an email";
  if (tool.startsWith("package_") || tool === "concert_decide") return "Preparing a change";
  if (/^(delete|remove)_/.test(tool)) return "Preparing a delete";
  if (/^(get|list|query|search)_/.test(tool)) return "Looking it up";
  return "Working on it";
}

/** The labels for one round, in order, without repeats ("Checking gym", "Checking money"). */
export function roundLabels(uses: { name: string; input?: unknown }[]): string[] {
  const out: string[] = [];
  for (const u of uses) {
    const l = progressLabel(u.name, u.input);
    if (!out.includes(l)) out.push(l);
  }
  return out;
}

/** One NDJSON line of the chat stream. */
export const streamLine = (event: Record<string, unknown>) => new TextEncoder().encode(JSON.stringify(event) + "\n");
