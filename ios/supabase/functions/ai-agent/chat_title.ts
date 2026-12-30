// Round 8: short chat titles. A new chat used to be titled with its first message cut at 48 characters
// ("can you check what i have going on tomorrow and also …"). On the first turn of a new chat the app sends
// `name_thread` (the title it saved, so a rename you made in the meantime is never overwritten); the model ends
// its reply with one line `[[title: Tomorrow's plan]]`, which is cut off the text (never shown, spoken or saved)
// and written to chat_threads only while the title is still the one the app saved.

export const MAX_TITLE_CHARS = 48;

/** Added to the user turn (not the system prompt, so the cached prefix stays the same) on a new chat's first turn. */
export const NAME_THREAD_CONTEXT =
  "\n\nThis is the first message of a new chat: after the reply (and before any follow-ups line) add one line exactly like [[title: Tomorrow's plan]], 2 to 5 plain words naming what the chat is about, no quotes or emoji.";

const TITLE_LINE = /^[ \t]*\[\[\s*title\s*:([^\]\n]*)\]\][ \t]*$/im;

/** A title the app can show: one line, no wrapping quotes or end punctuation, at most 48 characters. Null if empty. */
export function cleanTitle(raw: string): string | null {
  let t = raw.replace(/\s+/g, " ").trim().replace(/^["'“‘]+|["'”’]+$/g, "").replace(/[.!?:;,]+$/, "").trim();
  if (!t || !/[\p{L}\p{N}]/u.test(t)) return null;
  if (t.length > MAX_TITLE_CHARS) {
    const cut = t.slice(0, MAX_TITLE_CHARS - 1);
    const space = cut.lastIndexOf(" ");
    t = (space > 20 ? cut.slice(0, space) : cut).trimEnd() + "…";
  }
  return t;
}

/** Cuts the `[[title: …]]` line off a reply wherever the model put it (before or after the follow-ups line). */
export function splitTitle(reply: string): { reply: string; title: string | null } {
  const m = reply.match(TITLE_LINE);
  if (!m || m.index === undefined) return { reply, title: null };
  const rest = (reply.slice(0, m.index) + reply.slice(m.index + m[0].length)).replace(/\n{3,}/g, "\n\n").trim();
  return { reply: rest, title: cleanTitle(m[1]) };
}

/** The `name_thread` field: the title the app saved for a brand-new chat, else null (an old app, or not a new chat). */
export function parseNameThread(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const t = value.trim();
  return t && t.length <= 200 ? t : null;
}

type UpdateTitle = (threadId: string, title: string, ifTitle: string) => PromiseLike<{ data?: unknown[] | null; error: { message: string } | null }>;

/** Saves the new title only when there is one, it's different, and the chat still has the title the app saved. */
export async function saveTitle(threadId: string | null, saved: string | null, title: string | null, update: UpdateTitle): Promise<string | null> {
  if (!threadId || !saved || !title || title === saved) return null;
  try {
    const { data, error } = await update(threadId, title, saved);
    if (error) { console.error("ai-agent: saving the chat title failed", error.message); return null; }
    // No row matched: you renamed the chat while the reply was being written. Yours stays.
    return Array.isArray(data) && data.length === 0 ? null : title;
  } catch (err) {
    console.error("ai-agent: saving the chat title failed", err);
    return null;
  }
}
