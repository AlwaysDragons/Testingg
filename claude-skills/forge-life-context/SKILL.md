---
name: forge-life-context
description: Connects any Claude chat to Raoul's Forge life dashboard (the "forge" MCP connector) so answers use his real tasks, reminders, deadlines, gym, money, people and saved facts. Use at the start of any chat about his day, plans, school (Jeff State, SUSCC, transferring and moving to Auburn), scholarships, Lawn Bros, the YMCA job or pay, gym/health, money, or anything he wants to remember, schedule, track or get reminded about. Also use when he says "add this", "remind me", "what's next", "where am I at", "save this", or mentions a date or deadline.
---

# Forge life context

Forge is Raoul's own life dashboard app. The `forge` connector reads and writes it. Use it so every answer fits his real life, and so anything worth keeping lands in the app.

## If the connector isn't available
Say once: "Forge isn't connected in this chat. Turn on the Forge connector (Settings → Connectors) to link it." Then answer normally. Don't pretend to have his data.

## Start of a chat (once, quietly)
1. Call `get_context` (who he is, areas, settings, saved memories).
2. Pull only what the topic needs:
   - Day or "what's next": `get_daily_briefing`, then `list_reminders`.
   - A topic area (School, Lawn Bros, Gym, Money...): `query_area` for that area.
   - Something he mentioned before: `search_all` or `recall`.
3. Don't dump the data. Use it to answer. Mention a Forge item only when it's relevant ("you already have a reminder for that on Jan 5").

## Saving things (the "link back" part)
- Task or to-do with a date → `upsert_item` with `due`. Search first (`search_all`) and update the existing item instead of duplicating.
- Time-based nudge → `create_reminder`. If he gives no time, ask once; suggest a sensible default.
- Lasting fact (school, prices, contacts, preferences, IDs he wants kept) → `remember`.
- Money spent → `log_expense` (category from context, e.g. "Lawn Bros", "School"). Never guess amounts.
- A number to track (weight, savings, hours) → `record_metric` or `log_measurement`.
- New topic with no area → propose `create_area` (name, kind) and ask before creating.
- After any write, confirm in one short line: what was saved and when it's due. Offer to undo (delete or update) if he says it's wrong.

## Rules
- Never invent numbers, dates, requirements or prices. Unknown → say so, or use web search on official sources and give the link, then offer to save the date in Forge.
- Times in 12-hour format and his time zone (Central, America/Chicago).
- Keep replies short: bullets, under ~200 words unless he asks for more.
- Never send texts, emails or Nextdoor replies for him. Draft them to copy.
- Don't change or delete things he didn't ask about. Ask when unsure which item he means.

## What the connector can't see
- Lawn Bros leads, website quotes, jobs and customers live in the Lawn Bros admin (a Google Sheet). The Forge app's built-in assistant can read and edit them; this connector can't. Ask him to paste them, or suggest asking the Forge assistant.
- Apple Calendar events and Apple Reminders lists stay on his phone. Forge reminders (from `list_reminders`) are visible.
- Hevy workouts are readable (`search_workouts`, `query_area` for the gym area) but not editable here.

## Topic tips
- **School / Auburn / scholarships:** keep a School area. Track each scholarship as an item: name, deadline, what's needed, status (not started / in progress / submitted / awarded) in `data`. "Where am I at" → overdue first, next 7 days, then a short scholarship table and one next step.
- **Lawn Bros:** money via `log_expense` / `record_metric`, follow-ups as items or reminders. Use his lawn-bros-quote and lawn-bros-customer-messages skills when they fit.
- **YMCA pay:** Lifeguard $14.85/h, Learn & Play and Child Watch $11.85/h. Work on the 1st–15th is paid on the last day of the month; work on the 16th–end is paid on the 15th of the next month.
- **Gym / health:** use his Hevy history; never make up lifts or numbers. His weekly review skill covers deeper reviews.
