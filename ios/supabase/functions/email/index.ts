// email Edge Function: connect Gmail accounts (read-only) and pull out the emails that matter.
//
//   POST {action:"start"}           (user JWT) → { url }  Google sign-in page; the app opens it.
//   GET  /email/callback?code&state (Google)   → stores the account, then redirects to forge://email-connected
//   POST {action:"scan", force?}    (user JWT) → { scanned, added }  checks new mail in every account.
//
// Secrets (supabase secrets set): GOOGLE_CLIENT_ID, GOOGLE_CLIENT_SECRET, ANTHROPIC_API_KEY.
// Optional: EMAIL_MODEL (default claude-haiku-5-5). SUPABASE_URL, SUPABASE_ANON_KEY and
// SUPABASE_SERVICE_ROLE_KEY are injected by Supabase. The service role is used only for the token
// table and for writing a user's own accounts/highlights; reads of user data go through RLS.
// Only sender, subject, a short preview and why it matters are stored, never full emails.
import Anthropic from "npm:@anthropic-ai/sdk@1.3.0";
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2.118.0";
import {
  authUrl, type Candidate, CLASSIFY_SYSTEM, classifyPrompt, header, parseFrom, parseReport, REPORT_TOOL, scanQuery, signState, verifyState,
} from "./gmail.ts";

const URL_BASE = Deno.env.get("SUPABASE_URL")!;
const CLIENT_ID = Deno.env.get("GOOGLE_CLIENT_ID") ?? "";
const CLIENT_SECRET = Deno.env.get("GOOGLE_CLIENT_SECRET") ?? "";
const REDIRECT_URI = `${URL_BASE}/functions/v1/email/callback`;
const MODEL = Deno.env.get("EMAIL_MODEL") || "claude-haiku-5-5";
const MAX_PER_ACCOUNT = 25;
const MIN_SCAN_GAP_MS = 10 * 60_000;

const anthropic = new Anthropic({ apiKey: Deno.env.get("ANTHROPIC_API_KEY") });
const admin = createClient(URL_BASE, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false, autoRefreshToken: false } });

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const appRedirect = (params: Record<string, string>) =>
  new Response(null, { status: 302, headers: { Location: `forge://email-connected?${new URLSearchParams(params)}` } });

Deno.serve(async (req) => {
  const url = new URL(req.url);
  if (req.method === "GET" && url.pathname.endsWith("/callback")) return callback(url);
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  if (!CLIENT_ID || !CLIENT_SECRET) return json({ error: "email_not_configured" }, 503);

  // The caller must be a signed-in user.
  const auth = req.headers.get("Authorization");
  if (!auth?.startsWith("Bearer ")) return json({ error: "unauthorized" }, 401);
  const db = createClient(URL_BASE, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: auth } }, auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: u, error: ue } = await db.auth.getUser(auth.slice(7));
  if (ue || !u.user) return json({ error: "unauthorized" }, 401);

  let body: { action?: string; force?: boolean } = {};
  try { body = await req.json(); } catch { return json({ error: "invalid_json" }, 400); }

  if (body.action === "start") return json({ url: authUrl(CLIENT_ID, REDIRECT_URI, await signState(u.user.id, CLIENT_SECRET)) });
  if (body.action === "scan") {
    try {
      return json(await scan(u.user.id, db, body.force === true));
    } catch (err) {
      console.error("email scan failed", err);
      return json({ error: "scan_failed" }, 502);
    }
  }
  return json({ error: "unknown_action" }, 400);
});

/** Google redirects here after sign-in: store the account and its refresh token, then back to the app. */
async function callback(url: URL): Promise<Response> {
  const userId = await verifyState(url.searchParams.get("state") ?? "", CLIENT_SECRET);
  const code = url.searchParams.get("code");
  if (!userId || !code) return appRedirect({ error: url.searchParams.get("error") ?? "expired" });
  try {
    const tok = await googleToken({ code, redirect_uri: REDIRECT_URI, grant_type: "authorization_code" });
    const profile = await gmail(tok.access_token, "profile");
    const email = String(profile.emailAddress ?? "").toLowerCase();
    if (!email) return appRedirect({ error: "no_email" });
    const { data: acct, error } = await admin.from("email_accounts")
      .upsert({ user_id: userId, provider: "gmail", email, status: "active" }, { onConflict: "user_id,provider,email" })
      .select("id").single();
    if (error || !acct) throw error ?? new Error("account upsert failed");
    if (tok.refresh_token) {
      const { error: se } = await admin.from("email_account_secrets")
        .upsert({ account_id: acct.id, refresh_token: tok.refresh_token, updated_at: new Date().toISOString() });
      if (se) throw se;
    }
    return appRedirect({ email });
  } catch (err) {
    console.error("email callback failed", err);
    return appRedirect({ error: "connect_failed" });
  }
}

async function googleToken(params: Record<string, string>) {
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ ...params, client_id: CLIENT_ID, client_secret: CLIENT_SECRET }),
  });
  const data = await res.json();
  if (!res.ok) throw Object.assign(new Error(`google token ${res.status}`), { code: data?.error });
  return data as { access_token: string; refresh_token?: string };
}

async function gmail(token: string, path: string) {
  const res = await fetch(`https://gmail.googleapis.com/gmail/v1/users/me/${path}`, { headers: { Authorization: `Bearer ${token}` } });
  if (!res.ok) throw new Error(`gmail ${res.status}`);
  return await res.json();
}

type Found = Candidate & { accountId: string; messageId: string; threadId: string | null; fromName: string | null; fromEmail: string | null; receivedAt: string };

// deno-lint-ignore no-explicit-any
async function scan(userId: string, db: SupabaseClient<any, "public", "public", any, any>, force: boolean) {
  const { data: accounts } = await admin.from("email_accounts").select("id, email, status, last_scanned_at").eq("user_id", userId);
  const now = Date.now();
  const due = (accounts ?? []).filter((a) => force || !a.last_scanned_at || now - new Date(a.last_scanned_at).getTime() > MIN_SCAN_GAP_MS);
  if (!due.length) return { scanned: 0, added: 0, skipped: "recent" };

  const found: Found[] = [];
  const scannedIds: string[] = [];
  for (const a of due) {
    const { data: secret } = await admin.from("email_account_secrets").select("refresh_token").eq("account_id", a.id).maybeSingle();
    if (!secret) { await admin.from("email_accounts").update({ status: "needs_reconnect" }).eq("id", a.id); continue; }
    let token: string;
    try {
      token = (await googleToken({ refresh_token: secret.refresh_token, grant_type: "refresh_token" })).access_token;
    } catch (err) {
      if ((err as { code?: string }).code === "invalid_grant") await admin.from("email_accounts").update({ status: "needs_reconnect" }).eq("id", a.id);
      continue;
    }
    // One account failing (Gmail outage, revoked access) doesn't stop the others.
    let list: { messages?: { id: string }[] };
    try {
      list = await gmail(token, `messages?maxResults=${MAX_PER_ACCOUNT}&q=${encodeURIComponent(scanQuery(a.last_scanned_at, now))}`);
    } catch (err) {
      console.error("email list failed", a.id, err);
      continue;
    }
    for (const m of list.messages ?? []) {
      const msg = await gmail(token, `messages/${m.id}?format=metadata&metadataHeaders=From&metadataHeaders=Subject`).catch(() => null);
      if (!msg) continue;
      const from = header(msg.payload?.headers, "From");
      const { name, email } = parseFrom(from);
      const receivedAt = new Date(Number(msg.internalDate) || now).toISOString();
      found.push({
        key: `${found.length}`, account: a.email, from: from ?? "unknown", subject: (header(msg.payload?.headers, "Subject") ?? "(no subject)").slice(0, 200),
        snippet: String(msg.snippet ?? "").slice(0, 300), date: receivedAt,
        accountId: a.id, messageId: m.id, threadId: msg.threadId ?? null, fromName: name, fromEmail: email, receivedAt,
      });
    }
    scannedIds.push(a.id);
  }

  let added = 0;
  if (found.length) {
    const { data: memories } = await db.rpc("ai_memory_context");
    const res = await anthropic.beta.messages.create({
      model: MODEL, max_tokens: 4000, system: CLASSIFY_SYSTEM,
      tools: [REPORT_TOOL], tool_choice: { type: "tool", name: "report" },
      messages: [{ role: "user", content: classifyPrompt(found, typeof memories === "string" ? memories : null) }],
    });
    const call = res.content.find((b) => b.type === "tool_use");
    const picks = parseReport(call && "input" in call ? call.input : null, new Set(found.map((f) => f.key)));
    const rows = picks.map((p) => {
      const f = found[Number(p.key)];
      return {
        user_id: userId, account_id: f.accountId, message_id: f.messageId, thread_id: f.threadId,
        from_name: f.fromName, from_email: f.fromEmail, subject: f.subject, snippet: f.snippet, received_at: f.receivedAt,
        category: p.category, importance: p.importance, why: p.why, action: p.action ?? null,
      };
    });
    if (rows.length) {
      const { error, count } = await admin.from("email_highlights")
        .upsert(rows, { onConflict: "account_id,message_id", ignoreDuplicates: true, count: "exact" });
      if (error) throw error;
      added = count ?? rows.length;
    }
  }
  if (scannedIds.length) await admin.from("email_accounts").update({ last_scanned_at: new Date(now).toISOString(), status: "active" }).in("id", scannedIds);
  return { scanned: found.length, added };
}
