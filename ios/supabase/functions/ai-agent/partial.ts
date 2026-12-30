// A chat turn that fails after it already changed something (round 6).
// Before, any failure (the model overloaded on round 3, a dropped connection to Claude) deleted the saved message
// and the app handed your text back for a resend, which ran the same changes twice (two reminders, two expenses).
// Now the tool outcomes are recorded as they come in; if something was written, or a Confirm card proposed, the
// turn ends as a normal reply that says it stopped early, with the cards for what was done. Nothing is resent.
import type { DeviceAction, ToolOutcome } from "./tools.ts";

/** Tools that only show something (no row is written). */
const SHOW_ONLY: ReadonlySet<string> = new Set(["show_chart", "open_screen"]);
const READ_NAME = /^(get|list|query|search|recall|person_history)(_|$)/;

export type TurnLog = {
  /** Successful tool results that wrote something, in order (for result cards and Undo). */
  writes: { name: string; result: unknown }[];
  /** Device actions the turn produced (Confirm cards, reminder syncs), in order. */
  deviceActions: DeviceAction[];
};

export const newTurnLog = (): TurnLog => ({ writes: [], deviceActions: [] });

/** True when this outcome changed the user's data (not a lookup, a chart or a proposal waiting for Confirm). */
export function wroteSomething(name: string, outcome: ToolOutcome): boolean {
  if (!outcome.ok || SHOW_ONLY.has(name) || READ_NAME.test(name)) return false;
  const action = outcome.deviceAction;
  if (action && "needs_confirmation" in action) return false;
  const r = outcome.result as { action?: unknown } | null;
  // A delete that became a Confirm card, or any other proposal, says "proposed".
  return !(r && typeof r === "object" && r.action === "proposed");
}

/** Records one tool outcome (call for every client tool the turn runs). */
export function recordOutcome(log: TurnLog, name: string, outcome: ToolOutcome) {
  if (!outcome.ok) return;
  if (outcome.deviceAction) log.deviceActions.push(outcome.deviceAction);
  if (wroteSomething(name, outcome)) log.writes.push({ name, result: outcome.result });
}

/** Whether a failed turn should end as a reply (something already happened) instead of an error to resend. */
export const hasEffects = (log: TurnLog) => log.writes.length > 0 || log.deviceActions.length > 0;

/** The reply for a turn that stopped early after changing something. Short; the cards under it say what. */
export function partialReply(log: TurnLog): string {
  const proposals = log.deviceActions.filter((a) => "needs_confirmation" in a).length;
  if (log.writes.length && proposals) {
    return "I hit a problem before I could finish. What's already done and what's waiting for you is below; check it before asking again.";
  }
  if (proposals) return "I hit a problem before I could finish. What I prepared is below.";
  return "I hit a problem before I could finish. What's already done is below; check it before asking again so nothing is added twice.";
}
