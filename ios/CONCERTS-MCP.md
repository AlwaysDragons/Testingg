# Concerts: tools for Claude Duet (Forge MCP connector)

Paste everything below the line into the Claude Duet scheduled task. It's live once the `20261027000036_concerts.sql`
migration is applied and the `ai-agent` and `forge-mcp` functions are redeployed (see PROGRESS.md → Concerts).

---

Forge now has concert tools on the Forge MCP connector (the same "forge" connector, no new setup). Use them like this
on every daily run:

1. Call `list_concert_decisions` first. Skip any show (same artist + venue + date) Raoul already answered, and stop
   suggesting artists he said no to.
2. Call `add_concerts` once with every show you saw, recommended and skipped. Max 100 shows per call.

## add_concerts

Saves shows. Matched on artist + venue + show_date (exact text, so keep artist and venue spelled the same every day).
Sending a show again updates it instead of duplicating it. Only the fields you send change; Raoul's yes/no is never
touched (you can't send `decision` or `decided_at`; they're refused). Song preview links the app already found are kept.

Input:

```json
{
  "concerts": [
    {
      "artist": "Hozier",                        // required, text
      "venue": "Oak Mountain Amphitheatre",      // required, text
      "city": "Pelham, AL",                      // optional, default "Birmingham, AL"
      "show_date": "2027-01-09",                 // required, YYYY-MM-DD (a real date)
      "show_time": "19:30",                      // optional, 24-hour HH:MM local time, or null
      "genre": "indie rock",                     // optional, or null
      "why_fit": "big choruses, like Mt. Joy",   // optional, a few words, or null
      "source": "Songkick",                      // optional: Songkick, JamBase, Ticketmaster, venue site...
      "recommended": true,                       // optional, default false
      "skip_reason": null,                       // optional, why it's not a pick, e.g. "country"
      "songs": [                                 // optional, 0 to 3 songs
        { "title": "Too Sweet", "spotify_track_id": "4uLU6hMCjMI75M1A2tKUQC", "preview_url": null },
        { "title": "Work Song", "spotify_track_id": null, "preview_url": null }
      ]
    }
  ]
}
```

(The `//` notes are for you; send plain JSON.) Song objects: `title` required; `spotify_track_id` is the base62 track id
or null; `preview_url` must be an https link or null (the app looks previews up on iTunes itself, so null is fine).
Text is trimmed. Leaving a key out keeps what's stored; sending null clears it.

Returns `{ "inserted": 3, "updated": 9 }`.

Example call:

```json
{ "concerts": [
  { "artist": "Hozier", "venue": "Oak Mountain Amphitheatre", "show_date": "2027-01-09", "show_time": "19:30",
    "genre": "indie rock", "why_fit": "big choruses", "source": "Songkick", "recommended": true,
    "songs": [{ "title": "Too Sweet" }, { "title": "Work Song" }] },
  { "artist": "Luke Combs", "venue": "Legacy Arena", "show_date": "2027-02-01", "genre": "country",
    "source": "Ticketmaster", "recommended": false, "skip_reason": "country" }
] }
```

## list_concert_decisions

Input: `{ "since": "2026-12-01" }` (optional, YYYY-MM-DD: only decisions made on or after that day), or `{}` for all.

Returns shows Raoul answered, newest decision first:

```json
[ { "artist": "Luke Combs", "venue": "Legacy Arena", "show_date": "2027-02-01", "decision": "no", "decided_at": "2026-12-26T19:22:44+00:00" } ]
```

`decision` is `"yes"` or `"no"` (shows still waiting aren't listed).

## list_concerts (optional, read-only)

Input: `{ "from": "2027-01-08", "to": "2027-01-10", "decision": "pending" }`; all optional (`from` defaults to today,
`decision` is `pending`, `yes`, `no` or `all`, default `all`). Returns upcoming shows with their decision and song titles.
The in-app assistant uses it too ("any concerts this weekend?").
