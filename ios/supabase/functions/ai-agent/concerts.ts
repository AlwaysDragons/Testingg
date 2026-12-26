// ---- Concerts (Claude Duet) ----
// Claude Duet, a scheduled Claude task, finds shows near Birmingham/Hoover AL every day and sends them through the
// Forge MCP connector with add_concerts. The app lists them, plays song previews and lets the user say yes or no.
// Duet reads the decisions back with list_concert_decisions so it stops sending shows the user turned down.
// Kept in its own file (spread into TOOLS in tools.ts) so other tool groups can change without touching this one.
import { z } from "npm:zod@4.6.7";

const day = z.iso.date().describe("YYYY-MM-DD");
const optText = (max: number) => z.string().trim().max(max).nullable().optional();

export const concertSong = z.strictObject({
  title: z.string().trim().min(1).max(200),
  spotify_track_id: z.string().trim().regex(/^[A-Za-z0-9]{10,40}$/, { message: "Spotify track id (base62), or null" }).nullable().optional(),
  preview_url: z.url({ protocol: /^https$/ }).max(1000).nullable().optional(),
}).transform((s) => ({ title: s.title, spotify_track_id: s.spotify_track_id ?? null, preview_url: s.preview_url ?? null }));

export const concertInput = z.strictObject({
  artist: z.string().trim().min(1).max(200),
  venue: z.string().trim().min(1).max(200),
  city: z.string().trim().min(1).max(120).optional().describe("Default 'Birmingham, AL'"),
  show_date: day,
  show_time: z.string().trim().regex(/^([01]\d|2[0-3]):[0-5]\d(:[0-5]\d)?$/, { message: "Use 24-hour HH:MM, e.g. 19:30" }).nullable().optional()
    .describe("24-hour HH:MM local time, e.g. 19:30"),
  genre: optText(80),
  why_fit: optText(300).describe("A few words on why it fits the user's taste"),
  source: optText(80).describe("Songkick, JamBase, Ticketmaster, venue site, ..."),
  recommended: z.boolean().optional(),
  skip_reason: optText(200).describe("Why it isn't a pick, e.g. \"country\""),
  songs: z.array(concertSong).max(3).optional().describe("1 to 3 top songs"),
});

/**
 * The fields Duet sent for one show. Keys left out stay out, so an update only changes what was sent;
 * decision and decided_at are not accepted at all.
 */
export const concertRow = (c: z.infer<typeof concertInput>) =>
  Object.fromEntries(Object.entries(c).filter(([, v]) => v !== undefined));

/**
 * Songs after an update: the sender's list, in its order, but a preview_url (or Spotify id) the app already found for a song
 * of the same title is kept when the sender has none. Mirrors public.concerts_merge_songs in the migration.
 */
export type ConcertSong = { title: string; spotify_track_id: string | null; preview_url: string | null };
export function mergeSongs(existing: ConcertSong[], incoming: ConcertSong[]): ConcertSong[] {
  const key = (t: string) => t.trim().toLowerCase();
  return incoming.map((s) => {
    const old = existing.find((o) => key(o.title) === key(s.title));
    return {
      title: s.title,
      spotify_track_id: s.spotify_track_id ?? old?.spotify_track_id ?? null,
      preview_url: s.preview_url ?? old?.preview_url ?? null,
    };
  });
}

export const CONCERT_TOOLS = {
  add_concerts: {
    description: "Save concerts found near the user (Claude Duet's daily run): every show seen, recommended or skipped. Matched on artist + venue + show_date, so sending a show again updates it instead of duplicating it. Only the fields you send change; the user's yes/no decision is never touched. Returns { inserted, updated }.",
    schema: z.strictObject({ concerts: z.array(concertInput).min(1).max(100) }),
    toRpc: (i: { concerts: z.infer<typeof concertInput>[] }) => ({ fn: "ai_add_concerts", args: { p_concerts: i.concerts.map(concertRow) } }),
  },

  list_concert_decisions: {
    description: "Concerts the user already said yes or no to (artist, venue, show_date, decision, decided_at), newest decision first. Use it to stop sending shows or artists they turned down.",
    schema: z.strictObject({ since: day.optional().describe("Only decisions made on or after this date") }),
    toRpc: (i: { since?: string }) => ({ fn: "ai_list_concert_decisions", args: { p_since: i.since ?? null } }),
  },

  list_concerts: {
    description: "Upcoming concerts Claude Duet found for the user (artist, venue, date, time, genre, why it fits, recommended, top songs, and their yes/no decision), soonest first. E.g. \"any concerts this weekend?\" or \"which shows did I say yes to?\".",
    schema: z.strictObject({
      from: day.optional().describe("First show date (default today)"),
      to: day.optional().describe("Last show date"),
      decision: z.enum(["pending", "yes", "no", "all"]).optional().describe("Default all"),
    }).refine((i) => !i.from || !i.to || i.from <= i.to, { message: "from must be on or before to" }),
    toRpc: (i: { from?: string; to?: string; decision?: string }) => ({
      fn: "ai_list_concerts",
      args: { p_from: i.from ?? null, p_to: i.to ?? null, p_decision: i.decision ?? "all" },
    }),
  },
};
