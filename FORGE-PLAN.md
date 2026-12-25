# Forge fix plan (from the 84-second recording)

Status key: BUILDING = an agent is working on it · NEEDS YOU = waits for your OK · NOT REAL = couldn't reproduce

| ID | Verified? | Root cause | Fix | Status |
|---|---|---|---|---|
| P0-1 Security | Checked | RLS on all 22 tables, owner-only; buckets private; no real secret in code or git history | Hardening SQL (revoke anon grants, fix 3 function search_paths, revoke `handle_new_user` RPC). No key rotation needed | NEEDS YOU (DB change + backup first) |
| P0-2 Stale brief | Yes | Brief refresh ignores workout count; pull-to-refresh skips if a load is running and hides errors; AI writes numbers | Numbers rendered from live data; refresh on workout save + reminder edits; "Updated 9:12 AM · couldn't refresh" | BUILDING (server prompt part NEEDS YOU: redeploy) |
| P0-3 Reminders | Yes | One Tello reminder (moved after brief was written). Weigh-in (Mon/Wed/Fri) snoozed to Sat: snooze ignores repeat rule | Same refresh fix; "Snoozed · next repeat Mon" + rule-based advance; one shared due/overdue calc | BUILDING |
| P0-4 Weight after layoff | Yes | Two engines, neither checks days since last session | One layoff gate: 21+ days → ~10% lighter with reason | BUILDING |
| P0-5 Tiny workouts | Yes | Weekly count counts every Hevy workout | "Count / save without counting / discard" for <5 min or <3 sets; uncounted list syncs in your settings | BUILDING |
| P1-1 Shift conflicts | Yes (4 reminders Sat 9 AM) | No conflict check anywhere; likely created via the Claude connector, which can't see your calendar | Conflict banner + one-tap move to free time with undo; job editor warns; AI told to avoid overlaps | BUILDING |
| P1-2 Check-in → Gym | Yes | Two stores: morning check-in (cloud) vs readiness (phone only) | Readiness reads the morning check-in; asks only for soreness | BUILDING |
| P1-3 Conflicting advice | Yes | "Next workout" (least recent split) vs "Next session" (newest title); deload after 2 vs 3 misses | One recommendation + one rule (+5 upper / +10 lower, deload after 2 misses, layoff gate) everywhere | BUILDING |
| P1-4 Home priorities | Yes | Shifts only shown within 2 h; leads ignored; no stale check on lift tile | Top 3 actions + tomorrow's first commitment; stale lift tile collapses | BUILDING |
| P1-5 Health data | Likely no source data | Steps current; HRV/resting HR are Watch-only and stopped Oct 27–29; sleep never recorded (denied or in-bed only); weigh-in stale with no note | Clear "missing / as of" labels + fix links; in-bed fallback; refresh on open | BUILDING |
| P1-6 Leaked AI draft | Yes | One global draft string; coach prefill never cleared | Clear unsent prefills on close; typed text kept per chat | BUILDING |
| P1-7 Duplicate plans | Yes | Season plan is a separate hard-coded copy | Season task links to its reminder (one record); review list to pick dates before any change | BUILDING |
| P1-8 AI audit | Code-level | (a) job vs shifts/weather: missing (b) exam → study blocks: partial (c) finished job → payment: partial (d) multi-item: works (e) taps: task 3, job 5+, workout 2, shift: no in-app way | (a)(b) prompt rules + editor warning, (c) "Paid?" prompt | BUILDING (prompt part NEEDS YOU: redeploy) |
| G-1..G-5 Gym redesign | — | Matches your mockup | Gym Today, live workout, finish, Lock Screen buttons, contrast/VoiceOver/haptics/tests | BUILDING |
| P2-1/2 Contrast, overlap | Yes | Live workout opens without the app tint; rest bar + keyboard "Done" collide; mini bar fixed padding | Explicit colors; panel layout; safe-area insets | BUILDING |
| P2-3 Money tab | Yes | Tab row scrolls with no hint | Fit all tabs, scroll fallback with fade | BUILDING |
| P2-4 People repeats | Yes | Catch up + Reach out both list due people | Each person once | BUILDING |
| P2-5 Labels | Yes | Hard-coded plurals; "Profit" with no costs; "Added for…" hint | Plural helper; "Earned"; reworded hint | BUILDING |
| P2-6 States | Partly | — | Checked on touched screens | BUILDING |
| Quote date | — | — | Date/time picker in the quote text + Book it | BUILDING |
| Gmail | — | No Gmail code yet | Google sign-in, learn your style, drafts in your voice, send only after Confirm | BUILDING (needs your free Google OAuth client ID; server part NEEDS YOU: redeploy) |

Not possible on iPhone: reading iMessages/SMS (Apple blocks it for every app). Texts open prefilled for you to send.

Before/after screenshots at default and largest text: needs the app running on a phone or simulator (no Mac here). I'll list exact screens to capture.
