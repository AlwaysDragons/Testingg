// ---- Open a screen from the chat (AI round 4) ----
// `open_screen` adds a button under the reply ("Open Reminders") that opens that screen through the app's own
// forge:// links (WidgetDeepLinks.swift), the same path widgets and Shortcuts use. Nothing opens until the user
// taps it, and nothing is written. Chat only (a `local` tool, so the MCP connector leaves it out).
import { z } from "npm:zod@4.6.7";

export const MAX_LINKS = 2;

/** Screen → forge:// host and the button's words. Ids are only for area and task. */
const SCREENS = {
  reminders: { host: "reminders", label: "Open Reminders" },
  quick_add: { host: "quickadd", label: "Open Quick add" },
  gym: { host: "gym", label: "Open Gym" },
  workout: { host: "workout", label: "Open the workout" },
  nutrition: { host: "nutrition", label: "Open Nutrition" },
  money: { host: "money", label: "Open Money" },
  pay: { host: "pay", label: "Open YMCA pay" },
  packages: { host: "packages", label: "Open Packages" },
  concerts: { host: "concerts", label: "Open Concerts" },
  lawn_bros: { host: "lawnbros", label: "Open Lawn Bros" },
  lawn_bros_leads: { host: "lawnbros/leads", label: "Open Lawn Bros leads" },
  area: { host: "area", label: "Open area" },
  task: { host: "task", label: "Open it" },
} as const;

export type Screen = keyof typeof SCREENS;
export type ScreenLink = { label: string; url: string };

const screenSchema = z.strictObject({
  screen: z.enum(Object.keys(SCREENS) as [Screen, ...Screen[]]),
  id: z.uuid().optional().describe("Required for area (area id) and task (item id), from earlier tool results"),
  label: z.string().trim().min(1).max(32).optional().describe("Button words when the default doesn't fit, e.g. \"Open Gym\""),
}).refine((i) => (i.screen === "area" || i.screen === "task") ? !!i.id : true, { message: "area and task need an id" });

export function linkFor(i: { screen: Screen; id?: string; label?: string }): ScreenLink {
  const s = SCREENS[i.screen];
  const path = (i.screen === "area" || i.screen === "task") && i.id ? `/${i.id.toLowerCase()}` : "";
  return { label: i.label ?? s.label, url: `forge://${s.host}${path}` };
}

export const SCREEN_TOOLS = {
  open_screen: {
    description:
      "Add a button under your reply that opens a screen of the app when the user taps it: reminders, quick_add, gym, workout (the one being logged), nutrition, money, pay (YMCA pay), packages, concerts, lawn_bros, lawn_bros_leads, area (needs the area id) or task (needs the item id). Use it when the user asks to open, show or go to something, or when the answer is best finished there (\"Open Reminders\" after listing 12 overdue). At most one per reply unless asked. Nothing opens or changes until they tap.",
    schema: screenSchema,
    local: (i: z.infer<typeof screenSchema>) => ({ action: "linked", link: linkFor(i) }),
  },
};

/** The buttons a turn added, in order, without repeats (at most MAX_LINKS), for the reply's `links`. */
export function linksFrom(toolResults: { name: string; result: unknown }[]): ScreenLink[] {
  const out: ScreenLink[] = [];
  for (const { name, result } of toolResults) {
    if (name !== "open_screen" || !result || typeof result !== "object") continue;
    const link = (result as { link?: ScreenLink }).link;
    if (link && typeof link.url === "string" && !out.some((l) => l.url === link.url)) out.push(link);
    if (out.length === MAX_LINKS) break;
  }
  return out;
}
