// ---- Charts in chat (show_chart) ----
// The assistant can attach one small chart to a reply ("show my bench progress", "steps this week"). The tool runs
// nothing: it validates the spec and hands it back, and the turn's reply carries it to the app as `charts`
// (index.ts), which draws it with Swift Charts. Numbers must come from earlier tool results (system prompt rule).
// Chat only: Claude chat over MCP can't draw it, so the connector leaves it out (CHAT_ONLY_TOOLS in tools.ts).
import { z } from "npm:zod@4.6.7";

export const MAX_CHART_POINTS = 120;
export const MAX_CHART_SERIES = 3;
/** Charts per reply (the prompt asks for one unless the user wants more). */
export const MAX_CHARTS = 3;

const label = (max: number) => z.string().trim().min(1).max(max);

export const chartPoint = z.strictObject({
  x: label(40).describe("ISO date (YYYY-MM-DD or a full ISO time) or a short label such as \"Mon\" or \"Bench\""),
  y: z.number().finite().min(-1e12).max(1e12),
});

export const chartSeries = z.strictObject({
  name: label(40),
  points: z.array(chartPoint).min(1).max(MAX_CHART_POINTS),
});

export const chartSpec = z.strictObject({
  title: label(80),
  kind: z.enum(["line", "bar", "area", "ring", "stat"]).describe("line/area for trends over time, bar for comparing amounts, ring for progress toward a goal, stat for one number"),
  unit: z.string().trim().max(16).optional().describe("e.g. lb, steps, $, h"),
  series: z.array(chartSeries).min(1).max(MAX_CHART_SERIES),
  y_label: z.string().trim().max(40).optional(),
  goal: z.number().finite().min(-1e12).max(1e12).optional().describe("Target line (line/bar/area) or the ring's full value"),
  note: z.string().trim().max(160).optional().describe("One short line under the chart, e.g. the source or the sample size"),
}).refine((c) => !(c.kind === "ring" && (c.goal === undefined || c.goal <= 0)), { message: "A ring needs goal > 0 (its full value)" })
  .refine((c) => c.kind === "stat" || c.kind === "ring" || c.series.some((s) => s.points.length >= 2), {
    message: "line, bar and area charts need at least 2 points",
  })
  .refine((c) => c.series.reduce((n, s) => n + s.points.length, 0) <= MAX_CHART_POINTS * 2, { message: "Too many points" });

export type ChartSpec = z.infer<typeof chartSpec>;

/** Drops undefined keys so the reply carries exactly the validated spec. */
const clean = (c: ChartSpec): ChartSpec => Object.fromEntries(Object.entries(c).filter(([, v]) => v !== undefined)) as ChartSpec;

export const CHART_TOOLS = {
  show_chart: {
    description:
      "Attach a small chart to your reply in the app (Swift Charts under your text). Use it for trends or comparisons over 4+ data points, or when the user asks for a chart or graph. Only chart numbers you got from tool results in this conversation; never invent or estimate points. One chart per reply unless asked. Returns { action: \"shown\" }; then write your short answer as usual (don't describe the chart point by point).",
    schema: chartSpec,
    local: (i: ChartSpec) => ({ action: "shown", chart: clean(i) }),
  },
};

/** The charts a turn showed, in order (at most MAX_CHARTS), for the reply's `charts`. */
export function chartsFrom(toolResults: { name: string; result: unknown }[]): ChartSpec[] {
  const out: ChartSpec[] = [];
  for (const { name, result } of toolResults) {
    if (name !== "show_chart" || !result || typeof result !== "object") continue;
    const chart = (result as { chart?: unknown }).chart;
    if (chart && typeof chart === "object") out.push(chart as ChartSpec);
    if (out.length === MAX_CHARTS) break;
  }
  return out;
}

// ---- Follow-up chips ----
// The reply may end with one line `[[follow-ups: a | b | c]]`; it is cut off the text (so it's never shown, spoken or
// saved in the chat history) and sent as `follow_ups`, which the app shows as tap-to-send chips.
export const MAX_FOLLOW_UPS = 3;
const FOLLOW_UP_LINE = /\n?[ \t]*\[\[\s*follow[- ]?ups?\s*:([^\]\n]*)\]\][ \t]*$/i;

export function splitFollowUps(reply: string): { reply: string; followUps: string[] } {
  const m = reply.match(FOLLOW_UP_LINE);
  if (!m) return { reply, followUps: [] };
  const seen = new Set<string>();
  const followUps = m[1].split("|").map((s) => s.replace(/\s+/g, " ").trim().replace(/^["']|["']$/g, ""))
    .filter((s) => s.length > 0 && s.length <= 60 && !seen.has(s.toLowerCase()) && seen.add(s.toLowerCase()))
    .slice(0, MAX_FOLLOW_UPS);
  return { reply: reply.slice(0, m.index).trimEnd(), followUps };
}
