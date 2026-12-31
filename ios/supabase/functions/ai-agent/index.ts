// ai-agent Edge Function.
// POST { "message": "...", "thread_id"?: uuid, "image"?: { media_type, data (base64) } } with the user's Supabase session token as `Authorization: Bearer <jwt>`.
// Returns { reply, device_actions, tool_calls, changes, created, sources }: `changes` is one result card per row the turn
// wrote (results.ts), `created` the rows it added (for the app's Undo; updates of existing rows are not in it),
// `sources` the web pages behind the reply ([{ title, url }], at most 8, in the order of the reply's [n] markers;
// empty when it didn't search), `charts` the show_chart specs (chart_tool.ts, at most 3) and `follow_ups` up to 3
// short tap-to-send suggestions (cut off the reply's last line), `links` up to 2 buttons that open a screen of the app
// (open_screen; screen_tool.ts).
// AI round 4: `stream: true` answers as NDJSON instead: { type: "progress", labels } lines before each tool round,
// { type: "ping" } every 10 s, then one { type: "done", result: <the JSON above> } or { type: "error", status, error }.
// `confirm_deletes: true` (sent by apps that can run them) turns the dashboard delete tools into Confirm cards
// (confirm_deletes.ts); without it deletes run right away, as before.
// AI round 5: `auto_apply_edits: true` (Settings → Assistant → "Apply edits without asking") marks Hevy and calendar
// edits `auto_apply` so the phone runs them with Undo, and `edits` carries the previous values of reminders the turn
// changed (auto_apply.ts). Earlier messages are clipped (prompt_compact.ts) to save tokens.
// Round 6: a turn that fails after it changed something answers 200 with `partial: true`, a short reply and the cards
// for what was done (partial.ts), instead of an error the app would resend. A tool that throws is a tool error.
// Round 8: `name_thread: "<the title the app saved>"` on a new chat's first turn: the model names the chat, the
// title line is cut off the reply, saved to chat_threads (only if still that title) and returned as `title` (chat_title.ts).
// Task modes: POST { "mode": "briefing", "params": {...} } returns { result, reply, device_actions, tool_calls }
// (see tasks.ts); task runs are not saved to the chat history.
//
// Secrets: ANTHROPIC_API_KEY (set with `supabase secrets set`). SUPABASE_URL and SUPABASE_ANON_KEY
// are injected by Supabase. The service_role key is NOT used: every query runs as the user, so RLS applies.
// Optional: AI_MODEL (default claude-sonnet-5-5), AI_EFFORT (default medium), AI_WEB_SEARCH ("off" turns off
// Anthropic web search and web fetch in chat; on by default).
import Anthropic from "npm:@anthropic-ai/sdk@1.3.0";
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2.118.0";
import { type AgentDeps, DEFAULT_MODEL, deviceBlock, historyFrom, loadThreadHistory, MAX_DEVICE_CONTEXT_CHARS, memoryBlock, nowLine, parseImage, parseThreadId, pickApiKey, runAgent, SYSTEM_PROMPT, webTools } from "./agent.ts";
import { changeCards } from "./results.ts";
import { chartsFrom, splitFollowUps } from "./chart_tool.ts";
import { createdRows, taskFor, toolsFor } from "./tasks.ts";
import { APP_CONFIRM_ONLY_TOOLS, runTool, type ToolOutcome } from "./tools.ts";
import { storageSigner } from "./job_photos_tools.ts";
import { CONFIRMED_DELETES, proposeDelete } from "./confirm_deletes.ts";
import { linksFrom } from "./screen_tool.ts";
import { streamLine } from "./progress.ts";
import { parseQuoteImages, quoteLead, runQuote } from "./lb_quote.ts";
import { AUTO_APPLY_CONTEXT, autoApplyOutcome, type EditSnapshot, withEditSnapshot } from "./auto_apply.ts";
import { clipHistory } from "./prompt_compact.ts";
import { tableWriter } from "./food_log.ts";
import { estimateForApp, GUESS_PROMPT, parseGuesses } from "./food_estimate.ts";
import { hasEffects, newTurnLog, partialReply, recordOutcome } from "./partial.ts";
import { NAME_THREAD_CONTEXT, parseNameThread, saveTitle, splitTitle } from "./chat_title.ts";

const MAX_MESSAGE_CHARS = 4000;
const HISTORY_LIMIT = 20;
const EFFORTS = ["low", "medium", "high", "xhigh", "max"] as const;

// Server key (optional when the app sends the user's own key in `x-anthropic-key`, saved in the iOS Keychain).
const ENV_KEY = Deno.env.get("ANTHROPIC_API_KEY");
const anthropic = new Anthropic({ apiKey: ENV_KEY });
const effortEnv = Deno.env.get("AI_EFFORT") as AgentDeps["effort"];
const effort = effortEnv && EFFORTS.includes(effortEnv) ? effortEnv : "medium";
const model = Deno.env.get("AI_MODEL") || DEFAULT_MODEL;
const webSearchFlag = Deno.env.get("AI_WEB_SEARCH");

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-anthropic-key",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const auth = req.headers.get("Authorization");
  if (!auth?.startsWith("Bearer ")) return json({ error: "unauthorized" }, 401);

  // A client acting as this user: RLS limits every read and write to their rows.
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  // Private job photos are signed as the user (Storage applies the bucket's per-user-folder policies).
  const toolExtras = {
    signUrls: storageSigner(Deno.env.get("SUPABASE_URL")!, { Authorization: auth, apikey: Deno.env.get("SUPABASE_ANON_KEY")! }),
    // log_food writes the same meal logs + metrics as the app's Nutrition page, as the user (food_log.ts).
    foodWriter: tableWriter({
      areas: () => db.from("areas").select("id,name,config"),
      createArea: (row) => db.from("areas").insert(row).select("id,name,config").single(),
      insert: (table, rows) => db.from(table).insert(rows).select(table === "metrics" ? "id,name,value" : "id"),
      remove: (table, ids) => db.from(table).delete().in("id", ids),
    }),
    foodSeen: new Set<string>(),
  };
  // Checked alongside the history reads below (one round trip less before the model starts); nothing is
  // written and no model is called until it passes, and the reads themselves run as the user (RLS).
  const userCheck = db.auth.getUser(auth.slice(7)).then(({ data, error }) => !error && !!data.user, () => false);
  const unauthorized = () => json({ error: "unauthorized" }, 401);

  let message: string;
  let mode = "chat";
  let params: Record<string, unknown> = {};
  let deviceContext = "";
  let threadId: string | null = null;
  let image: ReturnType<typeof parseImage> = null;
  let stream = false;
  let confirmDeletes = false;
  let autoApplyEdits = false;
  let nameThread: string | null = null;
  let quoteImages: unknown = undefined;
  try {
    const body = await req.json();
    message = typeof body?.message === "string" ? body.message.trim() : "";
    if (typeof body?.mode === "string") mode = body.mode;
    if (body?.params && typeof body.params === "object") params = body.params;
    const t = parseThreadId(body?.thread_id);
    if (t === "invalid") return json({ error: "invalid_thread" }, 400);
    threadId = t;
    image = parseImage(body?.image);
    if (image === "invalid") return json({ error: "image_invalid" }, 400);
    stream = body?.stream === true;
    confirmDeletes = body?.confirm_deletes === true;
    autoApplyEdits = body?.auto_apply_edits === true;
    nameThread = parseNameThread(body?.name_thread);
    quoteImages = body?.images;
    if (typeof body?.device_context === "string") deviceContext = body.device_context.trim().slice(0, MAX_DEVICE_CONTEXT_CHARS);
  } catch {
    return json({ error: "invalid_json" }, 400);
  }
  if (JSON.stringify(params).length > MAX_MESSAGE_CHARS * 2) return json({ error: "params_too_long" }, 400);
  // The user's own key (never stored or logged here) wins; otherwise the server secret.
  const apiKey = pickApiKey(req.headers.get("x-anthropic-key"), ENV_KEY);
  if (!apiKey) return json({ error: "no_api_key", reply: "Add your Claude API key in Settings first." }, 400);
  const llm = apiKey === ENV_KEY ? anthropic : new Anthropic({ apiKey });
  // Lawn Bros "Get AI quote": pictures + lead details → a priced draft (lb_quote.ts). Saves nothing, sends nothing.
  if (mode === "lawnbros_quote") {
    const images = parseQuoteImages(quoteImages);
    if (typeof images === "string") return json({ error: images }, 400);
    const lead = quoteLead.safeParse(params.lead ?? {});
    if (!lead.success) return json({ error: "lead_invalid" }, 400);
    if (!(await userCheck)) return unauthorized();
    try {
      const out = await runQuote((p) => llm.beta.messages.create(p), model, lead.data, images);
      return out.ok ? json({ quote: out.quote }) : json({ error: out.error }, 502);
    } catch (err) {
      return failure(err);
    }
  }
  // Nutrition "Log food" composer: estimates for the review card; nothing is saved here (the app logs after review).
  if (mode === "food_estimate") {
    const text = typeof params.text === "string" ? params.text.trim().slice(0, 1000) : "";
    if (!text) return json({ error: "text_required" }, 400);
    if (!(await userCheck)) return unauthorized();
    const result = await estimateForApp(text, { useOpenFoodFacts: true }, async (foods) => {
      const res = await llm.beta.messages.create({
        model, max_tokens: 600, system: GUESS_PROMPT,
        messages: [{ role: "user", content: foods.map((f, i) => `${i + 1}. ${f}`).join("\n") }],
      });
      const reply = (res.content ?? []).map((b: { type: string; text?: string }) => b.type === "text" ? b.text ?? "" : "").join("");
      return parseGuesses(reply, foods.length);
    });
    return json({ result, reply: null, device_actions: [], tool_calls: [], tool_results: [] });
  }
  if (mode !== "chat") return (await userCheck) ? runTask(mode, params, db, llm) : unauthorized();
  // A photo alone is a fine message; history keeps a text marker (the photo itself is not stored).
  if (!message && image) message = "What's in this photo?";
  if (!message) return json({ error: "message_required" }, 400);
  if (message.length > MAX_MESSAGE_CHARS) return json({ error: "message_too_long" }, 400);

  // Prior turns of this chat (newest N, then oldest first) and the user's settings.
  const [isUser, rows, { data: settings }, { data: memories }] = await Promise.all([
    userCheck,
    loadThreadHistory(threadId, (filter) => {
      const q = db.from("ai_messages").select("role, content").in("role", ["user", "assistant"]);
      const scoped = filter === "thread" ? q.eq("thread_id", threadId) : filter === "default" ? q.is("thread_id", null) : q;
      return scoped.order("created_at", { ascending: false }).limit(HISTORY_LIMIT);
    }),
    db.from("user_settings").select("timezone, default_notify_mode").maybeSingle(),
    db.rpc("ai_memory_context"),
  ]);
  if (!isUser) return unauthorized();
  const history = clipHistory(historyFrom([...rows].reverse()));
  // A trailing user turn means the last request failed before a reply; don't send two user turns.
  if (history.length && history[history.length - 1].role === "user") history.pop();

  // thread_id only when the app sent one, so this works before the chat_threads migration too.
  const inThread = threadId ? { thread_id: threadId } : {};
  const { data: saved, error: saveError } = await db.from("ai_messages").insert({ role: "user", content: image ? `[Photo] ${message}` : message, ...inThread })
    .select("id").single();
  if (saveError) return json({ error: saveError.code === "23503" ? "unknown_thread" : "save_failed" }, saveError.code === "23503" ? 400 : 500);

  // Per-request facts go in the user turn (not the system prompt) so the cached prefix stays stable.
  const context = nowLine(settings?.timezone, settings?.default_notify_mode) + memoryBlock(memories) + deviceBlock(deviceContext)
    + (autoApplyEdits ? AUTO_APPLY_CONTEXT : "");
  // A new chat's first turn: the model names the chat (chat_title.ts). Only with a thread and no earlier turns.
  const wantsTitle = !!nameThread && !!threadId && history.length === 0;
  const turnContext = wantsTitle ? context + NAME_THREAD_CONTEXT : context;

  // Deletes in chat wait for Confirm when the app can run them (confirm_deletes.ts).
  // Reminder edits keep their previous values for Undo; Hevy / calendar edits are marked for the phone to apply.
  const edits: EditSnapshot[] = [];
  // What this turn already did, so a failure later in the turn never invites a resend that repeats it (partial.ts).
  const log = newTurnLog();
  const chatTool = async (name: string, input: unknown): Promise<ToolOutcome> => {
    if (!confirmDeletes && APP_CONFIRM_ONLY_TOOLS.has(name)) return { ok: false, error: "needs_app_update: delete it in the app" };
    if (confirmDeletes && CONFIRMED_DELETES[name]) {
      const proposed = await proposeDelete(name, input, (table, id) => db.from(table).select("*").eq("id", id).maybeSingle());
      recordOutcome(log, name, proposed);
      return proposed;
    }
    const { outcome, edit } = await withEditSnapshot(name, input,
      (id) => db.from("reminders").select("*").eq("id", id).maybeSingle(),
      () => runTool(name, input, (fn, args) => db.rpc(fn, args), toolExtras));
    if (edit) edits.push(edit);
    const out = autoApplyEdits ? autoApplyOutcome(name, outcome) : outcome;
    recordOutcome(log, name, out);
    return out;
  };

  const turn = async (onProgress?: (labels: string[]) => void): Promise<{ status: number; body: Record<string, unknown> }> => {
    try {
      const result = await runAgent(history, {
        role: "user",
        content: image
          ? [{ type: "text", text: turnContext }, image, { type: "text", text: message }]
          : [{ type: "text", text: turnContext }, { type: "text", text: message }],
      }, {
        createMessage: (params) => createWithWebFallback(llm, params),
        runTool: chatTool,
        model,
        effort,
        serverTools: webTools(model, webSearchFlag, settings?.timezone),
        onProgress,
      });

      // A turn that only called tools can end without text; never show an empty bubble.
      // Follow-up chips come off the end of the text, so they're never shown, spoken or saved in the history.
      // The title line (first turn of a new chat) comes off too, wherever the model put it.
      const titled = splitTitle(result.reply);
      const { reply: replyText, followUps } = splitFollowUps(titled.reply);
      result.reply = replyText;
      if (!result.reply) result.reply = result.toolCalls.some((c) => c.ok) ? "Done." : "I couldn't do that. Try rephrasing.";
      const { error: replyError } = await db.from("ai_messages").insert({
        role: "assistant",
        content: result.reply,
        ...inThread,
        tool_calls: result.toolCalls.length ? result.toolCalls : null,
      });
      // The reply still goes back to the app; it just won't be in the chat history.
      if (replyError) console.error("ai-agent: saving the reply failed", replyError.message);

      const toolResults = result.toolResults ?? [];
      const title = wantsTitle
        ? await saveTitle(threadId, nameThread, titled.title, (id, t, ifTitle) =>
          db.from("chat_threads").update({ title: t }).eq("id", id).eq("title", ifTitle).select("id"))
        : null;
      return { status: 200, body: {
        reply: result.reply, device_actions: result.deviceActions, tool_calls: result.toolCalls,
        changes: changeCards(toolResults), created: createdRows(toolResults), sources: result.sources ?? [],
        charts: chartsFrom(toolResults), follow_ups: followUps, links: linksFrom(toolResults), edits,
        ...(title ? { title } : {}),
      } };
    } catch (err) {
      // Log details server-side only; the app gets a generic error.
      console.error("ai-agent failed", err);
      // Something already changed: end as a reply with its cards (and keep your message), so the app doesn't hand
      // the text back for a resend that would do it all again.
      if (hasEffects(log)) {
        const reply = partialReply(log);
        const { error: e } = await db.from("ai_messages").insert({ role: "assistant", content: reply, ...inThread });
        if (e) console.error("ai-agent: saving the partial reply failed", e.message);
        return { status: 200, body: {
          reply, device_actions: log.deviceActions, tool_calls: [], changes: changeCards(log.writes),
          created: createdRows(log.writes), sources: [], charts: [], follow_ups: [], links: [], edits, partial: true,
        } };
      }
      // The app hands the text back for a resend: drop this turn's saved copy so it isn't in the history twice.
      if (saved?.id) await db.from("ai_messages").delete().eq("id", saved.id);
      return failureBody(err);
    }
  };

  if (!stream) {
    const out = await turn();
    return json(out.body, out.status);
  }
  // Live progress: lines as the turn runs. If the phone goes away mid-turn the turn still finishes and is saved.
  const body = new ReadableStream<Uint8Array>({
    async start(controller) {
      const send = (event: Record<string, unknown>) => {
        try { controller.enqueue(streamLine(event)); } catch { /* the phone went away */ }
      };
      const ping = setInterval(() => send({ type: "ping" }), 10_000);
      try {
        const out = await turn((labels) => send({ type: "progress", labels }));
        send(out.status === 200 ? { type: "done", result: out.body } : { type: "error", status: out.status, ...out.body });
      } finally {
        clearInterval(ping);
        try { controller.close(); } catch { /* already closed */ }
      }
    },
  });
  return new Response(body, { headers: { ...cors, "Content-Type": "application/x-ndjson; charset=utf-8", "Cache-Control": "no-cache" } });
});

// deno-lint-ignore no-explicit-any
type Db = SupabaseClient<any, "public", "public", any, any>;

async function contextLine(db: Db) {
  const { data: settings } = await db.from("user_settings").select("timezone, default_notify_mode").maybeSingle();
  const s = settings as { timezone?: string; default_notify_mode?: string } | null;
  return nowLine(s?.timezone, s?.default_notify_mode);
}

/** One-shot task modes (briefing, ...): scoped tools, a structured result, no chat history. */
async function runTask(mode: string, params: Record<string, unknown>, db: Db, llm: Anthropic) {
  const task = taskFor(mode);
  if (!task) return json({ error: "unknown_mode" }, 400);
  const invalid = task.check?.(params);
  if (invalid) return json({ error: invalid }, 400);
  try {
    const result = await runAgent([], {
      role: "user",
      content: [{ type: "text", text: await contextLine(db) }, { type: "text", text: task.prompt(params) }],
    }, {
      createMessage: (p) => llm.beta.messages.create(p),
      runTool: (name, input) =>
        (task.tools as string[]).includes(name)
          ? runTool(name, input, (fn, args) => db.rpc(fn, args))
          : Promise.resolve({ ok: false as const, error: `tool_not_allowed: ${name}` }),
      model,
      effort: task.effort ?? effort,
      system: `${SYSTEM_PROMPT}\n\n${task.instructions}`,
      tools: toolsFor(task),
      finish: task.finish,
    });
    if (result.result === undefined) return json({ error: "task_incomplete", reply: result.reply }, 502);
    const final = task.after
      ? await task.after({ result: result.result, toolResults: result.toolResults ?? [], params, db })
      : result.result;
    return json({ result: final, reply: result.reply, device_actions: result.deviceActions, tool_calls: result.toolCalls,
      tool_results: result.toolResults ?? [] });
  } catch (err) {
    console.error(`ai-agent task ${mode} failed`, err);
    return failure(err);
  }
}

// Map Anthropic errors to codes the app can explain (a wrong key or no credit is the user's to fix).
function failureBody(err: unknown): { status: number; body: Record<string, unknown> } {
  if (err instanceof Anthropic.RateLimitError) return { status: 429, body: { error: "rate_limited" } };
  if (err instanceof Anthropic.AuthenticationError || err instanceof Anthropic.PermissionDeniedError) {
    return { status: 400, body: { error: "bad_api_key" } };
  }
  if (err instanceof Anthropic.BadRequestError && /credit balance/i.test(err.message)) return { status: 400, body: { error: "no_credit" } };
  if (err instanceof Anthropic.InternalServerError || (err instanceof Anthropic.APIError && err.status === 529)) {
    return { status: 503, body: { error: "overloaded" } };
  }
  return { status: 502, body: { error: "agent_failed" } };
}
function failure(err: unknown) {
  const out = failureBody(err);
  return json(out.body, out.status);
}

/** If the key's organization can't use web search/fetch (a 400 naming them), retry the same request without
 *  those tools, so chat keeps working instead of failing. */
// deno-lint-ignore no-explicit-any
export async function createWithWebFallback(llm: { beta: { messages: { create: (p: any) => Promise<any> } } }, params: any) {
  try {
    return await llm.beta.messages.create(params);
  } catch (err) {
    const tools = Array.isArray(params?.tools) ? params.tools : [];
    const isWeb = (t: { type?: string }) => typeof t?.type === "string" && t.type.startsWith("web_");
    const msg = err instanceof Error ? err.message : String(err);
    if (!(err instanceof Anthropic.BadRequestError) || !tools.some(isWeb) || !/web_|server tool|tool/i.test(msg)) throw err;
    console.error("ai-agent: web tools refused, retrying without them", msg);
    const { container: _c, ...rest } = params;
    return await llm.beta.messages.create({ ...rest, tools: tools.filter((t: { type?: string }) => !isWeb(t)) });
  }
}
