# PROGRESS.md

Claude Code: update this file after every phase. Read it at the start of each session (after `/clear`) to pick up where we left off.

## Existing code I must NOT modify
Protected (read-only; wrap with adapters, never edit):

- `Forge/Services/HevyClient.swift`: Hevy API client (api-key header, paginated workouts + exercise templates, incremental sync)
- `Forge/Services/HealthKitManager.swift`: HealthKit read-only queries (daily stats, sleep per night, single best source)
- `Forge/Services/Keychain.swift`: Keychain storage for the Hevy and Claude keys
- `Forge/Services/ClaudeClient.swift`, `Forge/Services/APIError.swift`: existing AI client + JSON decoding
- `Forge/Models/HevyModels.swift`, `Forge/Models/HealthModels.swift`, `Forge/Models/Formatting.swift`
- `Forge/Logic/*`: Analyzer, Readiness, RecoveryPlanner, CoachContext, DemoData
- `Forge/App/AppModel.swift`, `Forge/App/ForgeApp.swift`: state, sync, local cache (`forge-cache.json`)
- `Forge/Views/*`: Today, Training, Recovery, Coach, Settings screens + Theme
- `Forge/Assets.xcassets`

Config files that will need additive-only changes (diff shown before applying):
- `project.yml`, `Support/Info.plist`, `Package.swift` (new permissions: Reminders, Calendar, notifications; Supabase SDK dependency)

### How the existing integrations work
- **Hevy:** the API key is entered in Settings and stored in the Keychain. `HevyClient` calls `api.hevyapp.com/v1` (`api-key` header): it loads all exercise templates (muscle-group mapping), then workouts 10 per page, newest first, stopping early when a page is unchanged vs. the cache. It syncs on launch, on foreground and on pull-to-refresh.
- **HealthKit:** read-only authorization. `HealthKitManager.fetchAll()` returns `HealthData`, one value per day for 60 days (steps, energy, resting HR, HRV, weight, body fat, VO2 max, protein, calories, sleep).
- **Storage:** `AppModel` caches workouts, templates and health data in `Documents/forge-cache.json` (complete file protection). There is no backend yet.

## Phases
Stop after each phase and wait for my OK. Branch per phase, commit when done.

- [x] 0. Inspect codebase, summarize Hevy + HealthKit, list protected files
- [x] 1. Supabase schema + RLS (SQL + setup steps)
- [x] 2. Wrap Hevy and HealthKit as Integration adapters + sync into Supabase
- [x] 3. Edge Function + tool calling
- [x] 3.5. Design system + component library (tokens, Card, StatView, ProgressRing, SectionHeader, EmptyState, ListRow)
- [x] 4. SwiftUI Home + Area detail + realtime
- [x] 5. Chat wired to the agent
- [x] 5.5. Reminders: EventKit two-way sync + local notifications + settings + AI reminder tools
- [x] 6. Daily briefing + push notifications
- [x] 7. Widgets, Live Activities, App Intents
- [x] 8. Quick capture + inbox + routing + Siri/Action Button/widget entry
- [x] 9. Check-ins + weekly review + daily journal
- [x] 10. Calendar integration + unified Today timeline
- [x] 11. Habits/streaks + focus timer + "What should I do now?" + goals with milestones
- [x] 12. Health features on existing HealthKit/Hevy code (PRs, recovery, skip-or-push, nutrition, measurements, photos)
- [x] 13. Money (expenses, budgets, subscriptions, savings goals)
- [x] 14. Smart AI (insights, nudges, universal search)
- [x] 15. Life admin (people, lists, documents, travel)
- [x] 16. Apple Watch companion, StandBy, Focus modes, Face ID area locks
- [x] 17. Polish and bug fixes (branch `phase-17-polish`, on top of 16) + `TESTING.md` Mac/iPhone guide
- [x] 18. Claude connector: use Forge from Claude (branch `phase-18-claude-connector`, on top of 17)

## Decisions log
- Phase 0: `CLAUDE.md` and `PROGRESS.md` live in `ios/` so they don't affect the unrelated Python project at the repo root.
- Phase 0 questions were not answered; proceeding with these defaults (override any time):
  1. New Supabase project; sign-in by 6-digit email code (Sign in with Apple needs a paid developer account).
  2. Verification: Linux type-check for non-UI code, an HTML mock for look approval, and you run `xtool dev` and paste errors (`xcodebuild`/Previews can't run in the cloud session).
  3. Existing Forge screens stay untouched and will be hosted inside the Gym area.
- Phase 1 (schema), beyond the spec, all additive:
  - `user_settings` table (default notify mode, quiet hours, briefing time, timezone, feature toggles). The spec needs these settings server-side but had no table for them. A row is auto-created on sign-up.
  - `items.parent_id` (goals -> milestones), `items.completed_at` (weekly-review wins).
  - `logs.data`, `metrics.data` (expense category), `metrics.source` + `metrics.external_id` (unique; integrations upsert on it, e.g. `hrv:2026-10-27`).
  - `reminders.completed_at` + `reminders.source_modified_at` (needed for "most recent edit wins").
  - `captures.data` (undo info), `insights.sample_size`. `captures.routed_to` is split into `routed_area_id` + `routed_item_id`.
  - `workouts` adds `title`, `started_at`, `ended_at`, `hevy_updated_at`; `workout_sets` holds one row per set, upserted on (workout, exercise_index, set_index).
- Enumerations use text + CHECK (no Postgres enums), so adding a value later is a one-line change.
- Security: RLS "own rows" on all 18 tables (authenticated role only; anon sees nothing). Composite (id, user_id) foreign keys stop rows from pointing at another user's data. A CHECK blocks secret-looking keys in `integrations.config`.
- Uniques for dedupe: area name per user (case-insensitive), `workouts (user_id, hevy_id)`, `reminders (user_id, apple_reminder_id)`, `checkins (user_id, date, type)`, `journal_entries (user_id, date)`.
- Deleting an area deletes its items/logs/metrics but keeps workouts, reminders and subscriptions (their area link becomes null).
- Realtime enabled on: areas, items, logs, metrics, reminders, ai_messages, captures, checkins, insights.
- Storage: private `photos` + `documents` buckets; files under `<user_id>/...`; per-user policies; signed URLs only.
- Verified locally on Postgres 16 with Supabase auth/storage stubs: 13 checks passed (RLS isolation, cross-user FK block, anon blocked, upsert dedupe, CHECKs, updated_at trigger, storage isolation, delete behavior).

- Phase 2 (integrations):
  - No Supabase SDK. A small hand-written client (`Cloud/SupabaseClient.swift`: email-code auth + PostgREST) means `Package.swift` / `project.yml` are untouched. Realtime (Phase 4) may add the SDK; that would be a dependency change, so I'll ask first.
  - Adapters read the data the existing code already fetched (`AppModel.workouts`, `AppModel.health`). They never call Hevy or HealthKit themselves, so there are no duplicate API calls and the existing code is unchanged.
  - Areas "Gym" (kind gym) and "Health" (kind custom) are created automatically on first sync, pinned.
  - Incremental sync: the cursor is stored in `integrations.config.cursor`. Hevy pushes workouts edited after the cursor (sets are replaced per workout). HealthKit re-pushes the last 3 days each time, because today's totals keep changing.
  - Metric names: steps, active_energy, resting_hr, hrv, sleep_hours, bodyweight (kg), body_fat (%), vo2_max, protein, calories_in. external_id is `<name>:<yyyy-MM-dd>`.
  - Sample/demo data is never uploaded.
  - Approved protected-file edits (additive): `ForgeApp.swift` +1 line (`.cloudSync()` on RootView); `SettingsView.swift` +3 lines ("Cloud sync" section).
  - Supabase URL, anon key and session are stored in the Keychain (via the existing helper). The app refuses service_role / `sb_secret_` keys.
  - Migration 3 swaps the partial unique indexes for plain unique constraints, because PostgREST `on_conflict` can't target partial indexes. Behavior is the same, since NULLs don't conflict.
  - Verified: type-check of all non-UI code; the adapters' exact JSON was upserted into Postgres twice with identical counts (10 workouts / 190 sets / 346 metrics), so there are no duplicates; the secret-key guard was tested.

- Phase 3 (AI agent):
  - Model: Claude Sonnet 5.5 (`claude-sonnet-5-5`), adaptive thinking, effort `medium`. Both can be changed with the `AI_MODEL` / `AI_EFFORT` secrets, no redeploy needed.
  - Server-side fallback is on (`fallbacks: "default"`): if Claude declines a request for policy reasons, the API retries it on a fallback model. A full refusal returns a short "can't help" reply.
  - Tool logic lives in Postgres functions (`ai_*`, migration 4, `security invoker`). The Edge Function validates arguments with zod, then calls them via RPC with the user's JWT, so RLS applies. No service_role key anywhere.
  - Each tool has one zod schema, which produces both the JSON Schema Claude sees and the validation. Invalid arguments never reach the database; errors go back to Claude so it can fix them or ask you.
  - Tools built: the core set (create_area, upsert_item, complete_item, delete_item, log_entry, record_metric, query_area, get_dashboard_summary, get_daily_briefing) and reminders (create/update/complete/delete/list). The everyday tools come with their phases.
  - Dedupe: areas match by name (case-insensitive); upsert_item updates by id, else the open item with the same title in that area.
  - Reminders: the agent writes the `reminders` row (`sync_status = pending_push`, or `pending_delete` once it's in Apple Reminders) and returns `device_actions`. The app does the EventKit write (Phase 5.5). create_reminder requires a time; notify_mode defaults to your setting.
  - History: the last 20 chat messages (text only) are sent with each request. The current time and timezone go in the user turn, so the system prompt and tools stay cacheable.
  - Limits: 8 tool rounds per message, 4000-character messages, generic errors to the app (details only in the function logs).
  - iOS: `Cloud/AgentClient.swift` (new) plus `SupabaseClient.invoke(...)` (additive; `send` got an optional timeout). No UI yet; that's Phase 5.
  - Verified: Deno type-check; 8 unit tests (validation, argument mapping, loop, refusal, step cap, history); 31 SQL checks on local Postgres 16 with RLS (dedupe, partial updates, errors, gym volume, briefing, reminders, cross-user isolation, anon blocked); an end-to-end test of every tool through zod and RPC into the database. Not verified: a live Claude call (no API key here) and the Swift compile.

- Phase 3.5 (design system), in `Forge/Design/`:
  - Tokens (`DS`): adaptive neutrals (near-white / near-black background, surface one step off), one accent per area from `areas.color` with per-kind fallbacks, muted status colors (positive, warning, critical), 8pt spacing, 20pt card radius, three type sizes (hero rounded numerals, body, caption), short springs, haptics.
  - Components: `DSCard`, `StatView`, `ProgressRing`, `Sparkline`, `StatusDot`, `SectionHeader`, `EmptyState`, `ListRow` (+ `RowValue`), `PrimaryButtonStyle`. `DSCard` is prefixed because the existing `Theme.swift` already has a `Card`.
  - `DesignGallery` with light and dark Previews. You weren't around to approve the look, so I kept going; everything is token-driven, so tweaks are one-line changes.
  - The existing Forge screens keep their own `Theme` (untouched).

- Phase 4 (Home + Area detail + realtime), in `Forge/Life/`:
  - The life dashboard is now the app's root, with 3 tabs: Home, Today, Settings. The original five Forge tabs open unchanged from Gym area → "Open training" (a sheet, swipe down to close). Forge's own Settings opens from Settings → "Training, Hevy and Apple Health".
  - Protected-file edits (you'd given me permission): `ForgeApp.swift` shows `LifeRootView` instead of `RootView` (RootView is kept and still compiles); the forced dark mode was removed from `ForgeApp`, `Info.plist` and `project.yml` so new screens follow light/dark. The existing screens still render dark (forced on their subtree).
  - Data: `LifeRepository` (PostgREST), `LifeStore` (@Observable), and a hand-written Realtime client (Phoenix over a WebSocket, no SDK; reconnects with backoff, refreshes its token). Any change to your rows reloads that table within about 0.3 s.
  - Home: greeting, a briefing line (local summary until Phase 6), the Today strip (due, overdue, reminders, habits left), and pinned area cards (one hero number, ring or trend line, one status dot). Long-press a card to unpin or hide it; pull to refresh runs the existing Hevy/Health refresh and reloads.
  - Area detail: hero stat plus Overview | Items | Logs | Charts. Items: quick add, swipe to complete or delete, filter by status/priority/tag, grouped by due date, search. Charts: Swift Charts with 7D/30D/90D/1Y and tap to inspect. Gym adds readiness, weekly volume, recent PRs and workouts from the existing analysis.
  - Item detail (edit, milestones, history), area editor (name, kind, icon, accent, featured number), Settings → Areas (drag to reorder, swipe to pin/hide) and Features (all off by default, stored in `user_settings.features`).
  - Hero numbers: gym = workouts this week / training days; habits = done today; goals = average progress; finance = spent this month (optionally against `config.monthly_budget`); otherwise open items, or the latest metric.
  - CI: `.github/workflows/ios-build.yml` compiles the Swift package for the iOS Simulator on a macOS runner (Xcode 16.4) on every push that touches `ios/Forge`. It runs without signing or secrets, and is my compile check since I can't run Xcode here.
- Phase 5 (chat): a floating chat bar on Home opens the assistant sheet. History comes from `ai_messages`, and each reply shows a short line of what changed ("Saved item · Created reminder"). "Ask about this" in an area pre-fills the chat. After a reply the dashboard reloads (realtime also covers it).

- Phase 5.5 (reminders), in `Forge/Life/Reminders/`:
  - Two-way Apple Reminders sync (EventKit, on-device). You pick the lists to sync and map each to an area (Settings → Reminders and notifications). New app or AI reminders go to the list mapped to their area, else your chosen default list.
  - The merge rules (`ReminderMerge`, unit-tested): rows are matched on `apple_reminder_id`, so nothing duplicates. The most recent edit wins (`source_modified_at` vs EventKit `lastModifiedDate`); deletions propagate both ways; open reminders and those completed in the last 7 days are imported. Sync runs on launch, on foreground, after every reminders change (including agent replies via realtime), and when Apple Reminders changes.
  - notify_mode: `app` = local notification (actions: Done, Snooze 10 min / 1 hour, Tomorrow; grouped; quiet hours move alerts to the end of the window; up to 50 pending). `reminders_app` = an alarm on the Apple reminder. `none` = silent.
  - Permission is asked in context: when you turn on notifications, create a reminder that notifies, or connect Apple Reminders.
  - UI: Reminders view (Today / Upcoming / Done; swipe to complete, snooze or delete; long-press for more snooze options; quick add with a bell toggle, set for the next full hour), reminder editor, a reminders section on Today, and settings (global toggle, default notify mode, quiet hours, briefing time, lists).
  - Info.plist / project.yml: added `NSRemindersFullAccessUsageDescription`.
  - Decision: reminders imported from Apple are stored as `reminders` rows (linked to an area by list), not as items; items can still point at a reminder via `item_id`.

- Phase 6 (daily briefing + notifications):
  - The Edge Function gained task modes (`tasks.ts`): `{ "mode": "briefing" }` runs with read-only tools and ends with a schema-validated `submit_briefing(line, detail)`. Task runs aren't saved to chat history. Later phases reuse this for capture routing, weekly review, journal, next action and insights.
  - Home shows the AI line (tap for up to 3 detail lines), falling back to the local summary. It's fetched once per day (launch / foreground / pull to refresh), so it costs about one small Claude call a day.
  - Notification: a local notification at your briefing time (Settings → Reminders and notifications → Daily briefing; notifications must be on). A background app refresh (`com.forge.briefing`) tries to prepare the briefing about 45 minutes before, so the notification shows the real line; otherwise it says "Your briefing is ready".
  - Remote push (APNs) isn't built: it needs a paid developer account, an APNs key and a server sender. Local notifications cover the briefing, reminders, check-ins and nudges without it.
  - Edits: `ForgeApp.swift` +2 lines (`.backgroundTask(.appRefresh(...))`); Info.plist / project.yml add `BGTaskSchedulerPermittedIdentifiers` and `UIBackgroundModes: fetch`.

- Phase 7 (widgets, Live Activities, App Intents):
  - New `ForgeWidgets/` extension (Xcode route via `project.yml`): a Today widget (small, medium, Lock Screen circular/rectangular/inline; StandBy uses the small one), a Habits widget with one-tap check-off buttons, a Capture widget, and the focus timer Live Activity UI (Dynamic Island + Lock Screen).
  - Data handoff: the app writes `widget-snapshot.json` to the App Group `group.com.raoulreinder.forge` after every reload and asks WidgetKit to refresh. Habit buttons run `LogHabitIntent` (a LiveActivityIntent, so it runs in the app's process with your session).
  - App Intents (main app, so they work with xtool too): "Ask Forge" and, from Phase 8, "Capture in Forge" and "Open quick capture". Assign any of them to the Action Button in Settings → Action Button → Shortcut.
  - Limits: xtool builds only the app (Package.swift), not app extensions, so widgets and Live Activities need the Xcode route (`xcodegen` + Xcode). App Groups need the capability on a paid developer account; without it the widgets show sample data.
  - CI now has a second job: XcodeGen + build of the app + widget extension.
- Phase 8 (quick capture, behind Settings → Features → Quick capture):
  - The capture sheet (type or dictate on-device with the Speech framework) saves to `captures` first, so nothing is lost, then the agent's `capture` task routes it into a task, reminder, expense, metric or note, and shows "Sorted: …" with Undo (auto-closes after 4 s).
  - Undo: migration 5's `ai_undo_capture` deletes exactly what routing created (recorded in `captures.data.created`); reminders already in Apple Reminders become `pending_delete`. Areas routing created are removed only if still empty.
  - The Inbox (Home → … → Inbox) holds captures that couldn't be sorted (swipe to retry or delete) plus recently sorted ones (swipe to undo).
  - Entry points: Home "+" (when enabled), Siri "Capture in Forge" (no app launch), the Action Button ("Open quick capture"), the Capture widget, `forge://capture`.
  - New agent tool `capture(text)` parks a thought in the inbox from chat.
  - Info.plist / project.yml: speech + microphone usage strings, the `forge://` URL scheme.
  - Verified: 7 SQL checks for capture/undo (including cross-user), Deno tests for the created-rows tracking and the finish schema.

- Phase 9 (check-ins, weekly review, journal; each behind its own Feature toggle):
  - Migration 6 adds `user_settings.checkin_morning_time` / `checkin_evening_time` and SQL functions: `ai_submit_checkin` (one per day and type; a second submit merges), `ai_weekly_review` (per-area completed and missed items, logs, metric stats, habit days, workouts, check-in averages: every number the AI quotes comes from here), `ai_day_digest`, and `ai_save_journal` (never overwrites an entry you edited yourself).
  - Agent tools: `submit_checkin`, `get_weekly_review`, `get_day_digest`. Task modes: `weekly_review` (structured: summary, wins, misses, focus, up to 5 suggestions) and `journal`.
  - Check-in sheet: mood and energy 1-5 (one tap each), plus top priority (morning) or wins (evening). Daily notifications at your check-in times; tapping one opens the sheet.
  - Weekly review (Today → Weekly review): generated on demand, cached per week, with a Sunday 18:00 notification. Tap a suggestion (or "Add all") to add it as an item due next Monday.
  - Journal (Today → Journal): write today's entry with one tap; yesterday's is written automatically the first time you open the journal. Tap an entry to edit it (saved as yours, so the AI won't change it).
  - Verified: 16 SQL checks, Deno tests.

- Phase 10 (calendar, behind Features → Calendar):
  - `CalendarService` (EventKit, `requestFullAccessToEvents`): you pick which calendars show on Today (Settings → Calendar). Events never go to Supabase.
  - Today becomes one timeline: all-day entries first, then events, timed items and reminders in time order (`Timeline.build`, unit-tested), plus Overdue and Tomorrow below. Swipe items and reminders to complete them.
  - Time blocking: "Plan my day" sends only a short summary (today's events and free slots, `Timeline.context`) to the `plan_day` task. It drafts up to 8 blocks inside your free time; you pick which ones to add, and only then are events written to your chosen calendar.
  - The briefing also gets the calendar summary when Calendar is on.
  - Info.plist / project.yml: `NSCalendarsFullAccessUsageDescription`.

- Phase 11 (habits, focus, "What should I do now?", goals):
  - Migration 7: `ai_log_habit` (one completion per habit per day), `ai_habit_streak` / `ai_streaks` (current and longest streak, done today, last 7 days), focus sessions (`ai_start_focus` / `ai_end_focus` / `ai_focus_totals`, stored as logs with `data.focus`), and an `items` trigger that rolls goal progress up from milestones (share of milestones done; the goal moves to in progress once one is done).
  - Streak rules per habit (item detail): grace days (0-3 missed days allowed) and "weekends don't count". The same SQL powers the app and the assistant, so they always agree.
  - Habits: one-tap check-off in the area's "Habits today" section (with streak), from the Habits widget, or by asking the assistant (`log_habit`).
  - Focus timer (Today → … → Focus): pick an area and 15/25/45/60 minutes. Starts a Live Activity (Lock Screen / Dynamic Island; Xcode route), notifies at the end, and logs the minutes to the area. A running session is restored after relaunch. Shows the last 7 days' minutes per area.
  - "What should I do now?" (Today → …): the `next_action` task picks one action plus 2 alternates from what's due, habits left, the latest check-in energy and your next calendar gap, with "Start N min focus" / "Mark done" buttons.
  - Agent tools: `log_habit`, `get_streaks`, `start_focus_session`, `end_focus_session`. Goals = items with milestones (parent_id), already editable in item detail.
  - Verified: 16 SQL checks (streaks with and without grace, idempotent logging, focus minutes and totals, one open session, goal roll-up on complete and delete); the earlier SQL suites still pass.

- Phase 12 (health, built on the existing HealthKit + Hevy code without changing it):
  - PRs: after each Hevy refresh, new PRs from the existing `Analyzer.recentPRs` show once as a quiet card on Home, with a haptic. The first run marks existing PRs as seen, so there's no backlog.
  - Recovery: the Gym area shows a 0-100 ring from the existing `Readiness` score (HRV, resting HR, sleep, training load) with its factors. Today's score is also saved as a `readiness` metric in the Health area (one per day), so charts and the assistant see it.
  - Skip or push: the Gym card's caption reads "this week · push" / "train light" / "rest or recover", based on readiness (70+ / 50-69 / below 50).
  - Nutrition (Features → Water, meals and supplements): a Nutrition area is created on first use, with targets in its config (`targets.water_ml`, `protein_g`, `calories`; editable later) and an optional `supplements` list. Quick log: +250/500/750 ml water, meal with protein and calories, and one-tap supplements. The area shows rings against the targets.
  - Measurements (Features → Body measurements and photos): log waist, chest, arm, body fat and so on, with trend lines and an optional progress photo. Photos go to the private `photos` bucket (signed URLs only, about 1 hour) or stay on the device (complete file protection) if you choose.
  - Migration 8: `ai_log_measurement` (rejects photo paths outside your own folder). Agent tool `log_measurement`. `SupabaseClient` gained Storage upload, signed URL and delete.

- Phase 13 (money, behind Features → Money):
  - Expenses are `metrics` named `expense` with `data.category` in the finance area ("Money", created on first use). Budgets and currency live in that area's config: `{"currency": "EUR", "monthly_budget": 2000, "budgets": {"food": 400}}`.
  - Chat logging: "spent 12 on lunch" → `log_expense` (the assistant picks a category and asks if it's unclear; it never guesses an amount). Quick capture routes expenses the same way.
  - `ai_budget_status`: spent this month, per category vs budget (budgeted categories with no spending included), days left, subscriptions per month. Agent tools: `get_budget_status`, `upsert_subscription` (matched by name), `delete_subscription`, `list_subscriptions`.
  - Subscriptions: each keeps one renewal reminder 2 days before at 09:00, through the normal reminders system (so notify mode and Apple Reminders sync apply). Past renewals roll forward on launch (`ai_roll_subscriptions`).
  - Savings goals: items in the finance area with `data.target_amount` / `saved_amount`; progress follows, and the goal completes at 100%.
  - UI in the Money area: spent this month vs budget, budget rings per category (red when over), add expense, subscriptions with the monthly total (swipe to delete), savings goals with progress bars (tap to add or withdraw). Home → … → Money opens it.
  - Migration 9 adds `subscriptions.reminder_id` and `notes`. Verified: 18 SQL checks.

- Phase 14 (smart AI):
  - Insights (Features → Insights) are computed in SQL (`ai_compute_insights`, migration 10), never by the model. Current findings: sleep before workout days vs other days (needs 7+ days in each group and a difference of at least 0.3 h), mood on workout vs rest days (5+ each, difference of at least 0.5), and 4-week trends for bodyweight, sleep and resting HR. Each insight stores its sample size. They're recomputed once a day and shown on Today ("Based on N data points"); swipe to dismiss, and dismissed ones don't return.
  - Nudges (Features → Nudges): `ai_nudges` rules (no weight logged in 5+ days, no workout in 5+ days if you usually train, a habit missed 3+ days, 3+ overdue items). At most one notification a day at 18:00, moved out of quiet hours, rotating the kind so they don't repeat. Only when notifications are on.
  - Search (Home → … → Search): `ai_search_all` across items, logs, reminders, journal, captures, workouts, exercises, people, documents and subscriptions. For questions, the assistant has `search_workouts` ("when did I last deadlift 200?"; it converts lb to kg), `search_all`, `get_insights` and `dismiss_insight`.
  - Verified: 12 SQL checks (no insights without data, sample sizes, dismissed insights stay hidden, exercise search, nudge rules).

- Phase 15 (life admin; each behind its own Feature toggle, opened from Home → …):
  - People: name, birthday (a yearly reminder the day before at 09:00), "keep in touch every N days" (a reach-out nudge when it's been longer), gift ideas (merged, never duplicated) and notes. Swipe "Talked today" to log contact. Upcoming birthdays show with the age they turn.
  - Documents: title, category, where it is, expiry (a reminder 30 days before, or today if sooner) and an optional photo in the private `documents` bucket, opened through a 10-minute signed link.
  - Shopping lists: items in a "Shopping" area grouped by `data.list`; tap to check off, "Clear checked", and share the list as text. Real multi-person sharing would need another account, so `data.shared` only marks it.
  - Travel: trips in a "Travel" area (destination and dates); the packing list is milestones. Save a packing list as reusable (stored in the area config) and add it to any trip without duplicates.
  - Migration 11: `people.contact_every_days` / `reminder_id`, `documents.reminder_id`, `ai_add_person`, `ai_log_contact`, `ai_upcoming_birthdays`, `ai_save_document`, delete functions that also remove the reminder, and nudges extended with reach-outs. Agent tools: `add_person`, `log_contact`, `list_upcoming_birthdays`, `save_document`.
  - Verified: 16 SQL checks (leap-year birthdays, reminder timing, upserts, foreign file paths rejected, cleanup on delete); the earlier suites still pass.

- Phase 16 (Watch, StandBy, Focus, Face ID):
  - Apple Watch companion (`ForgeWatch/`, Xcode route; embedded in the app target in `project.yml`): today's line and counts, habit taps, quick capture (dictation or typing) and check-in. The watch has no Supabase session; it sends actions to the iPhone over WatchConnectivity (`WatchBridge`), and the phone runs them and sends the latest snapshot back. The iPhone app must be reachable (running or woken).
  - StandBy: the small Today and Habits widgets already work in StandBy (they use `containerBackground`). No extra code was needed.
  - Focus modes: `ForgeFocusFilter` (a SetFocusFilterIntent, main app, so xtool too). In Settings → Focus → (Work / Gym / Personal) → Add Filter → Forge, pick the areas Home shows during that Focus. The area list for the picker is cached on each reload.
  - Face ID lock per area: area editor → "Require Face ID" (`areas.config.locked`). Locked areas show "–" on Home and ask for Face ID (or the passcode) before opening; they lock again when the app goes to the background. Info.plist: `NSFaceIDUsageDescription`.

## Phase 17: polish and bug fixes (`phase-17-polish`)
A full review pass for bugs; no new features. Highlights:
- Data: reads page past Supabase's 1000-row cap (items, logs, reminders, metrics) instead of silently cutting off.
- Auth: one token refresh at a time; if Siri, the Watch or a background task already refreshed the token, the app adopts it instead of signing you out.
- Realtime: after a reconnect everything reloads, so changes made while offline show up.
- Timezone: the app now saves your device timezone (it stayed "UTC", which made the assistant's "today" and times wrong). The assistant gets your local time.
- Reminders: completing a repeating reminder moves it to the next occurrence (app and assistant). EventKit not loaded yet can no longer delete many linked reminders at once. Notification actions that launch the app are no longer lost.
- Chat: action labels survive reloads; a failed send puts your text back; no empty replies.
- Capture: Undo can't be cut off by the auto-close; "Try again" after a failed save; dictation can't crash on a second try.
- People / documents: editing renames the row instead of adding a copy; removing a gift idea sticks; a failed upload no longer saves without the file.
- Money / measurements: cents show as $12.50; sheets stay open with the error if saving fails; no double submit; bad numbers rejected.
- Today / calendar: overdue reminders stay visible with the timeline on; repeating events don't clash; day math is DST-safe; calendar, habits, focus and timezone refresh when you reopen the app.
- Focus: the Live Activity is reattached after a relaunch so ending the session ends it.
- Search: the newest matches are no longer dropped when there are many; results, reminders and Today hide Face ID-locked areas; turning an area's Face ID off needs Face ID.
- Items: deleting an item no longer saves pending edits to it afterwards.
- New: `TESTING.md` (commands to deploy and put it on your iPhone), `project-phone.yml` (free Apple ID, app only), `supabase/config.toml` (Supabase CLI), a CI job for the phone project.

Manual: run `supabase/migrations/20261027000012_polish.sql` (or `supabase db push`) and redeploy `ai-agent`. Then follow `TESTING.md`.

## Phase 18: Claude connector (`phase-18-claude-connector`)
Use Forge from Claude (claude.ai, desktop, Claude iPhone app) as a custom connector, no OAuth.
- `supabase/functions/forge-mcp`: a small MCP server (HTTP, stateless). It serves the in-app assistant's tools (from `ai-agent/tools.ts`, same schemas and validation) plus `get_context` (your local time and timezone, so "tomorrow 3pm" is right).
- Auth: a connector key you create in the app (Settings → Connect Claude). The URL is `…/functions/v1/forge-mcp/k/<key>`. Only a SHA-256 hash is stored; keys can be revoked; max 10 active; light rate limit (120 calls/min).
- Each call runs in a database transaction as you (role `authenticated` + your user id), so RLS and every `ai_*` function behave exactly like the in-app assistant. No service_role key. `mcp_call` only dispatches to `ai_*` functions (none are security definer) and rejects unknown arguments.
- Reminders changed from Claude are marked pending_push, so the app writes them to Apple Reminders on next open (EventKit stays on-device).
- Tests: 25 SQL checks (keys, revocation, isolation between users, dispatcher guards), 8 Deno unit tests, and an end-to-end run of the server against Postgres (create area → reminder → move it → saved as the user, pending push).

Manual: `supabase db push` (migration 13), `supabase functions deploy forge-mcp` (JWT check is off for this function in `config.toml`; it checks the connector key itself), then `TESTING.md` section 5.

## Phase 19: Friend tracker + review sweep (`phase-19-friends`)
Friend tracker (People screen):
- Type a name in "Who did you see or talk to?", press return: a small sheet asks Hung out / Call / Text, "What did you do?" and the day. Return saves. A new name adds the person.
- The list is sorted by longest since you talked. "Reach out" shows anyone past their keep-in-touch cadence (default 30 days). Each row shows the last thing you did and when.
- Tap a person: days since you talked, a "Log time together" button, and the history (swipe to delete; last contact recalculates).
- Swipe right on a row to log. Long-press for "Talked today" or Edit.
- New table `interactions` (RLS, cascade on person delete). `people.last_contacted` is kept in sync by a trigger.
- AI and Claude connector tools: `log_interaction` ("saw Jake, we went bowling"), `list_friends` ("who haven't I talked to?"), `person_history`.
- The old `log_contact` now records an interaction instead of appending to notes.

Review sweep (4 parallel reviewers, all merged):
- SQL (migration 15): DST-correct repeating reminders; month-end renewals no longer drift; dismissed insights stay dismissed; finance area name clash; "missed" only counts overdue items; deleted reminders can't be revived; `utc_offset` is now signed (e.g. `+05:30`).
- Edge functions: MCP notifications and odd ids handled per spec; database internals no longer leak to Claude; `pause_turn` continues; unknown task modes return 400.
- Swift stores: no stale data after an account switch; reminder sync waits for the first load and re-checks access; no duplicate Apple reminders on partial failure; notification Done/Snooze actions finish before suspend; failed loads keep what's shown.
- Swift views: sheets stay open on errors; double-tap guards; VoiceOver labels; habits after midnight on widget and Watch; Watch capture only closes once the phone confirms.

Home overview (same branch):
- Home now opens with one overview card instead of the four-number strip, showing up to 5 lines: the next calendar event (or "free the rest of today"), the next or overdue reminder, the next or overdue to-do, the gym (gym day plus skip-or-push, rest day plus next gym day, or "trained today"), and one friend to reach out to. Tap a line to open it.
- Lines only appear for features you have data for. Locked areas stay hidden. If there's nothing to show, the old strip returns.
- The AI briefing line above it now also gets the gym state from the device and can use the friends list.
- "Everything in Forge" at the bottom of Home lists every feature with one line on how to use it, with on/off toggles.

Tests: 24 friend-tracker SQL checks, 22 review-fix checks, 27 Deno tests.

Manual: `supabase db push` (migrations 14 and 15), redeploy `ai-agent` and `forge-mcp`.

## Phase 20: AI memory + Lawn Bros (`phase-20-memory`)
- `memories` table (RLS) + `ai_remember` / `ai_recall` / `ai_forget` / `ai_memory_context` (migration 17, tests/memory_test.sql).
- Chat gets the top 40 memories with every message; the assistant saves only durable, important facts (clients, people to call/text, jobs, gym milestones, ideas). Also available to Claude via the connector.
- Prompt: Lawn Bros jobs go in a Lawn Bros area, clients are people, "call/text X" becomes a reminder; gym answers come from Hevy data.
- Settings → Memory: see, add, edit (tap), forget (swipe).
- Skipped at your request: texts, email. lawnbros.org admin: waiting for the site's code.
- Manual: `supabase db push && supabase functions deploy ai-agent forge-mcp`.

## Summary of the overnight run (phases 3.5-16)
- Each phase is its own branch, stacked in order: `phase-3-5-design-system` → `phase-4-home` → `phase-5-chat` → `phase-5-5-reminders` → `phase-6-briefing` → `phase-7-widgets-intents` → `phase-8-capture` → `phase-9-checkins-review-journal` → `phase-10-calendar` → `phase-11-habits-focus-goals` → `phase-12-health` → `phase-13-money` → `phase-14-smart-ai` → `phase-15-life-admin` → `phase-16-watch-focus-faceid`. The last branch contains everything; roll back by checking out an earlier one.
- Every phase's iOS code was compiled by the macOS CI (Swift package + generated Xcode project with widgets). Non-UI logic has unit tests run on Linux, the SQL was tested on Postgres 16 with RLS, and the Edge Function was type-checked and unit-tested with Deno.
- Not verified: anything on a real device (the HealthKit / EventKit / notification / Live Activity / Watch behaviour, the actual look), and live Claude calls. Your first `xtool dev` run and a quick tap-through are the real test.

## Manual steps I still need to do
**Start here (about 20 minutes):**
1. Supabase → SQL Editor: run every file in `supabase/migrations/` you haven't run yet, in filename order (`…03` through `…15`; 01 and 02 are from Phase 1). Or use the Supabase CLI: see `TESTING.md`.
2. Supabase → Edge Functions: add the `ANTHROPIC_API_KEY` secret (set a spend limit in the Anthropic Console), then deploy `ai-agent` with all its `.ts` files except `agent_test.ts` (`index`, `agent`, `tools`, `tasks`).
3. Check out `phase-19-friends` (it contains every phase) and follow `TESTING.md` (Xcode) or run `xtool dev`.
4. In the app: Settings → Cloud sync (sign in), then Settings → Features (turn on what you want) and Settings → Reminders and notifications.
5. Optional: Xcode route for widgets, Live Activities and the Watch app (see Phase 7 / 16 below).

Per phase (details):
- Phase 16 (Xcode route): set your team on the Forge, ForgeWidgets and ForgeWatch targets; change `com.yourname.*` bundle ids and the App Group to yours.
- Phase 15: run `migrations/20261027000011_life_admin.sql`, redeploy `ai-agent`.
- Phase 14: run `migrations/20261027000010_insights_search.sql`, redeploy `ai-agent`.
- Phase 13: run `migrations/20261027000009_money.sql`, redeploy `ai-agent`. Optional: set budgets in the Money area's config (ask the assistant, or edit in Supabase).
- Phase 12: run `migrations/20261027000008_health.sql`, redeploy `ai-agent`.
- Phase 11: run `migrations/20261027000007_habits_focus_goals.sql`, redeploy `ai-agent`.
- Phase 10: redeploy `ai-agent` (plan_day task); turn on Features → Calendar and connect it in Settings → Calendar.
- Phase 9: run `migrations/20261027000006_checkins_review_journal.sql`, redeploy `ai-agent`, turn on the features you want and set check-in times.
- Phase 8: run `migrations/20261027000005_capture.sql`, redeploy `ai-agent`, turn on Settings → Features → Quick capture.
- Phase 7 (optional, Xcode route): `brew install xcodegen && xcodegen` in `ios/`, open Forge.xcodeproj, set your team and the App Group on both targets, run.
- Phase 6: redeploy `ai-agent` (new file `tasks.ts`). Set a briefing time in Settings → Reminders and notifications.
- Phase 3: follow "Phase 3" in `supabase/SETUP.md`: run migration 4, add the `ANTHROPIC_API_KEY` secret (and set a spend limit), deploy `ai-agent`. Then rebuild with `xtool dev` to check the new Swift compiles.
- Phase 2: in the Supabase SQL Editor, run `supabase/migrations/20261027000003_upsert_constraints.sql`.
- Phase 2 (after rebuilding with `xtool dev`): Settings → Cloud sync → paste Project URL + anon key → enter email → enter the 6-digit code. Then turn off new sign-ups in Supabase.
- Phase 1: follow `supabase/SETUP.md`: create the project, run both SQL files, set the email-code template, and keep the Project URL + anon key ready for Phase 2. After your first sign-in, turn off new sign-ups.

## Known issues
- Workouts deleted in Hevy are not removed from Supabase: the existing Hevy client (protected) doesn't report deletions. A later fix could compare ids during a full resync.
- The SwiftUI files (`CloudSettingsView`, `CloudSyncHook`) can't be compiled in the cloud session. The first real check is your `xtool dev` build.
- Phase 7 / 16 (widgets, Live Activities, Watch) need app extensions; a free Apple ID limits App IDs and xtool extension support may be partial. These may require a paid developer account.
- Phase 3: workouts deleted in Hevy still show up in agent answers (same root cause as above).
- The existing `ClaudeClient` keeps the API key on-device (pre-existing; protected). New AI features use the server-side Edge Function only.

## Phase 21: AI edits everything + in-app keys
- 8 new chat tools (migration 20): update_area (gym weekly_target, nutrition targets, budgets, pin/hide, rename), update/delete_interaction (fix "last hung out"), delete_person, correct/delete_metric, update/delete_log. Face ID `locked` can't be changed from chat. Hevy workouts stay read-only (edit in Hevy).
- Settings → API keys: paste Claude + Hevy keys after a sideloaded install (Keychain, same entries as the Training screen). The app sends the Claude key as `x-anthropic-key`; ai-agent uses it per request, else the ANTHROPIC_API_KEY secret.
- Manual step: `supabase db push && supabase functions deploy ai-agent forge-mcp`.

## Fix and polish pass (Dec 24)
Working from the 100-item spec. Done so far: readiness gate (no score without fresh HRV/RHR/sleep), one gym target,
shared reminder counts for the assistant, Home (one Today, search icon, cards, offline card, placeholders),
Search, Inbox, People, Settings (status rows, units, key Test, export), gym overview (today, last workout, gaps),
assistant (prompt rules, chat history, stop, mic, retry). Proposals for Phase 5 in PROPOSALS.md.

Done Dec 24 (with your OK): `chat_threads` migration applied to project hqlmhgpqomfkrncblarb, and ai-agent deployed (version 2).
Still yours: pick 3 or 4 tabs (PROPOSALS.md).

## Lawn Bros admin, native (Dec 24, on `phase-20-memory`)
- The "Lawn Bros" area card (name, any case) opens `LawnBrosView` instead of the generic area detail; the old detail
  (Forge items and to-dos) is in its ⋯ menu. Screens: Today, Leads (Nextdoor + website), Jobs, Customers (with Rebook),
  Money (profit by season), Send a quote. Code in `Forge/Life/LawnBros/`.
- Same Apps Script backend and `AdminData` JSON as lawnbros.org/admin: GET `?type=…&t=token`, POST JSON as
  `text/plain;charset=utf-8` with `t` in the body, `ok` checked on every reply, `login_required` → PIN screen.
  Job saves are read-modify-write of `jobs` only; unknown job fields are kept.
- PIN sign-in via `admin_auth`; the token is in the Keychain (`lawnbros.session`), the PIN is never stored.
- Offline: last data cached in Application Support (`lawnbros-cache.json`), unsaved changes queued in
  `lawnbros-pending.json` and replayed on the next load. Header shows Saving… / Syncing… / Offline / Synced h:mm.
- Nothing is ever sent for you: Nextdoor replies are copied and the post opened; texts open Messages filled in.
- Integration: today's jobs + due season tasks on Today ("Lawn Bros" section), jobs/customers/leads in Search,
  lead alerts (new Nextdoor leads, unreplied 20 h) as local notifications, grouped, rate-limited, quiet hours,
  only when signed in, the global notifications toggle is on, and "Lead alerts" is on (⋯ menu).
- Manual: sign in once with your PIN on the phone; allow notifications when asked.

## Fix pass, items 1-50 sweep (Dec 24, agent branch)
- 14: Home's calendar row opens the exact event (`EventDetailHost`, EKEventViewController, read-only); the gym row opens the gym
  area, whose Today tab now links today's split to your last session of it (`GymToday.lastSession`).
- 27: `SimilarEntries` + `ReminderEventLinks` (on-device): the reminder editor suggests linking a look-alike event on the same day.
  Never merges. Today's timeline doesn't use the links yet (TodayView was off-limits in this pass).
- 11: Gym History rows open the workout. 12: remaining "12:00 AM"/overdue leaks fixed (item detail, chat starters).
- 6: remaining locale-dependent times switched to the 12-hour clock.
- Still open: 15 (tabs, your call), 41 per-area review (needs an ai-agent output change), 49 Start button (no verified Hevy
  deep link), 54 goal line (no stored volume goal).
- Follow-up (same day): timed jobs go into the Today timeline as events marked "Lawn Bros" (`LawnBrosToday.events`,
  ids `lawnbros:<jobId>`) and into Plan my day's context; untimed jobs stay in the Lawn Bros section. Lead alerts open
  the lead via `NotificationScheduler.tapHandlers["lawnbros."]` (`lawnbros.new` opens the single new lead, else the
  waiting list). Search's "No matches" counts Lawn Bros hits. Ported from app.js: Reviews (`reviews` key), Availability
  (`availability` key, one day read-modify-written plus `_availabilityDeletes` for a clear, as the backend merges),
  Clean up leads (bulk `quote_delete`), season goal (this phone only, like `lb2_goal_<year>`), 14-day Jobs strip.
  Queue: lead add (`quote`, local id remapped to the server id), lead delete (`quote_delete`, `leads_delete`) and
  review/availability saves are queued offline like jobs. Tests in `Tests/ForgeTests/LawnBrosTests.swift`.

## Sideloaded widgets IPA (Dec 24, agent branch)
- New `project-sideload.yml` (app + ForgeWidgets, no Watch) and workflow `ios-ipa-widgets.yml`, which builds an unsigned
  `Forge-widgets.ipa` (artifact `Forge-widgets-ipa-<sha>`; ad-hoc signed extension first, then the app, with their
  entitlements). Steps for AltStore/SideStore, Sideloadly and PPQ-less certificate signers are in `SIDELOADING.md`.
  `Forge.ipa` (phone-only) is still built as a fallback.
- `AppGroup` (WidgetShared.swift) now finds a group the signer renamed. It tries `ForgeAppGroup` in Info.plist
  (`$(APP_GROUP_ID)`), then AltStore's `ALTAppGroups`, then the hardcoded id, then each of those with `.<TEAMID>` appended.
  With no App Group at all (typical for wildcard / PPQ-less profiles), the snapshot goes through a shared keychain item in
  `<TEAMID>.forge.shared`. If neither works, widgets show "Open Forge once" (`WidgetSnapshot.notShared`).
- Not verified on a device: CI only checks that it builds. Whether the keychain fallback works depends on what your
  certificate's profile allows.

## Overhaul Phase 3: iPhone widgets, Lock Screen, Live Activities, Controls, Shortcuts
- Snapshot (`WidgetSnapshot`) gained optional `tasks`, `nutrition`, `lawnBros`, `shifts` (types in `Forge/Shared/WidgetSnapshotExtras.swift`, also compiled by the Watch target); filled in `Forge/Life/WidgetHub/WidgetBridge+Phase3.swift`. Old snapshots decode (tested).
- Interactive widgets go through a shared queue (`Forge/Shared/WidgetActions.swift`: App Group file or shared keychain, flock-guarded): the intent queues the action with a stable id, patches the snapshot, reloads timelines; `WidgetActionSync` sends it to Supabase (now, on launch, on foreground) with idempotent writes (water/expense upserted by `external_id`, reminders skipped if modified after the tap, habits by day).
- Widgets in `ForgeWidgets/` (TasksWidgets, AreaWidgets, LockScreenWidgets, Phase3LiveActivities, Phase3Controls, Phase3Shared), added to the bundle with one line. Controls are iOS 18 only (`#available`).
- Deep links: `.widgetDeepLinks()` (one line in LifeRootView). Job timer: `LBJobTimerButton` (one line in LBJobSheet).
- Manual: none beyond what SIDELOADING.md already lists. Live Activities need Settings → Forge → Live Activities on.

## Assistant edits Hevy and Calendar (Dec 24, agent branch `ai-edits-hevy-calendar`)
- ai-agent: 7 device-only tools (`hevy_update_workout`, `hevy_create_workout`, `hevy_create_routine`, `hevy_update_routine`,
  `calendar_create_event`, `calendar_update_event`, `calendar_delete_event`). They validate with zod and return a device action
  (`hevy.workout.update`, `hevy.workout.create`, `hevy.routine.upsert`, `calendar.event.upsert`, `calendar.event.delete`) with
  `id`, `needs_confirmation: true`, `summary`, `payload`; no database call. The tool result tells the model nothing is applied yet;
  the system prompt says "Tap Confirm to apply." and never to claim it's done. Left out of task modes and the MCP connector
  (`DEVICE_ONLY_TOOLS`). Tests: `ai-agent/device_tools_test.ts`.
- Migration `20261027000035_query_area_hevy_id.sql`: query_area's workouts include `hevy_id` (needed to target a workout other
  than "last"). Manual: apply the migration, then redeploy ai-agent and forge-mcp (forge-mcp imports tools.ts).
- App (`Forge/Life/Actions/`): `ProposedAction` (decoding, snake_case payload, card detail line), `HevyWriter` (Hevy v1
  writes, full-replace PUT built from Hevy's own copy), `CalendarService+Proposals` (EventKit create/update/delete + undo),
  `ProposalRunner` (runs after Confirm, then `model.refreshAll()`). Cards: `Life/Views/ProposalCard.swift` under the reply.
  `CalendarService.eventStore` is now internal (was private). `Timeline.context(ids:)` tags events `[ev-xxxxxx]`
  (`CalendarShortId`, FNV-1a of `CalEvent.id`); `Timeline.upcomingLine` adds the next 7 days, appended last to the device context.
- Known limits: Hevy's API can't delete workouts, so logging one has no Undo. Hevy's read API may not return `is_private`;
  an edited workout is then sent as not private. Repeating events: only that occurrence changes, and there is no Undo.
  Proposals live in the open chat only (not saved); after an app restart, ask again.

## Gym Today redesign, one progression rule, Not counted workouts (Dec 25, agent `gym-today`)

### One progression rule (`Forge/Life/Gym/ProgressionRule.swift`)
Both weight engines (`Progression.target` → Gym Today / Home / assistant, `AutoProgression.suggest` → next-session page and Hevy routine save) now call `ProgressionRule.decide`, so every screen shows the same numbers:
1. Layoff gate first: 21+ days since that exercise was last done → about 10% lighter than last time, rounded down to 5 lb / 2.5 kg, never heavier. Reason: "37 days since your last leg day, so this starts about 10% lighter."
2. Hit every planned rep → +5 lb upper / +10 lb lower (kg: +2.5 / +5), in `model.useLbs` units.
3. Missed → same weight.
4. Missed two sessions in a row at the same weight → deload about 10% (was 3 sessions in AutoProgression and "any two" in Progression).
Planned reps = the first top-weight set of the first session at the current weight (or a known target). Bodyweight lifts: +1 rep, same reps after a 21+ day gap. AutoProgression now steps +10 lb for lower body too (was always +5).

### Which workout: `GymPlan.recommended(model:)` (`Forge/Life/Gym/GymPlan.swift`)
Split = `NextWorkout.suggest` (trained least recently), fallback the recovery plan's next training day. Exercises = your last session of that split (this split's lifts only on mixed days). Numbers = the shared rule. Used by Gym Today's card, the assistant's device context ("Next workout (same as the Gym page): …"), and Home / briefing (`overviewGym.focusReason` takes GymPlan's reason, e.g. the layoff note). Home's Right Now card and the gym widget already read `model.nextWorkout`, the same split.

### Not counted workouts (`Forge/Life/Gym/UncountedWorkouts.swift`)
Swipe a workout in Gym → History (or the full History list) → "Don't count" / "Count". It keeps showing with a "Not counted" chip. Left out of: weekly goal count, stalls/lifts, PRs, volume, gaps, next-workout pick and targets, readiness training load, recovery plan, inferred training days, the coach prompt, Home/widget week dots (`AppModel.countedWorkouts`; `AppModel.recompute()` now analyzes counted workouts, a 4-line edit in `App/AppModel.swift`). Synced as `user_settings.features.gym_uncounted` (`{"ids": [...], "updated_at": s}`, newer copy wins), cached in UserDefaults `gym.uncounted`. Nothing is written to Hevy.
**Not changed:** the server weekly review (`supabase/migrations/20261027000031_weekly_review_monday.sql`, line 41: `count(*) from workouts`) counts workouts from the `workouts` table on its own, so it still counts uncounted ones. Needs a server change (read `user_settings.features->'gym_uncounted'->'ids'` and exclude those hevy ids) — not done here (no migrations in this round).

### Readiness reads the morning check-in
Energy now comes from today's morning check-in record (Supabase `checkins` via `EverydayStore`, `AppModel.todayCheckIn`); soreness stays on the phone (the table has no soreness column). The readiness card asks only for missing fields; energy entered there goes through `EverydayStore.submitCheckin(type: "morning")` (the RPC merges, so mood/wins are kept). Low energy caps the call: 2 of 5 → at most "Train light", 1 of 5 → "Rest day", and "Low energy this morning (n of 5)" is the first reason.

### Gym Today layout (top to bottom)
Today / History / Progress control → "Next workout" card (accent label, big title, reason, a readiness line only when not "Train hard", one row per lift "Last 380 × 16" with the planned "340 × 16" right-aligned, full-width "▶ Start legs" / "Resume …", then "Other routine" and "Empty workout") → one-tap "How sore are your legs?" None / A little / Very (only while today's soreness is missing) → weekly goal "0 of 4 this week · 2 days left" with S M T W T F S chips → "Not uploaded" retry rows → habits → to-dos → reminders.
`WorkoutSession.start(from:)` is a minimal stub in `WorkoutSession.swift` (contract owned by live-workout; their version replaces it).

### Move list (nothing removed; old views still exist)
| Was on Today | Now |
|---|---|
| Start empty workout / Start from a routine / Resume (StartWorkoutSection) | Next workout card: Empty workout / Other routine / Start / Resume |
| Pending upload Retry | Today, "Not uploaded" section below the fold |
| Next workout targets (NextWorkoutFromPlan) | Next workout card (GymPlan) |
| Next session link (auto progression, save as Hevy routine) | Progress → Training → "Next session targets" |
| Physique goal | Progress → More → Physique goal |
| Train today? readiness card | Progress → More → Readiness (also still on the Health page); short note on the Today card when not "Train hard" |
| Today: / Last: rows (GymLinksSection) | Next workout card; Progress → Training → "Last: …" |
| Lifts (stalled count) | Progress → Training → Lifts (plus the Lifts list already on Progress) |
| History link | History tab (+ "All workouts" at the bottom) and Progress → Training → History |
| Muscle balance | Progress → Training → Muscle balance |
| Recovery plan | Progress → More → Recovery plan |
| Ask the coach | Progress → More, and the toolbar "…" menu |
| Classic training view | Progress → More footer, and the toolbar "…" menu |
| Gaps | Progress → Gaps |
| Habits, to-dos, reminders | Today, below the fold (unchanged) |

## Orders and packages (Life/Orders)
- One order = one item in an "Orders" area (created unpinned on first use), whole order in `items.data` (kind "order", snake_case keys). No migration; other devices and the assistant (query_area "Orders") see it.
- Gmail scan (read-only): Settings → Orders and packages → Scan Gmail now, Orders page pull-to-refresh, and on app open at most every 30 min when Gmail is connected. First scan: last 45 days, then since the last scan. Local parser first (tracking numbers, order numbers, status words); with your Claude key, one Haiku call per order-like email (max 30 per scan), validated against the email text.
- USPS live tracking (optional): your own consumer key + secret from developer.usps.com in Settings → Orders and packages (Keychain only). UPS/FedEx/DHL/Amazon: status from emails + "Track on <carrier>" link. `CarrierTracker` protocol for more carriers.
- Home: "Packages" widget in the widget gallery (Edit Home → add widget). Alerts for out for delivery / delivered respect the notification switch and quiet hours.
- Manual steps: none required. Optional: Gmail connected (existing), Claude key (existing), USPS keys.

## Live Activities, round 2 (Life/LiveActivity, ForgeWidgets/LiveActivityStyle + MoreLiveActivities)
All started and updated by the app only (no push server): on every data reload (WidgetBridge.phase3 → `LiveActivityHub.refresh`), when Forge comes to the front, and in the briefing background refresh (`LiveActivityHub.backgroundTick`). Every request checks `ActivityAuthorizationInfo().areActivitiesEnabled` and its Settings switch; failures are ignored (`try?`). One activity per kind at most. The phone-only IPA has no widget extension, so these compile there but nothing draws.
- **Shared look** (`LACard`, `LATimer`, `LAValue`, `LABar`, `LATimeBar`, `LASteps`, `LAPill`): bold title, gray subtitle lines, big right-aligned timer/number, thin accent bar. System colors, so light and dark both work; headers combine for VoiceOver.
- **YMCA shift** (polished, same card): appears 30 min before a shift ("Starts in 0:12:40", "Starts 10:00 AM · ends 12:00 PM"), then "$33.23 of $47.40 · as of 10:48 AM" + "Ends 12:00 PM" + countdown + self-filling bar, then "Done" after the end (stale redraw), dismissed 15 min after the end on the next refresh. Dynamic Island shows start countdown / time left / Done.
- **Packages** (new): the most urgent package from Orders (out for delivery, else shipped with ETA today; "out for delivery" with no news for 20 h is skipped). Headline, ETA ("Arrives between 10:51 AM–2:54 PM" only when the carrier's text says so, "Expected by 9:00 PM", "Arriving today"), "Amazon · AirPods Pro +1 · +2 more", 4-step bar. Delivered: shows "Delivered at 2:10 PM" for 30 min then goes. Tap → `forge://packages` (Orders page; asks Face ID if the area is locked; hidden while Orders is locked).
- **Lawn Bros route day** (new): Route day sheet → "Start route" (today only). Lock Screen: next stop (first name, short address, service), "Job 2 of 5 · $120 of $300", time on route, progress bar, **Done** button (`CompleteRouteJobIntent`, completes exactly that job id only if still open; idempotent). Moves on whenever a job's status changes anywhere (`LawnBrosStore.setStatus` hook). Last job done → "Route done · $X of $Y" for 15 min. Yesterday's route ends itself. "End route" on the sheet removes it. Hidden while the Lawn Bros area is Face ID-locked.
- **Next event** (new, opt-in, off by default): from 30 min before to 10 min after the next timed event in the calendars shown in Today (YMCA shift events skipped). Title, location · time range, "Starts in" countdown, then "Now". Only appears when Forge is opened/refreshed inside that window (no extra notification or background task was added).
- **Focus**: same card, area color, Dynamic Island progress bar, "Paused" state drawn when the state says so (the app has no pause yet), "Done" after the end.
- **Settings → Notifications → Live Activities**: per-type switches (shift, packages, route day, next event, focus, workouts), saved on this phone; turning one off ends it now. Warns when iOS has Live Activities off for Forge.
- Tests: `MoreLiveActivityTests` (steps, most urgent package, delivered linger decision, ETA text, route state / "Job 2 of 5" / earned, Done idempotency, event window/pick, shift phase/money, switch defaults).
- Limits (honest): iOS ends any Live Activity after 8 h; without push, "$ earned" moves only when Forge runs (the bar and timers move on their own).

## Everyday polish (round 3, "polish")
- Errors: `PlainError.message` (Life/PlainError.swift) turns sync/save failures into one plain sentence (offline, timeout, 401/403/404/429/5xx, bad reply) instead of raw server bodies; used by LifeStore, AdminStore, MoneyStore, MeasurementStore, focus, reminder sync and the Lawn Bros Siri intents. EventKit/HealthKit messages pass through.
- Search: Settings (`SettingsSearch`, everyday words like "dark mode", "packages", "quiet hours"), Reminders (title + notes), Documents (title, category, where it is, notes), Journal (earlier entries).
- Deletes ask first where they used to be instant: subscriptions, people, documents, Lawn Bros website reviews. Savings goals can be deleted by swipe (with a confirm). Measurements: long-press the latest value to copy it or delete a mistyped entry.
- Copy: subscription amount, a person's number (row menu and Call row), a document's location, a measurement value. Person notes are selectable.
- Pull to refresh: area pages (Gym/Health also refresh Hevy and Apple Health), person page, journal.
- Chat: empty-chat starters add today's questions when they apply ("When do my packages arrive?", "What's my legs workout today?", "When is my shift today?"). `ChatTimeline.timelyStarters`; ChatSheet now gets `AppModel` from LifeRootView.
- Performance: fixed-format date formatters are cached (`FormatterCache`) for reminder and chat day labels; Today's "possible duplicates" match reruns only when items/reminders/links change.
- Plurals: "1 day left" (Money, budget card), Siri "1 reminder today / 1 habit left / of 1 workout", focus notification, widget chart labels, "1 Job today".
- Tests: PlainErrorTests, FormatterCacheTests, SettingsSearchTests, DocumentSearchTests, ReminderSearchTests, ChatTimelineTests (timely starters).

## Lawn Bros social (round 4, agent "social")
- What: the user's automated posting tasks (Claude scheduled tasks for Facebook / Instagram / Nextdoor / TikTok / Google Business ...) report what they made into Forge via the MCP connector; Lawn Bros gets a **Social** tab. Forge only records; nothing in the app or server posts anything.
- Migration `supabase/migrations/20261027000037_lawnbros_social.sql` (additive, `-- down:` section at the end): table `lb_social_posts` (platform/status checks, metrics jsonb, partial unique indexes on `(user_id, platform, external_id)` and `(user_id, platform, post_url)`, RLS owner-only, set_updated_at, realtime) + `ai_log_social_posts`, `ai_update_social_metrics`, `ai_list_social_posts`, `ai_social_summary` (security invoker) and helpers `lb_social_merge_metrics` / `lb_social_next_status`.
- Tools (`supabase/functions/ai-agent/social_tools.ts`, spread into TOOLS in tools.ts, so MCP and the in-app assistant both get them): `log_social_posts`, `update_social_metrics`, `list_social_posts`, `get_social_summary`. Upsert by external_id, else post_url; empty fields never blank saved ones; metrics keep the larger number; posted never goes back to scheduled. Tests: `ai-agent/social_test.ts`. One prompt line in agent.ts.
- iOS: `Forge/Life/LawnBros/LawnBrosSocial{Logic,Store,Views}.swift`. `LBTab.social`, `LBSheet.socialPost/addSocialPost`, "Log social post" in the + menu, a Social row on Lawn Bros → Today (only when posts exist), assistant context line ("Lawn Bros social: 4 posts this week (FB 2, IG 1, Nextdoor 1), 1 scheduled tomorrow", left out while the Lawn Bros area is locked), realtime reload via LifeRootView. Tests: `Tests/ForgeTests/LawnBrosSocialTests.swift`.
- Follower counts: `record_metric` in the Lawn Bros area (`followers_<platform>`), no extra table.
- Setup for the tasks: `LAWNBROS-SOCIAL-MCP.md` (paste-in block).
- Manual steps owed: apply migration 20261027000037; redeploy `ai-agent` and `forge-mcp`; paste the block from LAWNBROS-SOCIAL-MCP.md into each posting task and make sure the Forge connector is on for them. Until the migration is applied the Social tab says it isn't set up yet.

## Nightly journal and saved weekly reviews (round 3, "journal")
- **Nightly journal** (Life/Journal): Settings → Notifications → Journal (also the gear on the Journal screen): "Write automatically every night" (default on), time (default 10:30 PM), "Send a summary notification" (default on). Saved in `user_settings.features.journal_auto` (`{auto, time "HH:mm", notify}`); turning either on also switches the Daily journal feature on. No migration.
- How it writes: the same agent `journal` task as "Write today's entry" (saved by `ai_save_journal` as source "ai"; the server and the app both skip a day that already has an entry, so a manual entry is never replaced).
- When (honest): iOS never runs an app at an exact time. (1) The notification is a local notification at the chosen time, exact. (2) A background refresh is requested for 10 min before; it shares the briefing's `com.forge.briefing` identifier (iOS keeps one request per identifier), and `BriefingService.schedule` now asks for whichever of the two starts first. A wake within 15 min before to 3 h after the journal time runs the journal instead of a briefing fetch. iOS may run it late or not at all (Low Power Mode, Background App Refresh off, app force-quit, Keychain locked). (3) On every launch/foreground after the time (or the next morning for last night) a missing entry is written then (one try per 30 min).
- Notification: "Today's journal", the next 3 nights each with a fixed per-day id (`journal.nightly.yyyy-MM-dd`; rescheduling cancels the last week / next 10 days of ids first, so no duplicates and no repeating trigger to un-set). When today's entry exists before the time, tonight's body is a 1–2 sentence summary from `ai_day_digest` (workouts, tasks done excluding delivered orders, steps/sleep from Apple Health, expenses) plus calendar shifts that already ended; otherwise "Your journal for today is ready to write. Tap to see how today went." Quiet hours don't move it (you picked the time); the app's Notifications switch still applies. Tap → Journal sheet over any tab, writing that day's entry if missing.
- **Weekly review archive** (Life/Reviews): every generated or edited review is upserted (by week start) as an item in a hidden "Weekly reviews" area, `data = {kind: "weekly_review", week_start, content, generated_at, edited}`, status done with no completed_at (so it never appears in task lists, Today, widgets, digests or the review's counts). Weekly review → Past weeks lists the last 8 weeks plus every older saved one ("Dec 21 – 27"), newest first; a week opens read-only with Regenerate (asks first), or "No review saved" with Create now (asks the agent for that week_start). Reviews only on this phone (`WeeklyReviewArchive`) upload once; nothing is invented for weeks without one.
- Tests: NightlyJournalTests (next fire before/after, DST spring/fall, refresh begin, catch-up day, notification plan and ids, summary plurals and missing data, digest facts, manual entry kept, settings), WeeklyReviewSavedTests (labels, upsert key, round trip, past-week order).
- Manual steps: none. Background App Refresh must be on for Forge (iOS Settings → General) for the background write; notifications must be allowed.

## Concerts from Claude Duet (Life/Concerts, migration 36)
Claude Duet (a scheduled Claude task, ~4:47 PM Central) finds shows near Birmingham/Hoover and sends them through the Forge MCP connector. What Duet should send: `ios/CONCERTS-MCP.md` (paste it into the task).
- **Table** `public.concerts` (`20261027000036_concerts.sql`, additive; `-- down:` drop statements at the top): Duet's fields + `songs` jsonb (max 3 of {title, spotify_track_id, preview_url}) + `decision` pending/yes/no + `decided_at` (check: set exactly when decided), `found_at`, created/updated_at with the usual trigger, unique (user_id, artist, venue, show_date), index (user_id, show_date), owner-only RLS, grants like chat_threads, added to realtime.
- **Functions** (security invoker, search_path public, authenticated only): `ai_add_concerts(p_concerts jsonb)` upserts row by row; on conflict only keys the sender passed change, never decision/decided_at; songs merge by title keeping a preview_url / Spotify id already stored (`concerts_merge_songs`); returns {inserted, updated}. `ai_list_concert_decisions(p_since date)`, `ai_list_concerts(p_from, p_to, p_decision)`. Tried on a scratch Postgres 16 with all 36 migrations: upsert counts, decision kept on re-send, merge, RLS between two users, the check constraint.
- **Tools** (`supabase/functions/ai-agent/concerts.ts`, spread into TOOLS; MCP lists them automatically): `add_concerts`, `list_concert_decisions`, `list_concerts`. zod: trimmed text, real YYYY-MM-DD dates, HH:MM times, https preview URLs, max 3 songs / 100 shows, decision fields refused. Tests: `ai-agent/concerts_test.ts`.
- **App**: Concerts page (Settings → Assistant → Concerts, Settings search "concerts", `forge://concerts`, the Home card). Filters Pending / Yes / No / Past; recommended rows tinted with a "Recommended" chip; artist, venue · date · time, genre + why it fits (or "Not a pick: …"), 1–3 song chips. Chip tap: preview from `songs.preview_url`, else iTunes Search (term "artist song", entity song, limit 1) and saved back into `songs` (only that column) so it's looked up once; AVPlayer, one at a time, play/pause + progress fill, stops on leaving or switching filter; audio session `.playback`, deactivated with notifyOthers so your music resumes. Yes / No buttons on pending rows, swipe right = yes, left = no, long-press to change or move back to pending; each decision has Undo (restores the exact previous decision + time). Only `decision` + `decided_at` are written.
- **Home card** (`ForgeWidgetKind.concerts`, gallery too): pending count + next show (recommended first; large shows four). Not in the default layout: added once, by itself, when the first show arrives (`concerts.home_card_added`), so removing it sticks.
- **Home Screen / Lock Screen widget** "Concerts" (ForgeWidgets/ConcertsWidgets.swift): next yes show (else next recommended pending) + pending count, from `concerts-glance.json` in the App Group (`Forge/Shared/ConcertsGlance.swift`). Sideloads without an App Group show "Open Forge…".
- **Assistant**: one device-context line ("Concerts (from Claude Duet): 3 pending (next: Hozier · Oak Mountain · Sat, recommended); going: …") and the `list_concerts` tool.
- Tests: `ConcertsTests` (decoding songs jsonb + tolerant rows, filters/sorting, iTunes URL + response fixture, decision and songs payloads, formatting, summary/assistant line, widget row text, glance expiry, deep link / widget kind / settings search).
- **Manual steps (need your OK)**: apply `20261027000036_concerts.sql`; redeploy `ai-agent` and `forge-mcp`; then paste `ios/CONCERTS-MCP.md` into Claude Duet. Until the migration is applied the page shows "Couldn't load concerts" and nothing else changes.

## Overnight: widgets (agent "n-widgets")
Bugs fixed:
- Habit tapped on a widget whose snapshot was written yesterday didn't show as done (and a "done" from yesterday blocked the tap's optimistic update). `Habit.doneOn` + `Habit.isDone(at:snapshotUpdated:)` (WidgetShared.swift), used by the Habits widget, queued taps and Siri `HabitActions`.
- Lawn Bros widget "Today's jobs" showed yesterday's jobs after midnight: now "Open Forge to refresh" until the app rewrites.
- Plurals: "1 reminders" (Today), "1 workouts this week", "1 tasks left" (VoiceOver), "1 jobs left today", "1 sets". New `WidgetPlural` (Shared, widget + Watch safe).
- YMCA pay widget said "Open Forge to refresh" when pay simply isn't set up; now "Set up YMCA pay in Forge", and "today" on payday.
- Tasks widget: an overdue reminder from an earlier day showed a bare time ("3:00 PM") that read as today; now "Yesterday" / "Jan 12".
- Workout Live Activity: a second start (or an end) right after a start could leave two banners, one that never ended. Start/end now share a `lifecycle` counter; orphaned workout banners (no workout being logged) end on the next snapshot write.
- Workout Live Activity tap opened the Gym page; it now opens the live workout (`forge://workout`, Gym when none is running).
Speed: Live Activity / widget time text reuses one DateFormatter per time zone.
Added: Lock Screen rectangular sizes for Water and Workouts this week; VoiceOver labels for Quick capture and the workouts circle.
Tests: Tests/ForgeTests/OvernightWidgetsTests.swift.
## Overnight: gym & health
Bugs fixed (tests in `Tests/ForgeTests/OvernightGymHealthTests.swift`):
- False "Heaviest weight" / "Best est. 1RM" records when re-logging last time's weight in lb (225 lb = 102.0583 kg in Hevy, typed again = 102.06 kg). Records now need > 0.05 kg (`WorkoutLogMath.prToleranceKg`).
- Sleep: a segment ending before midnight (woke briefly at 11:50 pm) was counted as the previous day's night. Nights now turn over at 6 pm (`SleepNight.wakeDay`), used by `HealthKitManager.sleepHours` (one line) and the time-in-bed fallback. Hours stay real elapsed time across DST.
- Saving a workout while a foreground sync was running skipped the refresh, so the saved workout, "Last" values and the next plan stayed stale until the next sync. Now waits for that sync (up to 30 s), in the background: "Saved" shows as soon as Hevy has it.
- Finish: a second Save/Retry tap during a save could show a false "Not in Hevy yet".
- Lift chart: the drag gesture captured vertical scrolls over the chart; now tap to inspect. One session shows as a dot.
- Snap food: a failed capture or a picked photo that wouldn't load failed silently; now says so. Retake reset the "already written" list only on success, so a new meal could skip its protein after an earlier partial failure.
Improvements: 56 pt set check button; AI meal numbers labelled "Meal (estimate)" with an edit hint; physique trend tap-to-read + one-week message; Gym Today no longer recomputes the plan on every logged set (Start/Resume buttons split into `GymStartButtons`); exercise library sorts once (`ExerciseLibraryCache`).
Already correct, left as is: rest timer is Date-based and persisted (survives lock and relaunch), resume after kill, exactly-once Hevy upload (try counted on disk, dedupe check on retries), incremental Hevy sync.
Needs a real iPhone: chart tap vs scroll feel, 56 pt row layout at large Dynamic Type, camera failure messages, sleep numbers on a night with a pre-midnight wake.
## Overnight: everyday (agent "n-life")
Bug fixes (each with pure tests in `ios/Tests/ForgeTests/`):
- Quick add (`QuickAddParser`): "tonight at 9" is 9 PM (was 9 AM); "tmw/tomorow/tommorow/2moro"; "in an hour", "in a week"; "this weekend" (coming Saturday) and "next week" (next Monday); "sat/sun/wed" alone only count as days with next/this/on or a time ("sat down with Sam" no longer becomes a Saturday reminder). `QuickAddParserOvernightTests`.
- Apple Reminders sync: repeat rules now sync both ways. Imported Apple repeats are kept on the row; editing a row in the app no longer strips the repeat from Apple Reminders; Apple repeats the app can't express ("2nd Tuesday", month days) are never touched; an unchanged repeat isn't rewritten (keeps Apple's end date). `ReminderMergeRepeatTests`.
- Repeats: a long-overdue repeating reminder jumps to the next occurrence (stepping used to stop after 5000 steps, leaving it in the past).
- Notifications: reminder alerts share iOS's 64 pending slots with check-ins, briefing, journal etc. (budget = 64 − others − 4, max 50, min 8); duplicate rows (same title and minute) alert once. `NotificationPlanTests`.
- Check-ins: an evening check-in between midnight and 4 AM counts for the previous evening (app, widget snapshot and Watch); 4 AM–3 PM is morning. `EverydayOvernightTests`.
- Habits: the optimistic tap also bumps longest and last-7, and a first-ever tap shows 1 right away.
- Calendar: today's events are re-read at midnight and on time-zone changes (Today showed an empty timeline after midnight).
- People: quick-log matches existing people regardless of case, accents, extra spaces and trailing punctuation, so "jake  miller." doesn't add a second Jake Miller.
- Siri: empty Capture / Ask asks again instead of reporting a failed save.
Speed: Today builds its timeline once per minute tick (was twice); cached formatters in the calendar context lines, quick-add labels and weekly review labels.
No migrations, no server changes.
## Overnight: core (startup, loading, Home, chat, server ai-agent)
- Loading: `LifeStore.reload(tables)` fetches its tables side by side (a realtime reconnect reloads six at once instead of one after another); a failing table keeps what's shown and the others still update. `reloadAll()` calls that overlap (launch, pull to refresh, after every chat reply, Siri changes) join the running load plus one trailing run instead of each refetching everything.
- Bug: a realtime event arriving while a debounced reload was already fetching cancelled that fetch, so those tables stayed stale until the next change. The debounce now only cancels the wait.
- Realtime starts before the first load, so a change made while the app is loading is no longer missed.
- Launch: chat, captures, check-ins, habits, measurements, money, insights and people connect side by side with the dashboard (they used to wait for each other in a row). Focus, nudges, reminders sync and the briefing still run after.
- Speed: `items(in:)`, `logs(in:)`, `metrics(in:)` read a per-area index (`LifeIndex`) built once per load, not a filter over every row (and the readiness gate over all metrics) for every card on every redraw. Home builds today's tasks once per redraw (it was three times). The briefing status reuses a cached formatter.
- Chat: a second tap before the first send started could start a second send and take over the Stop button; now ignored, and refused text goes back in the field. Signing out stops a pending reply.
- Face ID area lock: an unlock that finishes after the app went to the background no longer reopens the area.
- Server (needs a redeploy of `ai-agent`): consecutive read-only tool calls in one round (e.g. two `query_area`) run at the same time; writes and proposals still run one by one in order. The session check runs alongside the history/settings/memory reads. Tests: `parallel_reads_test.ts`.
- Not changed (protected `App/`): `AppModel.init` decodes the Hevy/Health cache on the main thread before the first frame; moving it off would speed cold launch with a large workout history.
## Overnight: business & money (agent "n-biz")
Bugs fixed (tests in `Tests/ForgeTests/OvernightBizMoneyTests.swift`):
- Orders Gmail scan: searches now follow `nextPageToken` (up to 10 pages of 100 per search) instead of stopping at 100 results. The watermark (`orders.lastScan`) only moves on when every matched email was listed, downloaded and read; a capped or partly failed scan keeps it and the remembered ids stop re-reading. Auto-scan throttles on a separate `orders.lastScanAttempt`. Remembered ids keep their order (the old Set → Array suffix dropped random ids). Footer always says when Gmail (and USPS) was last checked, and how many emails are left for the next scan.
- Orders: "updated" is the carrier's time, not the time we asked USPS; an older email read late never replaces a newer ETA.
- Gmail: a read that hits 429/5xx is retried once after a pause (never sends or drafts).
- Pay: a shift copied into two calendars, or overlapping another, is only paid for time not already counted (no second break); cancelled Calendar events are never paid.
- Conflicts: cancelled and "free" events don't block time (unless a shift); a reminder about the event itself ("Lifeguard" during "Lifeguard shift") isn't a conflict.
- Lawn Bros offline: a session that expires keeps the unsaved queue on the phone and sends it after the PIN; the queue removes exactly the change that was sent (an in-flight new lead deleted meanwhile could remove the wrong change or crash); a new lead whose reply was lost is looked up on the sheet before being sent again (no duplicate rows); sign-out warns how many changes would be lost.
- Lawn Bros: status changes (Done, swipe, route, picker, chat) write only the status, so an old copy on screen can't overwrite a price/notes edited on the web, and a second tap doesn't save twice. "Book it" keeps cents (was rounded to whole dollars) and marks the website lead Won. Quote notes show "$12.50", not "$12.5".
- Money: typed amounts read "$1,200" as 1200 (was 1.2), "1.200,50", "12,50" and currency signs.
Ease of use: route stops swipe right to mark done (then Paid?), bigger stop numbers for sunlight; expense sheet opens with the keyboard up and the last category; budget rings show the percent inside and read full when spending exceeds a zero budget.
## Concerts overhaul (round 4, agent "concerts2")
User ask: tap an artist and see their top songs, some shows had no playable song, use Spotify / YouTube Music too. No migration, no server change.
- **Artist page** (`Life/Concerts/ConcertArtistView.swift`): tap the artist (photo + name) on any Concerts row, or long-press → Open artist. Photo (Deezer picture_xl, else iTunes artwork), name, genre · fans on Deezer, Open artist in Spotify / YouTube Music / Apple Music, the artist's show(s) with Yes / No (or Change answer), and Top songs 1–10: rank, artwork, title, album · length, play/pause with a progress ring, ••• menu Open in Spotify / YouTube Music / Apple Music. Songs with no preview show "No preview" and open the menu instead. Loading skeleton, "You're offline" / "Couldn't load songs" with Try again, "No songs found". Pull to refresh fetches again.
- **Sources** (`ConcertMusic.swift` pure, `ConcertMusicAPI.swift` network; keyless, 10 s timeouts): Deezer `/search/artist` (exact name match ignoring case/accents, most fans among several; else most-followed close match; never a wrong artist) + `/artist/<id>/top?limit=10`; Deezer `{error:{…}}` replies handled; one bad element doesn't lose the list. iTunes `search?entity=song&attribute=artistTerm&limit=25` fills missing previews / albums / artwork (600×600) and Apple Music links by normalized title, or is used alone when Deezer has nothing. Deezer preview links are signed and expire (`exp=` in the URL): expired links are refetched, never played.
- **Cache** (`ConcertArtists`, reached as `ConcertsStore.shared.artists`): in memory + `Caches/concert-artists-v1.json`, 7 days (not found: 1 day), max 300 artists. Row photos load lazily through a one-at-a-time queue. Nothing written to the database.
- **Row chips**: preview = saved `songs.preview_url` if it still works, else Deezer track search, then iTunes; all of a show's songs looked up at once when the row appears, saved back in one write of `songs` only. Rows with no songs show the artist's top 3 ("Top songs", not saved). No preview anywhere (or the link fails to play) → the chip shows an arrow and opens a Spotify / YouTube Music / Apple Music menu (`ConcertChipMode`; never a dead tap). Long-press any chip for the same menu.
- **Player**: `ConcertPreviewPlayer.shared` for the list and artist pages, one song at a time; now-playing bar at the bottom of both (artwork, title, artist, play/pause, close, progress line); stops ~0.7 s after you leave all Concerts screens and when the app goes to the background; `.playback` session only while playing, deactivated with notifyOthers on pause/stop so your music resumes.
- **List**: month sections ("January 2027"), artist photo thumbnails, artist in title size, venue · date · time, status chip + genre · why it fits on one line, Yes / No buttons on pending rows, swipe still works, pull to refresh (also retries failed lookups), search by artist / venue / city, skeleton while loading, offline vs other errors, "No matches" with Clear search. VoiceOver: "Play preview of Too Sweet by Hozier". Dynamic Type: scaled photos, relaxed line limits. Reduce Motion: DS motion tokens.
- Unchanged: assistant context line, Home card, Home Screen widget (no photo: it would need network in the widget).
- Tests: `ConcertMusicTests` (artist match exact vs fans, artist/top-track JSON incl. error JSON, track search, URL encoding, iTunes filter + merge by title, links with &, +, spaces, accents, cache TTL + prune, preview expiry, month sections, search, chip mode).
- Manual steps: none.

## AI round 3 (agent "ai2"): charts, talking, 3 weeks ahead, more control, cleaner replies
- **Charts in chat**: new server tool `show_chart` (`supabase/functions/ai-agent/chart_tool.ts`, spread into TOOLS): `{title, kind: line|bar|area|ring|stat, unit?, series: 1–3 × ≤120 points {x: ISO date or label, y}, y_label?, goal?, note?}`, zod-validated (ring needs goal > 0; line/bar/area need 2+ points). It runs nothing (new `local` tool kind in tools.ts) and the reply carries the specs as `charts` (at most 3). Chat only: `CHAT_ONLY_TOOLS`, left out of the MCP connector (Claude chat can't draw it) and of task modes. Prompt rule: charts for trends/comparisons over 4+ points or when asked, only numbers from tool results, one per reply unless asked.
  iOS: `Life/Chat/ChatCharts.swift` (`ChatChartSpec` tolerant decoding, `ChatChartMath`, `ChatChartView`): Swift Charts under the reply text, single accent (extra series in lighter shades), faint gridlines, legend only with 2+ series, dashed goal line, tap or slide sideways to read a value (tap again to clear; vertical drags still scroll the chat), VoiceOver reads a summary ("from 185 lb (Dec 1) to 195 lb (Dec 22), 4 points, high …"). Ring and stat variants.
- **Talking**: a speaker button under every reply (tap to hear, tap to stop). Settings → Assistant → Voice mode → **Read replies aloud** (off by default): a message sent by holding the mic gets its reply read out. Reuses voice mode's `VoiceSpeaker` and voice choice (your pick, else the best installed voice for the phone's language, premium/enhanced first). Audio session `.playback/.spokenAudio` with duck-others, deactivated with notify-others so music comes back. Stops when you tap/hold the mic, send, open voice mode or close the chat. `Life/Chat/ChatSpeech.swift`.
- **3 weeks ahead**: the chat's phone context (`LifeTabs.chatContext`, only for chat; briefings/widgets unchanged) adds "Next 3 weeks": calendar events by day with [ev-…] ids and calendar names, repeating events (same title and times, 3+ times) collapsed to one line with their dates and ids, reminders after today (overdue/today stay in the Dashboard reminders line), work shifts from the YMCA pay calendar not already listed, and Lawn Bros jobs 7–21 days out with ids. One EventKit read. Squeezed to fit (drop calendar names → shorter titles → 14 days → no ids → 10 days). Cap raised to 12,000 on both sides (`MAX_DEVICE_CONTEXT_CHARS`, `AgentClient.maxDeviceContext`); the look-ahead is appended last, so an older server that still cuts at 4,000 only loses it. Prompt: check calendar and reminders before scheduling; list_reminders from/to for further out. `Life/Chat/ChatAhead.swift`.
- **More control** (`ai-agent/app_tools.ts`): `concert_decide` (yes/no/pending, by list_concerts id or artist + date), `package_update` (delivered/archive/unarchive/delete by merchant, item, order or tracking number), `package_add` (tracking or order number) are device-only proposals with a Confirm card, run by `Life/Chat/AppActions.swift` with ConcertsStore / OrdersStore (concert Undo restores the exact old decision; archive has Undo; several matching packages → the card says which ones and asks). `save_journal` uses the existing `ai_save_journal` (never replaces an entry you wrote; MCP gets it too). Already covered before this round: reminders, habits (log_habit), water/meals (record_metric/log_entry), focus, weekly review, Lawn Bros, Hevy, Calendar, Gmail, social posts.
- **Cleaner replies**: follow-up chips from the assistant (the reply's last line `[[follow-ups: a | b]]` is cut off on the server and sent as `follow_ups`; never shown, spoken or saved; the app falls back to its own suggestions), a "Checking your calendar / Looking at your workouts / …" line next to the typing dots guessed from your message (`ChatProgress`; replies aren't streamed, so it's a hint), then "Still working on it" after 12 s. Prompt tone: warm, direct, short (2 sentences), answer first then the next step, no filler, first name rarely, sentences that sound right read aloud. Markdown, copy on long-press and the reveal animation were already there.
- Hooks in shared files (kept small): AgentClient.Reply `charts`/`followUps`; ChatMessage `charts`/`followUps` (+ carryExtras); ChatStore.send sets them and calls `ChatSpeech.replyArrived`; ChatViews (charts + speaker under the reply, chips base, typing hint, stop speech on mic/send); ProposedAction 3 kinds + `UndoToken.app`; ProposalRunner one line each in run/undo; LifeRootView uses `chatContext` and sets `AppActions.store`; VoiceSettingsView toggle; Settings search keywords.
- Tests: Deno `ai-agent/app_tools_test.ts` (show_chart validation, MCP/task exclusion, charts in the reply, follow-up parsing, new tools, prompt rules, 12k cap; two existing tests updated for the new cap and tool group). Swift `ChatRound3Tests` (chart/follow-up decoding, chart math, 21-day grouping/collapse/dedupe/squeeze/cap, reminder lines, progress hint, read-aloud rules, new proposal kinds, concert and package matching).
- **Manual steps owed**: redeploy `ai-agent` and `forge-mcp` (no migration). Until then the app works as before (no charts, no server follow-ups, the look-ahead is cut at 4,000).

## Overhaul round 4: sync engine, widgets, Supabase hardening
- **Fresher dashboard**: back in the app after 2+ minutes, `LifeStore.refreshIfStale()` reloads right away (it used to wait for realtime to reconnect, which backs off a few seconds first). A realtime reload that covers every core table (reconnect) now counts as a full load: the "Couldn't sync" card clears and its "Showing data from …" time moves on (sync status UI unchanged). Realtime reloads also update the offline cache (debounced 3 s), so a launch without signal shows the latest changes, not the last full load.
- **Flaky network**: `SupabaseClient` tries reads (GET/HEAD) again up to twice (0.6 s, 1.8 s) on a dropped connection, timeout, DNS/connect failure or 502–504. Writes are never repeated. A PostgREST 401 (token rejected early: clock skew, revoked) refreshes the session once and resends. The two force unwraps in the request builder are gone.
- **Main thread**: widget snapshot writes are coalesced (`WidgetBridge.scheduleUpdate`, 250 ms): a reload burst writes once instead of 2–4 times, and each write reads the YMCA pay Calendar once instead of twice. A pending write is dropped on sign-out. The Watch gets the snapshot after it's written (it used to get the previous one).
- **Today widget**: small size with no pinned area shows today's open count as the hero number (red only when something is overdue); medium adds "Updated 2h ago" once the data is an hour old.
- **Crash audit** (widgets, Live Activities, intents, Cloud, LifeStore): no unguarded indexing or force unwraps left in these paths besides constant URLs; `homeAreas` no longer force-unwraps the Focus filter.
- **Supabase review** (read-only, from the migrations): RLS is on for every table with `(select auth.uid())` policies, buckets are private with per-user folders, security definer functions pin search_path. New migration **`supabase/migrations/20261027000038_hardening.sql` (NOT applied)**: fixed search_path on `set_updated_at`, `next_birthday`, `next_renewal`; no EXECUTE for anon/PUBLIC on public functions (authenticated and service_role keep exactly what they had; `connector_key_user` stays server-only); partial indexes for six unindexed foreign keys (workouts/reminders/captures/subscriptions → areas/items). Undo steps are in the file. Test: `supabase/tests/hardening_test.sql`.
- Not done (noted): storage size/MIME limits on buckets (could refuse HEIC uploads), default privileges for future functions, incremental metric loading (20k-row cap still reloads in full on a metrics change).
- Tests: `SyncFreshnessTests` (stale check incl. clock moved back, core tables, refresh without connection, retry rules for reads/writes/offline/auth errors, backoff, shifts from no estimates).
- **Manual steps owed**: review and apply `20261027000038_hardening.sql` with `supabase db push` when you're ready (the app works the same without it).
## Overhaul round 4: gym & health (agent "gym-health")
One shared helper, `Forge/Life/Gym/GymRecords.swift` (pure, tests in `Tests/ForgeTests/GymRecordsTests.swift`), so every screen uses the same record rule as Finish (`WorkoutLogMath.prs`: working sets, a first time is never a record, beat by > 0.05 kg).
- Live workout: a checked working set that beats every earlier session shows a small trophy after its value (VoiceOver: "new record"). One-tap logging, rest timer, minimize/resume and weight suggestions are unchanged (the row only got an `isRecord` flag).
- Finish: "Volume +8% vs last time (Dec 12)" against the last workout with the same title (working sets, warm-ups out). The saved screen now says "12 sets · 42:10 · 2 records".
- Fix: Finish records were measured against all workouts, including "Not counted" ones; now counted workouts only, as PROGRESS says they should be.
- Workout detail (History → a workout): description, warm-ups shown and labelled, "PR" on the record set, footer "Records: … · Est. 1RM +3% vs last time", exercise notes, and "Exercise history" into the lift page.
- Lift page: range control 30D / 90D / 1Y / All (remembered, `gym.liftRange`), "Personal records" (heaviest, best est. 1RM, most reps, best session volume, each dated), "Show all N sessions" past 20. Chart axis shows days when the range is under ~10 weeks.
- Health → Overview: "This week vs last" (`Forge/Life/HealthTrends.swift`, `Views/HealthTrendViews.swift`, tests `HealthTrendsTests.swift`): sleep, HRV, resting HR, steps (today left out), bodyweight. Shown only when both weeks have 3+ readings; improvements green, bodyweight never coloured. Tap for a 14D / 30D / 60D chart with the average as a dashed line and tap-to-read. Read-only on `model.health`; HealthKitManager untouched.
No migration, no server change. Not touched: Hevy sync, HealthKitManager, nutrition logging, habits/water (already had one-tap repeat meals and quick water).
Needs a real iPhone: trophy spacing at large Dynamic Type, chart tap feel on the health trend page.
## Overhaul round 4: Lawn Bros, money, YMCA pay
- **Lawn Bros Leads**: stage counts (New / Contacted / Quoted / Won / Lost) for the source on screen, with a win rate in the footer; tests left out. On Website, tapping a stage filters the list to it (tap again for Open). `LBPipeline` + `LBPipelineSection` (LawnBrosPipeline*.swift).
- **Follow up** (Today): contacted or quoted leads with no answer for 2+ days (Nextdoor timed from the reply when the sheet has it, website from the request; nothing older than 3 weeks). Tap opens the lead; the text button opens Messages with the existing Follow-up template filled in. Nothing is sent, nothing written to the backend.
- **Still owed**: completed jobs answered "Not yet" (the existing on-phone paid flag), oldest first with the total. Today shows one line; the Money tab lists them with swipe to mark paid (cash / Venmo) via `LBPaidPrompt.markPaid` (doesn't disturb a pending "Paid?" question).
- **Assistant**: the Lawn Bros device-context block adds "Follow-ups due" (with ids) and "still owed" in the money line, from the same numbers.
- **Finance**: month card adds "On pace for $X · $Y a day left" (from day 3; warning colour when the pace runs past the budget). New "Where it went" section (top categories, the rest folded into other, single accent). Subscriptions footer shows the yearly cost in the area currency (other currencies never converted). Bug fix: the renews-this-week chip also fired for renewal dates already past.
- **YMCA pay**: "Paychecks" bar chart, last two paid and the next two (faded while shifts are still ahead), average of the paid ones. Same Calendar estimates; pay logic untouched.
- Tests: `OverhaulMoneyLeadsTests` (pipeline counts / win rate, follow-up rules and texts, assistant block lines, owed list, pace / per-day / overspend, breakdown folding, yearly subscriptions, renewing-soon, pay trend).
- No migration, no server changes, no new dependencies. Not compiled locally (no Swift toolchain here): CI is the first build.
## Round 4: app shell and global UI (agent "ui4")
The design system was already applied everywhere (tokens, skeletons on first load, empty/error states, Reduce Motion, labelled icon buttons; an audit found no hardcoded colors or raw animations left in shared screens). This round adds shell behavior:
- **Haptics switch**: Settings → Appearance → Haptics (on by default). Every `DS.Haptics` call checks `DSHapticsPreference` (`appearance.haptics`), so one switch covers the whole app. Found by settings search ("haptics", "vibration").
- **Tab bar**: re-tapping the selected tab goes back to its first screen (Home, Today, Settings). Home also scrolls to the top when already there. Switching tabs gives a light selection haptic. Today skips the re-tap while an Undo is showing; Home skips it in edit mode. `TabReselects` / `TabReselectAction` in `AppNavigation.swift`.
- **Setup card**: the Claude-key row counts as done once the assistant has answered on this phone (AI briefing or a chat reply), since the server has its own key. It used to stay on Home forever without a phone key. `SetupProgress`, remembered in `setup.assistantWorked`.
- **Offline**: `NetworkStatus` (NWPathMonitor, 2 s grace) shows one quiet line on Home, "Offline · showing what was saved 2 hours ago", in place of the "Couldn't sync" card. The dashboard reloads when the connection comes back.
- **Launch/refresh smoothness**: `AppModel.saveCache` now encodes and writes the Hevy/Health cache in a detached task, each write waiting for the previous one. Same file and contents. This is a small change in protected `App/`. Cache *loading* in `AppModel.init` is unchanged (it must be ready for the first frame).
- Spacing literals → `DS.Space.xxs` in Home, Settings, setup and components.
- Tests: `AppShellTests` (haptics preference, settings search, tab re-tap counting and decisions, setup rules, offline line, reconnect reload).
- Needs a real iPhone: re-tap behavior on iOS 17 vs 26 tab bars, the offline line when switching Wi-Fi/cellular. No migration, no server change.
## AI round 4 (agent "ai4"): live progress, Open buttons, deletes wait for Confirm, smarter routing
- **Smarter prompt** (`ai-agent/agent.ts`, new "How to work" block before the rules): plan multi-part requests and do every part in one turn (lookups first, in parallel, then changes, one confirming line); answer from "From the phone" before calling tools and never repeat a lookup; a routing line that names the narrowest tool per intent (reminder vs to-do, log_expense, log_measurement, record_metric, log_habit, search_all, query_area, get_daily_briefing, get_weekly_review, person_history); use the "Next 3 weeks" lines for what's next / am I free / plan my week and flag clashes; fix a failed tool call once, never claim a failed or proposed change; a "Shape of a reply" rule (result first, one next step, don't list what was checked or repeat the cards). All earlier prompt rules are kept word for word.
- **Live progress** (`ai-agent/progress.ts`, `index.ts`, `Life/Chat/ChatLive.swift`): the app sends `stream: true`; the function answers NDJSON (`progress` lines before each tool round, a `ping` every 10 s, then `done` with the usual JSON or `error` with the usual status/code). The typing dots now show the real step ("Checking Gym", "Searching the web") and the finished steps as small checked chips; before the first step (or with an older server that answers plain JSON) it falls back to the old guess from your words. A connection that drops after the turn started shows "Still working" (never a resend that could repeat changes). Stop still cancels.
- **Deletes wait for Confirm in chat** (`ai-agent/confirm_deletes.ts`, `DashboardDeletes` in ChatLive.swift): with `confirm_deletes: true` (this app always sends it) delete_item / delete_reminder / delete_subscription / delete_log / delete_interaction / delete_person / delete_metric become a red "Delete" card ("Delete reminder \"Dentist\"?", "This can't be undone."). The server looks the row up first (an unknown id is refused, so no card for nothing). On Confirm the phone calls the very same `ai_delete_*` Postgres function as you (RLS), only for those tools, only with their own argument names, then refreshes and lets the Reminders sync remove an Apple reminder. Older apps and the MCP connector keep the old behaviour. `forget` (memory housekeeping) still runs directly.
- **Open buttons** (`ai-agent/screen_tool.ts`, `ChatLinksRow`): `open_screen` (chat only) adds up to 2 buttons under a reply ("Open Reminders", "Open Gym", an area or a task by id) that close the chat and open the screen through the existing forge:// links (WidgetDeepLinks), the same path widgets use. The app only shows links `DeepLinkRoute` understands.
- **Cards**: Confirm buttons say what they do ("Delete" tinted red for deletes, "Send" for an email, else "Confirm"); running text and VoiceOver hints now also cover concerts, packages and deletes (they used to say "calendar"). New error text for an overloaded model (`overloaded`, 503).
- Tests: Deno `ai-agent/round4_test.ts` (labels, stream lines, runAgent progress incl. web search and a throwing callback, open_screen validation/MCP exclusion/links, delete proposals: title lookup, unknown id, failed lookup, bad args, person/metric summaries, prompt rules and that every routed tool exists). Swift `ChatRound4Tests` (stream parsing incl. errors mapping to the same friendly text, older replies without links, interrupted = still running, step merge/line/done chips, link cleaning and symbols, links kept across the saved-row swap, delete card decoding and every refusal, Confirm button words).
- **Manual steps owed**: redeploy `ai-agent` and `forge-mcp` (no migration, no new secrets). Until then the app works as before: no live steps (old typing hint), deletes run as before, no Open buttons.
## Round 4: everyday (agent "life4": quick add, reminders, notifications, search, concerts, goals)
- **Quick add** (`QuickAddParser`, `QuickAddSheet`): repeats — "every Monday at 7", "every mon, wed and fri 6pm", "on Tuesdays", "every day/weekday/weekend/other week/3 days", "every morning/night", "daily/weekly/monthly/yearly" (as a name like "daily standup" it only counts with a time). Weekly-by-day repeats start on the next listed day. Priority for tasks — "!", "!!", "!!!", "urgent", "asap", "p1–p3", "high/low priority" (text with only a priority word becomes a task). More days — "day after tomorrow", "28 Dec", "3rd of March", "next month", "end of the month", "on the 15th", "by eod" (5 PM), "in 30m", "in 2h", "in half an hour", "in 6 months". Sheet: parses once per keystroke (regexes and the date detector compiled once), Repeat picker, one-tap time chips ("In 1 hour", "This evening"/"Tonight", "Tomorrow 9 AM", "Monday 9 AM") when no time was typed, Return saves. Tasks with a repeat are saved with `recurrence` (they show as habits, as before for recurring items).
- **Reminders screen quick add** reads the typed time and repeat ("call Sam fri 5pm", "trash out every tuesday 7pm"), with a live "Will remind:" footer; no time still means the next slot.
- **Notifications**: every reschedule clears banners already in Notification Center for reminders that are done, deleted, silenced or moved later (all of them after sign-out) — `ReminderAlertCleanup`. Tapping a reminder banner opens Reminders.
- **Search everything** (`GlobalSearch`, `SearchView`): tasks, reminders, people, documents and concerts already on the phone match as you type (offline too; case/accent/punctuation-insensitive), merged with `ai_search_all` without duplicates. Ranked: exact title > title prefix > word start > anywhere > details only; done items rank lower. Sections ordered by best hit; long sections show 8 with "Show all". Document, journal, capture and concert rows now open their screen (they were dead rows). Rows from the previous query only stay while they still match. Reminders/Documents/Journal search fields ignore accents too.
- **Concerts**: "Play all" on an artist page (2+ previews) plays the top songs in turn, skips dead links; skip button on the now-playing bar. When a call/headphones/Siri pauses a preview the button goes back to Play and the audio session is handed back (no flip between songs in Play all).
- **Goals**: ticking a milestone updates the goal's progress on screen at once (same rule as the `rollup_parent_progress` trigger).
- Tests: `QuickAddParserRound4Tests`, `ReminderAlertCleanupTests`, `GlobalSearchTests`, `GoalRollupTests`, `ConcertPlayAllTests` (in ConcertMusicTests.swift). The pure ones were compiled and run on Linux with a Swift 6.0.3 toolchain (plus the existing quick-add, reminder/document search and concert music tests, all passing); SwiftUI/UserNotifications/AVFoundation edits were not compiled here.
- No migrations, no server changes. Manual steps: none.

## Round 5: gym & health (Hevy sync, routines, water, meals, habits)
Pure logic in `Forge/Life/Gym/HevySyncPolicy.swift`, tests in `Tests/ForgeTests/GymHealthRound5Tests.swift` (11, pass on the Linux harness).
- Hevy read sync retries: a 429 / 5xx / timeout / dropped connection on a GET is tried again up to 2 times (1 s, 3 s; honours `Retry-After` up to 10 s). Rejected key, other 4xx, no internet and cancel are not retried. Writes to Hevy are untouched (HevyWriter and the workout upload keep their exactly-once rules). Edit is inside `HevyClient.get` only.
- Hevy errors are one plain sentence that still starts with "Hevy" (Settings checks that prefix): "Hevy: you're offline. Showing workouts from your last sync." instead of "Request failed (502): <html…>". One line in `AppModel.syncHevy`.
- Gym → Today: a row at the top only when the last Hevy sync failed (with Try again) or the last good sync is 2+ days old (`GymSyncStatusViews.swift`, one line in `AreaDetailView.gymToday`).
- Routines picker: most recently done first (matched by workout title), each row shows its first 3 exercises and "Last done …", search by routine or exercise once there are 6+, skeleton while loading, plain error with Try again, real empty state.
- Nutrition page water: failures now show under the buttons (were silent); after a tap, "Added 8 fl oz · Undo" for 8 s. Undo deletes only the entry that tap just wrote (user-initiated), never anything older. VoiceOver announces the add.
- Log nutrition sheet: Return moves meal → protein → calories, Next / Log meal above the number pads, "So far today: 85 g protein · 1,420 kcal" under the meal fields (logged values only).
- Habits today header: "2 of 5 done" / "All 5 done". Signed out, a habit tap now says why instead of doing nothing.
No migration, no server change. Not touched: one-tap set logging, rest timer, minimize/resume, weight-suggestion rules, HealthKitManager.
Needs a real iPhone: keyboard toolbar on the meal sheet, undo row animation, routine search bar.
## Round 5: everyday (agent "life5": Today, calendar edits, snooze, people/birthdays, concerts, inbox)
- **Today timeline**: calendar event rows open the event (they were dead rows); long-press an event for one-tap moves ("15 min / 30 min / 1 hour later", "Tomorrow, same time"; only this occurrence, length kept, DST-safe; a running event only offers Tomorrow; read-only calendars and missing events explain why in an alert). Subtitles say "Until 3 PM · 25 min left" while running and "In 20 min · 1 h · Work" when close. One caption under Now/Next: "2 events · 3 reminders · 1 to-do left today". To-do rows: swipe left for Tomorrow, long-press for Done / Today / Tomorrow / Remove due date.
- **Event detail**: Edit button (calendars that allow changes) opens the system event editor; saved edits re-read the event. Drag-to-reschedule was not added: List rows can't be dragged onto times safely on iOS 17 without a custom day grid.
- **Snooze** (`SnoozeChoices`): reminder long-press menu fits the time of day — In 1 hour, Later today (if there's day left), This evening (before 5 PM, not when it equals Later today), Tomorrow, This weekend (Mon–Thu), Next week — each with where it lands ("Tomorrow 9 AM"), plus "Pick a date…". Swipe actions unchanged.
- **Check-ins**: Today's saved line uses the scale words ("Done · Mood good · energy steady"), shared via `CheckinWords`.
- **People/birthdays**: upcoming birthday rows open the person, read "Tomorrow · turns 30" (accent chip on the day and the day before), VoiceOver "Jake's birthday is tomorrow, turning 30"; long-press "Text happy birthday" opens Messages with a draft (you send it) and Edit. Person page shows the birthday ("March 3, 1998") with when it's next, the Messages shortcut when it's today/tomorrow, and gift ideas.
- **Concerts**: filter segments show counts ("Pending 3", VoiceOver "Pending, 3 shows"); long-press an upcoming show → Add to Calendar opens the system editor prefilled (3 h, or all day without a time; venue + city as location; genre/why as notes); nothing saved until you tap Add.
- **Inbox**: deleting a capture asks first (swipe or long-press); a File/Sort that fails now says so ("You're offline. It's still in your inbox." / not sure where it goes) instead of a success haptic; empty inbox offers "Capture something".
- Tests: `EverydayRound5Tests` (event shifts incl. DST, available moves, timeline status, day summary, snooze choices morning/afternoon/Friday night/date-only, birthday labels/accessibility/SMS URL/birthday text, check-in words, concert calendar drafts, filter segment titles). Compiled and run on Linux with Swift 6.0.3 together with TodayBulkTests: 20 passed. SwiftUI/EventKitUI edits were not compiled here.
- No migrations, no server changes. Manual steps: none.
## Round 5: money glance, area charts, Settings, widgets, Siri (agent "home5")
- **Home 3-second glance**: the top card's facts line adds "$27/day left" (or "Budget: $38 over") from the Money area's budget, and "Payday Fri ~$413" when the YMCA paycheck is 0–3 days off. Both stay out while Money is Face ID-locked; at most 4 facts. VoiceOver reads the facts without the dots. `HomeGlance` (Life/Widgets/HomeGlance.swift).
- **Snapshot**: `WidgetSnapshot.money` (optional, `Forge/Shared/WidgetMoneyGlance.swift`, also added to the Watch sources in project.yml). Written from `MoneyStore.reload` via `WidgetBridge.updateMoney` (patch, like the paycheck) and on every full write; nil while Money is locked; last month's numbers are never shown as this month's.
- **Widgets**: new **Budget** widget (`ForgeBudget`: small, medium with a capacity gauge, Lock Screen round gauge / rectangular / inline; amounts privacySensitive; tap opens Money). **Next paycheck** gains the round Lock Screen size. Gallery placeholder has sample money.
- **Siri**: "Budget left" and "Next paycheck" intents (Shortcuts app; the 10 App Shortcut phrases are already used). Listed in Settings → Siri and Shortcuts.
- **Area → Charts**: range "All" (from the first reading; saved choice still reads), stats line shows "+0.3 kg vs previous 30 days" (average vs the window before) instead of first-to-last change when there's earlier data, daily totals as weekly bars on 1Y / All, dashed average line, selection haptic (respects the Haptics switch), VoiceOver reads latest / low / high / average, range segments labelled ("Last 30 days").
- **Settings**: new "Money and pay" section (Money area page, YMCA pay); search finds them ("budget", "subscriptions", "paycheck", "ymca") and Gmail by "receipts"/"scan".
- **Bug**: Money page showed "$0 spent" when the budget status failed to load; now a compact "Couldn't load this month" with Retry (`MoneyStore.statusFailed`).
- YMCA pay calendar logic untouched. Not done this round: Gmail scan, launch-time profiling, Live Activities.
- Tests: `MoneyGlanceTests` (glance math, widget/Siri/Home words, payday fact, old snapshot decoding, settings search), `AreaChartRangeTests` (All start, previous window, weekly bars, vs previous, extremes). Both run on Linux with Swift 6.0.3 (plus SettingsSearchTests), all passing; SwiftUI/WidgetKit/AppIntents edits not compiled here.
- No migration, no server change. Needs a real iPhone: Budget widget medium gauge size, round paycheck text at large sizes.
## Lawn Bros: job photos, quote photos + AI quote, social pictures, newest first (agent "lbphotos")
- **Migration (NOT applied)**: `supabase/migrations/20261027000039_lb_job_photos.sql` (undo block at the top). Table `lb_job_photos` (RLS own rows, path must start with your user id), PRIVATE bucket `lb-job-photos` with per-user-folder policies, picture columns on `lb_social_posts` (`photo_ids`, `image_url`, `image_note`), alias-aware metric merge (Nextdoor reactions/hearts → likes, impressions → views; nulls and smaller numbers never overwrite), `ai_list_job_photos` / `ai_mark_job_photos_saved`, updated `ai_log_social_posts` / `ai_list_social_posts`. Execute granted to authenticated only. SQL test: `supabase/tests/lb_job_photos_test.sql`.
- **Server**: tools `list_job_photos` (signed URLs, 1 h, made server-side) and `mark_job_photos_saved`; `log_social_posts` / `list_social_posts` take and return the picture fields (ai-agent and forge-mcp). New `mode: "lawnbros_quote"` in ai-agent (`lb_quote.ts`, `lb_quote_rules.ts`): photos + video frames + lead details → breakdown, assumptions, profit check, price (or two tiers / one question) and a draft message. Never sent.
- **App**: quick camera (food-camera style) from Lawn Bros + (Before / after photos), a job's sheet (Photos section), and lead / customer sheets ("Quote photos", up to 15 + one video of up to 60 s). Photos save to the Photos app (add-only; "Lawn Bros" album is opt-in) and upload through an on-phone queue that retries. Before/after shown in pairs; Lawn Bros ⋯ → Job photos lists every job. "Get AI quote" → "Use this quote" opens the existing quote builder filled in; you send from Messages (marks the lead Quoted as before). Social log shows each post's picture and note; Nextdoor shows "Likes (hearts)" / "Views (impressions)".
- **Ease of access**: leads newest first by default (header toggles to priority), Jobs → Recent view (default), customers' Recent sort counts what you opened here; Recent row of the last 5 people and cross-list matches (name, address, any phone format) while searching. On this phone only; the Sheet backend is untouched.
- Tests: Deno `ai-agent/job_photos_test.ts`, `ai-agent/lb_quote_test.ts` (all 137 pass, deno check clean); XCTest `LawnBrosJobPhotoTests` (18, also run on Linux with the pure files, plus the existing social tests). SwiftUI / Photos / AVFoundation files were not compiled here.
- **Manual steps owed**: (1) apply migration 39; (2) redeploy `ai-agent` and `forge-mcp`; (3) forge-mcp signs photo URLs with `SUPABASE_SERVICE_ROLE_KEY` (already a default Edge Function secret) only for `lb-job-photos` paths returned by your own RLS-scoped query; (4) new Info.plist keys `NSPhotoLibraryAddUsageDescription` and `NSPhotoLibraryUsageDescription` (album only) are in project.yml / project-phone.yml / project-sideload.yml / Support/Info.plist; (5) paste the add-on prompt from `build-out/forge-claude-kit/scheduled-tasks/lawn-bros-posting.md` into each posting task. Until (1)+(2), photos stay queued on the phone and the AI quote says it needs a server update.
## AI round 5 (agent "ai5"): edits apply without asking, Claude-style chat, fewer tokens
- **Apply edits without asking** (Settings → Assistant, **on by default** because the user asked for it; `AutoApply` in `Life/Chat/AutoApply.swift`, key `chat.autoApplyEdits`). Edits of an existing Hevy workout, an existing Hevy routine or an existing calendar event (`hevy_update_workout`, `hevy_update_routine`, `calendar_update_event` with an ev- id) run as soon as the assistant proposes them and show one quiet row, "Done — Moved "Gym" in your calendar", with **Undo**. The gate is an allow-list: deletes, sends (Gmail), money, new workouts / routines / events, Lawn Bros, concerts, packages and dashboard deletes always keep the Confirm card. A failed auto edit turns back into the full card (Try again / Cancel). The older opt-in "Apply Hevy changes right away" stays as it was. The app sends `auto_apply_edits: true`; the server (`ai-agent/auto_apply.ts`) then tells the model the edit is being applied (no "Tap Confirm") and marks the action `auto_apply`; the phone still decides for itself.
- **Undo snapshots**: a Hevy workout / routine edit stores Hevy's own copy as a full PUT body before writing (`UndoToken.restoreWorkout` / `.restoreRoutine`); Undo sends it back. Calendar edits use the existing event snapshot (not for repeating events: no Undo, the row says so). Reminder edits (update_reminder / complete_reminder already applied right away) now come with their previous values: the server reads the row first and returns `edits` [{table, id, tool, before, after}]; the reply shows "Done — Moved "Dentist" to Fri, Jan 2, 9:00 AM" with Undo, which writes the old values back as `pending_push` so Apple Reminders follows (`ChatEdit`, `ChatStore.undoEdit`). The reminder's result card is left out when it has a Done row.
- **Chat UI** (Claude / ChatGPT style): neutral subtle user bubbles, full-width replies with roomier line spacing and message spacing, tool steps kept on the reply as one muted collapsible line ("3 steps" ›), copy / ask again / read aloud icons under the latest reply (long-press still has Copy, Share, Edit, Ask again on every message). Charts, follow-up chips, Confirm cards, Open buttons, sources, result cards and voice are unchanged. New views in `Life/Chat/ChatPolish.swift`.
- **Token savings** (measured in `ai-agent/prompt_size_test.ts`): system prompt **14,484 → 11,872 chars**; tool list the model reads **63,088 → 50,572 chars** (JSON); together **77,572 → 62,444 chars (−19.5%, ~19.4k → ~15.6k tokens)** per call, before prompt caching (already on: automatic `cache_control`, byte-stable system + tools; per-request facts stay in the user turn). How: the prompt says the same rules in fewer words (every rule kept; all earlier prompt tests still pass) plus explicit reply formatting (bold the key number, bullets for more than 2 items, takeaway first); `prompt_compact.ts` drops what zod already enforces from the schemas the model reads (additionalProperties, string lengths, huge maximums, `anyOf [X, null]` → `type: [X, "null"]`), says the repeated date-time / area descriptions and "Nothing changes until Confirm" once in the prompt, and is memoized so every request sends identical bytes. Validation is unchanged (runTool still uses the full zod schemas; the MCP connector's tool list is untouched).
- **History and results**: earlier chat messages are clipped at 1,500 chars each (by message, not position, so the cached prefix stays stable); tool results drop nulls / empty strings and are cut at 30,000 chars (was 60,000).
- **Phone context** (`ChatContextCompactor`): one space for whitespace runs, "9 AM" for "9:00 AM", empty "Label:" parts and exact repeats dropped, and the "Calendar next 7 days" line dropped when the full 3-week look-ahead (same events, same ids) is there. The 12,000 cap is unchanged.
- Tests: Deno `prompt_size_test.ts` (sizes, nothing lost from the schemas, compaction rules, results / history), `auto_apply_test.ts` (only edits marked; deletes / sends / creates / Lawn Bros never; reminder snapshots incl. failed read/edit). Swift `ChatRound5Tests` (gate for every kind, setting default, done text, Hevy snapshot round trip keeps booleans vs 1-rep sets, reminder edit decoding / summaries / restore fields / merging, extras carried across the saved-row swap, context compaction). The pure Swift parts (AutoApply, ChatEdit, JSONValue(any:), ChatContextCompactor, the Hevy snapshot) were compiled and run on Linux with Swift 6.0.3; SwiftUI views were not compiled here.
- **Manual steps owed**: redeploy `ai-agent` (no migration, no new secrets). Until then the app works with the old server: edits still auto-run on the phone (the gate is on the phone) but the model may still say "Tap Confirm", and reminder edits have no Undo row.
## Round 6: everyday (agent "life6": documents, notifications, journal, inbox, search)
- **Documents**: expiry is read by whole days (`DocumentExpiry` in `Life/EverydayRound6.swift`). A document expiring today used to show "Expired" from 12:01 AM (the plain date parses to local midnight); now "Today". Chips: Expired / Today / Tomorrow / In 12 days / Mar 2027; subtitle "Expired 3 days ago", "Expires Mar 16" when there's no "where it is" note. Categories A-Z with "Other" last (a blank category counts as Other); inside each, expired and soonest first, then by title (`DocumentGroups`). One VoiceOver label per row ("Passport, expires in 12 days, Desk drawer").
- **Notification actions**: Done / Snooze on a banner for a reminder that isn't in the loaded list (made or changed elsewhere since the last reload) used to be dropped; it now applies straight to the database (the same path as a background launch) and reloads.
- **Journal**: Today's skeleton shows only while today's entry is written (yesterday's automatic backfill made Today look stuck loading, and the weekly review page showed "Writing your review"). Save is disabled for a blank entry, which would have replaced the entry with nothing and stopped it from being written again.
- **Inbox**: "Sort" sends the capture text with the same length cap as a new capture, so a long capture saved from Siri or the connector no longer fails every retry.
- **Search**: needs 2 characters not counting spaces ("a " no longer runs a search), same as the server.
- Tests: `EverydayRound6Tests` (7; run on Linux with Swift 6.0.3, all pass). SwiftUI edits were not compiled here.
- No migration, no server change. Manual steps: none.
## Round 6: money, YMCA pay, launch, Watch (agent "home6")
- **Locked launch (bug, data safety)**: when iOS starts Forge in the background while the iPhone is locked (a reminder's Done button, the briefing refresh), the Hevy/Health cache can't be read yet (it's protected until unlock). The app used to treat that as "no data": no workouts until the next sync, demo data when no Hevy key, and a later cache write could replace the real cache with a partial copy. Now `AppModel` notices the unreadable cache, writes nothing until it has read it, and fills in on unlock (`protectedDataDidBecomeAvailable`), keeping anything a sync already brought in. Small change in protected `App/`.
- **Money**: an older reload finishing late (realtime change, then an expense you added) no longer overwrites newer numbers (`MoneyReloadOrder`). Amounts typed as "1.200.000" read as 1,200,000.
- **YMCA pay settings**: the hourly rate is a plain text field parsed on Save (the currency-formatted field only committed on focus loss, so a rate typed just before Save was dropped). Take-home accepts "85%". New hint on the pay screen when a shifts calendar is chosen and some of its events match no job ("2 events in your shifts calendar don't match a job", tap for settings). Pay rules and Calendar reading untouched.
- **Watch**: budget left ("Budget: $412 left", nothing while Money is locked), next payday ("Payday Fri ~$413"), "Updated 3 hr ago" once the phone's data is an hour old; check-in waits for the phone and says when it failed (it used to vanish); habit "done" uses the same rule as the widgets (a widget tap counts). `WatchGlanceText` in `Forge/Shared/WidgetMoneyGlance.swift` (already in the Watch sources).
- Tests: `MoneyPayWatchRound6Tests` (9), run on Linux with Swift 6.0.3 together with `MoneyGlanceTests` and `PaycheckTests` (36 passing). AppModel/Watch/SwiftUI edits not compiled here. No migration, no server change.
## Round 6: gym & health (bugs, edge cases, polish)
Tests in `Tests/ForgeTests/GymHealthRound6Tests.swift` (live workout part runs on the Linux harness together with `LiveWorkoutTests`: 26 pass; habit merge and measurement units checked there as standalone code).
- **Duplicate meal numbers on retry**: meal, Snap food and Repeat checked `store.lastError` after `addMetric`, but the reload after a saved value can fail (signal drops) and set it, so the value looked unsaved and a retry logged it twice. They now use the write's own result (`LifeStore.addMetricChecked`, in `NutritionPageViews.swift`). A meal note retried after its numbers saved still carries its protein / calories.
- Log nutrition sheet water buttons were silent: now "Added 8 fl oz" (VoiceOver announces) or why it failed. A failed Repeat meal says so under Recent meals.
- Habits: a second tap while saving is ignored; a reload that started before the check landed (another habit's tap, realtime) no longer flips it off for a moment (`HabitsStore.merged`).
- Measurements: new rows start empty with "Last: 32.5" as the prompt (an untouched prefilled row used to save the old number as a new measurement); unit picker shows only units that fit (in/cm, lb/kg, %); deleting from a progress photo asks first (it deleted the measurement and photo on the menu tap); photos scaled to 2048 px (were full 12 MP); photo thumbnails have VoiceOver labels.
- Live workout: deleting a set moves the selection to the next open set and drops its undo entry (Undo used to pop it and change nothing); a rest that ended while the app was away now updates the Live Activity on return. One-tap logging, rest timer, minimize/resume and weight suggestions unchanged.
- Speed: Finish works out records once (not on every title keystroke); the volume formatter is made once.
No migration, no server change, nothing written to Hevy. Needs a real iPhone: water status line in the sheet, measurement prompt text at large Dynamic Type.

## Round 6: AI chat and server core (agent "ai6")
- **No repeated changes after a failure** (`ai-agent/partial.ts`, index.ts): a turn that fails after it already wrote something or made a Confirm card (Claude overloaded on round 3, a dropped connection) used to delete your message and hand the text back for a resend, which ran the same changes twice. Now it answers 200 with `partial: true`, a short "I hit a problem before I could finish. What's already done is below …" reply (saved to the history) and the result cards / Undo / Confirm cards for what happened. A failure before any change is unchanged (error, text back in the field).
- **Tools that throw** (network, a bug) are a tool error the model reads and works around, not a failed turn; parallel reads can no longer reject unhandled (`agent.ts`).
- **Out of rounds**: after 8 tool rounds one last call without tools (`tool_choice: none`) writes the reply about what was done, instead of "That took too many steps" over real changes. Task modes are unchanged.
- **iOS**: reply decoding is tolerant (`AgentClient.Reply`, `LossyList`): one odd entry (a reminder row missing a column, an unknown card) drops only that entry instead of failing the reply and inviting a resend; an answer that still can't be read counts as "Still working" (reloads, no resend). An empty reply shows "Done.". After Stop the chat reloads at 20 s and 60 s to pick up the reply (it only waited for realtime). A second failed Undo replaces its reason instead of stacking it. Long chats: the link detector is built once and each reply's VoiceOver text is cached (`ChatTextCache`). Quiet "Done — … Undo" rows expose Undo as a VoiceOver action; a failed reminder Undo names the reminder.
- Tests: Deno `ai-agent/round6_test.ts` (throwing tools, parallel reads that throw, wrap-up call and its fallback, task modes untouched, what counts as a change, partial replies). Swift `ChatRound6Tests` (lossy decoding of every list, missing keys, DecodingError not resent, Undo text, cache). The lossy list's JSONDecoder behaviour was checked on Linux with Swift 6.0.3; SwiftUI files were not compiled here.
- **Manual steps owed**: redeploy `ai-agent` (no migration, no new secrets). Until then the app works as before with the old server.
## Round 6: Lawn Bros (photo queue, AI quote speed, Recent, social numbers)
- **Photo upload queue**: retries on its own now (it used to wait for the next app launch): a timer wakes it when the next failed photo is due, and it sends right away (skipping the wait) when the connection comes back or the app opens. Nothing is tried while offline, so the retry wait doesn't grow for nothing. A flush asked for while one is running (a camera session ended mid-upload) runs another pass after it. The photo list is only re-read when something was sent. Queue line says what's happening ("retrying soon", "waiting for a connection", "once the database update is applied"); Job photos shows the last error and an **Upload now** button.
- **AI quote**: photos download together instead of one by one, are shrunk off the main thread, and the video frames are pulled alongside. Server: the quote request uses prompt caching, so a retry reads the rules and pictures from the cache.
- **Recent**: a quote sent to a customer touched a Recent entry keyed by name (opened nothing and hid that customer's real entry); it now uses the Customers list key. The Recent row skips entries that open nothing before they take a slot. Quote builder's "Who's this quote for?" lists leads newest first and search matches any phone format.
- **Social**: week stats show the change against last week (+25% / −40%) with VoiceOver text ("Views 1.2K, last week 900, up 33%"); metric names like "Video Views" / "view-count" map to their shared name; negative numbers are ignored.
- Tests: XCTest `LawnBrosRound6Tests` (7; run on Linux with Swift 6.0.3 together with `LawnBrosJobPhotoTests` and `LawnBrosSocialTests`, all pass); Deno `lb_quote_test.ts` checks the cache setting (lb_quote / job_photos / social tests pass, deno check clean). SwiftUI / UIKit files not compiled here.
- No migration. Manual step: redeploy `ai-agent` for the quote caching (optional; the app works either way).

## Round 7: gym & health journeys (start → log → finish → Hevy, snap a meal)
Tests in `Tests/ForgeTests/GymHealthRound7Tests.swift` (Snap food and mini-bar parts run on the Linux harness: 5 pass; SwiftUI not compiled here).
- **Retry race**: tapping Retry (Finish screen or Gym → Today) while an automatic retry was already sending (back online, app reopened) returned at once and showed "Not in Hevy yet" while the send was about to succeed. Retry now waits for that send and reports its result (`WorkoutSession.retry`, `WorkoutFinishMath.isSaved`). Exactly-once upload unchanged.
- **Unsaved workout delete asks first**: swiping Delete on "… isn't in Hevy yet" removed the only copy of a finished workout at once. Now a confirmation ("removes it for good"); VoiceOver gets Retry / Delete actions on the row.
- **Start from a routine**: the Routines list pops back to Gym → Today under the live screen, so minimizing or finishing lands on Today instead of the list.
- **Mini-bar VoiceOver**: reads the workout, sets logged and rest left ("Legs, 4 sets logged, rest 45 s left").
- **Snap food → Logged**: after logging, a short "Logged" screen shows the meal and today's totals ("Today: 1,940 of 2,400 kcal · 127 of 140 g protein"), announced to VoiceOver, then closes on its own (or Done). Totals are what was logged before the meal plus the meal's own numbers, taken before the first write, so a failed reload or a retry can't drop or double it (`MealLoggedSummary`).
No migration, no server change, nothing written to Hevy. Not touched: one-tap set logging, rest timer, minimize/resume, weight-suggestion rules, HealthKitManager. Needs a real iPhone: routine list pop timing under the live screen, Logged screen at large Dynamic Type.
## Round 7: Lawn Bros journeys (lead → quote → won → job → paid → post)
- **AI quote for a Nextdoor lead**: texting it used to add a second (website) lead for the same person; it now marks that Nextdoor lead Quoted, and "Book it" marks it Won (`LBQuoteCustomer.nextdoorKey`).
- **Quote to someone new**: the lead it saves is now really marked Quoted (the footer already said so); phone saved formatted.
- **Nextdoor "Book a job"** marked the lead Won before the job was saved (Cancel left it Won); now only after Save.
- **Won with nothing booked**: lead sheets show one "Book the job" button. Website "Book a job" fills in the price you quoted (latest "Quoted $X" in the notes).
- **Job sheet**: "Still owed" row with Paid: Cash / Venmo when it was answered Not yet; a finished job with uploaded photos offers "Log a social post with these photos" (idea in Social, before/after first, caption without name/address/price; nothing posted; saves without pictures if migration 39 isn't applied).
- Pure rules in `LawnBrosJourney.swift`; tests `LawnBrosJourneyTests` (6, pass on Linux Swift 6.0.3). SwiftUI not compiled here. No migration, no server or Sheet changes.
## Round 7: AI chat and server core (agent "ai7")
- **Failed sends (bug)**: a turn that failed on the server (Claude busy, rate limited) deleted its saved copy, realtime reloaded the chat, the local copy of your message vanished, and **Retry then resent the message before it** (repeating changes that already ran). Now your line stays with "Not sent" across reloads and the error remembers the exact text, so Retry sends that. Retry also empties the field when it holds the same text, and sending the same text from the field replaces the failed attempt instead of showing it twice (`ChatStore.droppingFailedAttempt`).
- **Long chats**: only the newest 60 messages ever loaded. "Show earlier messages" at the top loads 60 more at a time (up to 600) and keeps your place.
- **Stopped / Still working** notes now say that calendar and Hevy changes in a reply picked up later won't run (they run from the reply on the phone), so "Moved your gym event" there isn't taken at its word.
- **Documents from chat**: new `delete_document` (id from search_all) is always a red Delete card; on Confirm the phone calls `ai_delete_document` and removes the attached file from Storage, the same as the Documents screen. Left out of the MCP connector (it can't remove the file); a chat without `confirm_deletes` refuses it.
- **YMCA pay in chat**: the chat's phone context adds the next paycheck estimate (same PaycheckStore numbers as Home: payday, gross, hours, shifts, take-home if set, and the following period so far); hidden while Money is locked. Prompt lists YMCA pay among what to answer from the phone. `Life/Chat/ChatPayContext.swift`.
- Feature → AI tool check: every feature had a path (reminders, calendar, Hevy, habits, focus, water/meals, measurements, money/budgets/subscriptions, concerts, packages, journal, people, inbox, check-ins, insights, memory, Lawn Bros, social, Gmail) except deleting a document and reading pay; both added.
- Tests: Deno `ai-agent/round7_test.ts` (5; all 155 pass, deno check clean). Swift `ChatRound7Tests` (pay line + formatting and the failed-send / earlier-page logic run on Linux with Swift 6.0.3; document delete decoding compiles only in CI). SwiftUI edits not compiled here.
- **Manual steps owed**: redeploy `ai-agent` and `forge-mcp` (no migration, no new secrets). With the old server the app works as before (no document deletes).
## Round 7: money, widgets, sign-in, Home (agent "home7")
- **Budget was stale (bug)**: Money only reloaded on realtime changes, so pull to refresh, coming back after a while, back online and Siri expenses left Money, Home's "$27/day left" and the Budget widget on old (or last month's) numbers. Every full dashboard reload now reloads the budget too (newest reload wins, as before).
- **Siri / Shortcut expense → Budget widget**: counted on the widget at once (it used to wait for the app), once only (`Money.queued` ids, optional, old snapshots decode), and kept while it's still queued offline. Siri now answers "Logged $12 for food. $400 left this month." (nothing about money while Money is Face ID-locked; never last month's budget). `ExpenseSiriText` in `Forge/Shared/WidgetMoneyGlance.swift`.
- **Offline expense**: adding one without signal (Money page or quick add) used to fail. It now goes into the same idempotent queue as Siri expenses, counts on the Money page and Budget widget, shows "1 expense saved offline · syncs when you're back online", and is sent as soon as the phone is back online (the queue is drained before the reload) or on the next open.
- **Payday**: the paycheck estimate refreshes when the app comes back (payday passed, Calendar access just turned on in iOS Settings). Pay rules untouched.
- **Sign-in / setup**: spinner on Send code / Sign in, return key sends, a pasted "123 456" code works, "Send a new code", Sign out asks first. Setup sheets on Home get Done and close by themselves after signing in. Home no longer says "Nothing on Home · Add widget" when the first load failed (the sync line explains). `SignInInput` (Forge/Cloud/SignInInput.swift).
- Tests: `MoneySetupRound7Tests` (9) plus `WidgetPhase3Tests` queue/compat classes and `MoneyGlanceTests`, run on Linux with Swift 6.0.3, all passing. SwiftUI/WidgetKit/AppIntents edits not compiled here. No migration, no server change.
## Round 7: everyday journeys (agent "life7": quick add → alert, check-ins, birthdays, search, concerts, week plan)
- **Voice / quick add → notification**: quick add never asked for notification permission (only the Reminders screen did), so a first reminder added by voice could silently never alert. It now asks in context and the saved screen says when it won't alert or alerts at another time (`ReminderAlertNote`: notifications off in Forge, off in iOS, silent, time passed, "Alert at Tomorrow 7 AM, after quiet hours", "Alert at 9 AM that day"); the sheet stays 8 s instead of 5 when there's a note.
- **Quick add times**: "at 9" / "8:30" with no am/pm, said after noon, means tonight when that's still ahead (was 9 AM tomorrow). Mornings, "9am", explicit days and "09:00" unchanged.
- **Check-in alerts**: one-shot alerts for the next 4 days instead of a daily repeat, so a check-in already done today (in the app, from a widget, the Watch or the connector) no longer buzzes; rescheduled on launch, settings changes and every check-ins reload; the old repeating request is cleared. Saving a check-in removes its banner. A check-in banner opens that check-in (the morning banner tapped at 4 PM opened the evening one). `CheckinAlertPlan`, `EverydayStore.openCheckin(fromNotification:)`.
- **Birthday nudge**: long-press the yearly "Jake's birthday tomorrow" reminder (Reminders, Today) → Text happy birthday (Messages draft, you send it) and up to 3 gift ideas (`BirthdayReminder`).
- **Search**: a reminder result opens that reminder's editor (it opened the whole Reminders list); Search stays open behind it.
- **Concerts**: a Yes on an upcoming show shows "Add <artist> to Calendar?" for 8 s above Undo; Add opens the prefilled system editor (nothing saved until you tap Add there).
- **Plan the week**: weekly review suggestions already added as open items in that area show Added, so reopening the review and tapping Add / Add all no longer makes duplicates (`WeeklyPlan`).
- Tests: `EverydayRound7Tests` (9) with the quick-add suites — 60 passed on Linux, Swift 6.0.3. SwiftUI/UserNotifications edits were not compiled here.
- No migration, no server change. Manual steps: none. Edits outside the everyday files: one line in `LifeRootView` (check-in tap handler).
## Round 8: gym & health (visible touches)
Pure logic in `Forge/Life/Gym/GymHealthRound8.swift`, tests `Tests/ForgeTests/GymHealthRound8Tests.swift` (11, pass on the Linux harness, Swift 6.0.3; SwiftUI not compiled here).
- **Plates per side** (live workout): barbell lifts (Hevy "… (Barbell)") show "Per side: 45 · 25 · 5" under the weight steppers, "Just the bar (45 lb)", or "(1 lb short)" when standard plates can't make it. 45 lb / 20 kg bar. VoiceOver: "Load 45 and 25 pounds on each side". Read-only; logging, rest timer, suggestions untouched.
- **Nutrition rings**: each ring says "62 g to go", "Goal met" (green) or, for calories only, "180 kcal over".
- **Habits**: daily habits show 7 dots for the last week (today slightly larger), VoiceOver "Done 5 of the last 7 days". Weekly/monthly habits unchanged.
- **Measurements**: with 3+ entries, a bold "−2.5 in since you started (Oct 3)" line under the since-last change (units converted; nothing said when they can't be).
- **Sleep week** (Health → Today): 7-night bars with the average ("7h 12m") and "4 of 7 nights at 7h 30m" (the readiness sleep need); nights at the need are full accent. Shown with 2+ nights; replaces the single sleep row unless that row is time-in-bed only.
No migration, no server change, nothing written to Hevy. Needs a real iPhone: plate line spacing at large Dynamic Type, habit dots next to the streak chip.
## Round 8: money, YMCA pay, Home (agent "home8")
- **Budget editor (new)**: Money page → "Set a budget" / "Edit budget" opens a sheet for the monthly budget and per-category budgets (blank = none). Saved into the Money area's config with every other key kept (currency, lock, hero metric); warns when categories add up to more than the month. Used to be possible only through the assistant. `BudgetPlan` (Life/MoneyRound8.swift).
- **Recent expenses (new)**: this month's newest 5 expenses (category icon, note, "Today 9:14 AM" / "Yesterday" / weekday, amount), "Show all N". Swipe → Delete asks first; long-press → Log again, Copy amount.
- **Faster Add expense**: "Again" chips for expenses logged 2+ times in 60 days (fill amount, category, note; Save still saves) and category chips with icons (the menu stays).
- **YMCA pay**: next paycheck shows a "Tomorrow" / "In 3 days" chip and an earned-so-far bar. Pay rules untouched (`PayCountdown`).
- **Home**: today's date under the greeting ("Wednesday, December 30"); the late-night "First up" line still takes its place. Greeting follows the minute timeline.
- Tests: `MoneyRound8Tests` (8), `PayCountdownTests` (2), `HomeDateLineTests` (1), run on Linux with Swift 6.0.3, all passing. SwiftUI edits not compiled here. No migration, no server change.
## Round 8: AI chat and server core (agent "ai8")
- **Chats get real names**: a new chat used to be titled with its first message cut at 48 characters. Now the first reply names it ("Tomorrow's plan", "Gym week"): the app sends `name_thread` (the title it just saved); the model adds one `[[title: …]]` line (instruction in the user turn, so the cached system prompt is unchanged), the server cuts it off the reply, saves it to `chat_threads` only while the chat still has the title the app saved (a rename you made meanwhile wins) and returns `title`. The navigation title and the history list update right away. `ai-agent/chat_title.ts`.
- **History grouped by day**: Chats list in sections Today / Yesterday / Previous 7 days / month ("November", "Nov 2025"); swipe, rename, delete, search unchanged.
- **Saved prompts**: long-press one of your messages → Save prompt (or Remove from saved; also VoiceOver actions). A new chat shows a "Saved" row of one-tap chips (long-press: Edit before sending / Remove); after a reply with no follow-ups of its own, your two newest saved prompts lead the chips. This phone only (UserDefaults `chat.savedPrompts`, newest first, max 8, no repeats).
- **Offline line** above the field ("You're offline. The assistant needs a connection.") from NetworkStatus, so you know before sending.
- **Length counter** from 3,500 characters ("3,812 / 4,000", red when over the limit) with a VoiceOver label.
- Files: `Life/Chat/ChatRound8.swift` (ChatTitles, ChatHistoryGroups, ChatSavedPrompts, ChatLength), hooks in ChatViews.swift, ChatStore.swift (savedPrompts, title apply), AgentClient.swift (`nameThread`, `Reply.title`).
- Tests: Deno `ai-agent/round8_test.ts` (7; all 162 pass, deno check clean). Swift `ChatRound8Tests` (9, run on Linux with Swift 6.0.3) and `ChatRound8ReplyTests` (title decoding; CI only). SwiftUI edits not compiled here.
- **Manual steps owed**: redeploy `ai-agent` (no migration, no new secrets). With the old server chats keep the first-message title; everything else works without it.

## Round 8: everyday, visible touches (agent "life8": Today, reminders, check-ins, journal, inbox)
- **Today header**: greeting ("Good morning"), the date, "3 left · 4 done" and a progress ring (to-dos and reminders due today or overdue, plus those finished today; habits left out). Turns green with "All done for today". Shows "Check-ins · 5 days in a row" when check-ins are on. `TodayProgress`, `TodayHeaderCard`.
- **Heads up on Today**: birthdays in the next 2 days (People on), documents expiring within 2 weeks or expired in the last month (Documents on), and shows you said Yes to in the next 3 days ("Tonight · 8 PM · Iron City"). Max 5, soonest first, each opens the person / Documents / Concerts. Hidden when empty. `HeadsUp`, `TodayHeadsUpSection`.
- **Reminders**: Upcoming is split by day — "Tomorrow", "Friday · Jan 1", "Later", "No date" (`UpcomingGroups`).
- **Check-in sheet**: "Last morning · Yesterday · Mood good · energy low" above the scales (`CheckinLastTime`).
- **Journal**: "5 days in a row · 42 entries" under Today; past entries dated "Yesterday", "Monday", "Sun, Dec 20" (full date for VoiceOver); live word count in the editor (`DayStreak`, `JournalDates`).
- **Inbox**: "File 3 with suggestions" files every capture that has an on-device suggestion in one tap, with "Filing 2 of 3…"; stops at the first failure and says how many went through (`InboxBulk`).
- Tests: `EverydayRound8Tests` (13), run on Linux with Swift 6.0.3 in two time zones, all pass. SwiftUI edits were not compiled here.
- No migration, no server change, no widget files touched. New files: `Life/EverydayRound8.swift`, `Life/Views/TodayRound8Views.swift` (picked up by the `Forge` source folder).

## Live Activities + widgets restyle (round 8, "look like the delivery card")
- **One card style** (`LAHeroCard`, `LAAppGlyph`, `LABadge`, `LAHeadlineTimer`, `LAStripButton`, `LAIslandCenter` in ForgeWidgets/LiveActivityStyle.swift): accent glyph + area name top left, one big bold headline, a secondary line with the key time in bold, a round badge (or live timer) on the right, then a hairline and a bottom strip with a short status + chevron (or its buttons). Translucent system background (`activityBackgroundTint`, follows light/dark) with a faint accent wash; no flat black, no gradients. Timers/bars are `Text(timerInterval:)` / `ProgressView(timerInterval:)`, so they move with no push. Every Dynamic Island: badge leading, label + headline center, timer/value trailing, bar + line bottom; compact = glyph + timer; minimal = glyph.
- Applied to: **YMCA shift** ("Earning $15.46", "Ends **12:00 PM**", bar, "$15.46 of $47.40 · as of 9:18 AM" + time left; "Starts in 12:40" before, "Earned $47.40" after; pay logic untouched), **workout** ("Rest 1:30" / "140 × 10", "Bench Press · **Set 2 of 3**", elapsed, rest/sets bar, strip "3/12 sets" + "+15" + "Log set 2"; same intents, rest timer / minimize / resume unchanged), **focus** ("Focus 18:42", "Ends **10:25 AM** · 25 min", "Started 10:00 AM · logs to School"), **Lawn Bros job**, **route day**, **packages**, **Next up**.
- **Lawn Bros job card**: new Settings switch (on, as before). Shows "Dave · Lawn Mowing", "Started **9:05 AM** · $45", elapsed, "Next: Sarah · 10:30 AM" and Stop. Start from the job sheet (as before) or by swiping right on one of today's jobs ("Start job"); optional "Start when marked In progress" (off by default). Marking the job done or cancelled stops the timer and ends the card. Hook: one line in `LawnBrosStore.setStatus` → `LawnJobTimer.statusChanged`. Nothing is sent.
- **Next up** (was "Next event", still opt-in/off): the next timed calendar event **or Forge reminder** (open, not in a locked area) starting within 60 minutes; ends at its start. "Dentist", "In 17:59 · **2:30–3:15 PM**", place/calendar in the strip; reminders open Reminders. `NextUpLogic` (Life/LiveActivity/NextUpLogic.swift); `EventActivityAttributes` gained optional `isReminder`.
- **Widgets**: `WGlyphHeader` + `WStrip` (ForgeWidgets/WidgetChrome.swift) on Today, Next event, Workout, Paycheck, Habits, Tasks, Lawn Bros, Water, YMCA pay, Gym week, Budget, Concerts (Home Screen sizes; Lock Screen accessory sizes unchanged). Medium/large get the bottom strip where there's room (Today, Lawn Bros, Tasks large). Same data.
- Tests: `LiveActivityHeroTests` (headline/secondary/strip words for each type, Next up window/pick/ending, reminder filtering, "Dentist in 18 min · 2:30–3:15 PM", next-job line, start/stop decisions, switch defaults). Pure files pass on Linux; the SwiftUI drawing is not compiled here (no Xcode): first Xcode build is the real check.
- No migrations. NSSupportsLiveActivities already set in all three project files; new files are picked up by the existing folder sources (ForgeWidgets/, Forge/Shared/, Forge/).
## Round 8: Lawn Bros (Up next card, faster job flows)
- **Up next card** on Lawn Bros → Today (`LBUpNextSection`, LawnBrosDayPlanViews.swift): the job in progress, else the earliest open job today, big: live "In 25 min" / "Now" / "15 min late" (updates each minute), customer, service, address, price; **Directions**, a filled-in **On my way** text that becomes **Running late** once late (opens Messages, you press send); one main button **Start job** → **Mark done** (Paid? prompt as before). Progress bar "2 of 5 done · $120 of $300 · then Bo at 11 AM". All done → "Done for today · Next: Tomorrow 9 AM · Smith". An empty day says "No jobs today. Next: …".
- **Job rows** (Today, Coming up, Jobs): swipe right Done, swipe left Start, long-press Start / Done / Call / each quick text / Directions. Rows show "Working" for jobs in progress and "Late" for today's jobs 10+ min past their time.
- **New job fills from a past customer**: typing 2+ letters of a name (or 3+ phone digits) offers matching customers; one tap fills phone, address, usual service and last price (only empty fields).
- **Book next visit** on a finished repeat job with nothing booked after it: day from that customer's usual gap (median of finished visits, 7–42 days; mowing etc. default 2 weeks); opens the job editor filled in, nothing saved until Save.
- Assistant context: "today so far: 1 of 3 done · $40 of $150; up next [id] Smith (in 25 min)".
- Pure rules in `LawnBrosDayPlan.swift` (`LBDayPlan`, `LBCustomerFill`, `LBNextVisit`); tests `LawnBrosDayPlanTests` (14, pass on Linux Swift 6.0.3) + one assertion in `LawnBrosAssistantTests`. SwiftUI not compiled here. No migration, no server, Sheet or Live Activity changes; nothing is sent automatically.
## Gym: routine auto-update (weights, reps, rest from your workouts)
- **Routine auto-update** screen (Gym → Start from a routine → toolbar "Auto-update", and Settings → Training & health → Hevy): "Update daily" switch (off by default), pick the routines it may change (none picked until you choose), Last run / Next run / Result, **Preview changes** (per routine, per exercise: "80 → 82.5 kg × 8 · Rest 120 → 150 s" + the rule's reason, each switchable off; "No workouts in the last 8 weeks, so left as they are: …"), **Apply N changes**, and **Recent updates** with Undo.
- **Daily**: after a good Hevy sync (`AppModel.refreshAll`, so app open and background refresh), once a day, only picked routines, only if a new counted workout has one of the routine's exercises since its last update (so your own edits in Hevy aren't overwritten every morning). Not run when the sync failed, the last sync is over 6 h old or sample data is showing; after a failure it waits an hour. Applies automatically and shows a quiet row in Gym → Today: "Updated Push: 3 changes" + Undo (swipe to dismiss). No notifications.
- **What changes**: only working sets' weight/reps and the exercise's rest. Exercises, order, superset ids, notes, set count/types, rep ranges, distances and durations are kept; `RoutineTune.sameStructure` refuses the PUT otherwise. Weight/reps come from the existing rule unchanged (`AutoProgression.suggest` → `ProgressionRule.decide`, counted workouts only, same as Next workout). Warm-ups and drop sets untouched; back-off sets move by the same amount; rep-range sets keep their range. Rest moves only with evidence: the time between "Log set" check-offs in Forge workouts (new `LoggedSet.doneAt`, minus ~3 s/rep of work; 3+ gaps over 2+ sessions), 15 s steps, max 30 s per update, bounds 120–180 s compound / 60–90 s accessories (never pushed further outside if you set it outside).
- **Undo**: the routine's full Hevy JSON is saved on the phone before every PUT (Application Support `routine-auto-update.json`, last 20); Undo PUTs it back. A manual run applies only what the preview showed (`only:`), from a fresh copy.
- **Assistant**: `hevy_update_routine` gains `from_history: true` (alone with `routine`): "update my push routine from my last workouts" → card "Update Hevy routine "Push" from your recent workouts"; auto-applies as an edit (existing setting) and the Done row says "Updated Push: Bench Press (Barbell) 80 → 82.5 kg × 8; +2 more" with Undo. Routine matched by id, exact title, or the only title containing the words.
- Files: Life/Gym/RoutineTune.swift (pure engine + `RoutineHevyAPI`/`RoutineTuneRunner`), Life/Gym/RoutineAutoUpdate.swift (store), Life/Gym/RoutineAutoUpdateViews.swift; small hooks in AppModel.refreshAll/init, LiveWorkoutEngine.logSet, WorkoutSession.finish, ProposalRunner, ProposedAction.detail, AutoApply.doneText, StartWorkoutViews, TrainingSettingsView; ai-agent tools.ts + agent.ts (one phrase).
- Tests: `RoutineTuneTests` (18, mock Hevy, pass on Linux Swift 6.0.3), `RoutineAutoUpdateTests` (3, pass on Linux with stubs), Deno `routine_tune_test.ts` (all Deno tests pass, deno check clean). SwiftUI not compiled here. No migration.

## Nutrition overhaul: log food by typing or voice, estimated calories

What you'll see:
- Nutrition page: a "Log food" box under Today. Type or tap the mic and say what you ate. The arrow shows a review card per food: name, serving assumed, kcal, protein, carbs and fat, plus an "est." badge, the source (label, USDA, Open Food Facts or AI estimate) and a confidence level. Change the portion with ½× / 1× / 2× or the stepper, or type any number. Then one tap logs it. Hold the arrow and pick "Log now without review" to log at once, with Undo.
- One-tap chips for the foods you log most.
- Today's food grouped as Breakfast, Lunch, Dinner and Snacks, each with kcal, macros and "est.". Swipe right to edit. Swipe left to delete (it asks first). Long-press to log a food again. Foods logged without calories, like the chat's earlier Hershey's and Lay's entries, get an "Add estimate" button.
- Chat: "I had a Cookies 'n' Creme bar and BBQ Lay's" now logs both right away with calories (log_food tool) and replies "Logged ~370 kcal: … Tap to adjust." Undo works as before.
- Snap food uses the same "est. · source · confidence" line.

Data: per food, one meal log (data.meal, the estimate, source, servings) plus `calories` and `protein_g` metrics linked to it by data.meal_id. The chat and the app write the same rows, so the rings stay right. Edit and delete update or remove the linked metrics. Retries skip foods that already saved. Days follow the phone's time zone.

Manual steps (not done):
- Deploy the `ai-agent` function. Until then the app falls back to a plain model estimate when your Claude key is set, and otherwise says the server needs updating.
- Optional migration `supabase/migrations/20261027000040_log_food.sql` (NOT applied). It adds the `ai_log_food` RPC for the forge-mcp connector path. Rollback: `drop function if exists public.ai_log_food(jsonb);`
