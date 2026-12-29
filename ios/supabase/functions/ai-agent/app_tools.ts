// ---- App areas the assistant couldn't change before (AI round 3) ----
// Concert yes/no and packages live on the phone's own stores (ConcertsStore, OrdersStore), so they are device-only
// proposals: the app runs them after the user taps Confirm (AppActions.swift). The journal goes through the existing
// ai_save_journal function (never replaces an entry the user wrote). Spread into TOOLS in tools.ts.
import { z } from "npm:zod@4.6.7";

export type AppActionType = "concert.decide" | "orders.update" | "orders.add";

const day = z.iso.date().describe("YYYY-MM-DD");
const text = (max: number) => z.string().trim().min(1).max(max);
const clip = (s: string, n = 60) => (s.length > n ? s.slice(0, n - 1).trimEnd() + "…" : s);
const dropUndefined = (i: Record<string, unknown>) => Object.fromEntries(Object.entries(i).filter(([, v]) => v !== undefined));
const shortDay = (d: string) =>
  new Date(`${d}T12:00:00Z`).toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric", timeZone: "UTC" });

const decisionWords: Record<string, string> = { yes: "Going to", no: "Skip", pending: "Undecide" };
const packageWords: Record<string, string> = {
  delivered: "Mark delivered", archive: "Archive", unarchive: "Bring back", delete: "Delete",
};

/** Device-only tools have no names in common with the other groups (checked in app_tools_test.ts). */
export const APP_DEVICE_TOOLS = ["concert_decide", "package_update", "package_add"] as const;

export const APP_TOOLS = {
  concert_decide: {
    description:
      "Say yes or no to a concert Claude Duet found (or move it back to pending), like the Yes / No buttons on the Concerts page. Find it with list_concerts first and pass its id when you have it, plus artist and show_date. Runs on the phone after the user taps Confirm.",
    schema: z.strictObject({
      concert_id: z.uuid().optional().describe("id from list_concerts"),
      artist: text(200),
      show_date: day,
      decision: z.enum(["yes", "no", "pending"]),
    }),
    propose: (i: { concert_id?: string; artist: string; show_date: string; decision: string }) => ({
      type: "concert.decide" as const,
      summary: i.decision === "pending"
        ? `Move ${clip(i.artist)} (${shortDay(i.show_date)}) back to pending`
        : `${decisionWords[i.decision]} ${clip(i.artist)} on ${shortDay(i.show_date)}`,
      payload: dropUndefined(i),
    }),
  },

  package_update: {
    description:
      "Change a tracked package or order (Orders area): mark it delivered, archive it, bring an archived one back, or delete it. match is the merchant, an item, the order number or the tracking number, as shown in \"From the phone\" (Packages) or query_area on Orders. Runs on the phone after Confirm; if several packages match, the phone asks for a closer match.",
    schema: z.strictObject({
      match: text(120),
      action: z.enum(["delivered", "archive", "unarchive", "delete"]),
    }),
    propose: (i: { match: string; action: string }) => ({
      type: "orders.update" as const,
      summary: `${packageWords[i.action]}: ${clip(i.match)}`,
      payload: dropUndefined(i),
    }),
  },

  package_add: {
    description:
      "Start tracking a package from a tracking number or order number the user gives (like Packages → Add). Runs on the phone after Confirm.",
    schema: z.strictObject({
      tracking_or_order: text(80).describe("Tracking number or order number, as the user gave it"),
      merchant: z.string().trim().max(80).optional(),
      items: z.string().trim().max(200).optional().describe("What was ordered, e.g. \"Running shoes\""),
    }),
    propose: (i: { tracking_or_order: string; merchant?: string; items?: string }) => ({
      type: "orders.add" as const,
      summary: `Track ${i.merchant ? clip(i.merchant, 30) + " " : ""}package ${clip(i.tracking_or_order, 40)}`,
      payload: dropUndefined(i),
    }),
  },

  save_journal: {
    description:
      "Write or rewrite the journal entry for a day (Journal). Use the user's words or a short summary they asked for, never invented events. An entry the user wrote themselves is never replaced (returns action kept_manual: say so). Returns { action: saved, journal }.",
    schema: z.strictObject({
      date: day.optional().describe("Default today"),
      content: z.string().trim().min(1).max(8000),
    }),
    toRpc: (i: { date?: string; content: string }) => ({ fn: "ai_save_journal", args: { p_date: i.date ?? null, p_content: i.content } }),
  },
};
