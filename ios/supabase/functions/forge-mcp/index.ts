// forge-mcp Edge Function: a Claude connector (MCP over HTTP) for the Forge dashboard.
// Add it in Claude → Settings → Connectors → Add custom connector with the URL the app shows
// (Settings → Connect Claude): https://<project>.supabase.co/functions/v1/forge-mcp/k/<key>
//
// Auth: a connector key (created in the app; only its SHA-256 hash is stored). JWT verification is off
// for this function (see config.toml) because Claude sends the key, not a Supabase session.
// Every tool call runs in a transaction as the key's user (role authenticated + their uid), so RLS
// and the ai_* functions behave exactly as they do for the in-app assistant. No service_role key.
// Env: SUPABASE_DB_URL (injected by Supabase).
import postgres from "npm:postgres@3.4.7";
import { runTool, type ToolOutcome } from "../ai-agent/tools.ts";
import { handleMessage, keyFrom, sha256Hex } from "./mcp.ts";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { max: 3, prepare: false, idle_timeout: 20 });

const headers = { "Content-Type": "application/json", "Access-Control-Allow-Origin": "*" };
const reply = (body: unknown, status = 200) =>
  new Response(body === null ? null : JSON.stringify(body), { status, headers });

// Light per-instance rate limit: 120 calls per minute per user.
const recent = new Map<string, number[]>();
function allowed(uid: string) {
  const now = Date.now();
  const times = (recent.get(uid) ?? []).filter((t) => now - t < 60_000);
  times.push(now);
  recent.set(uid, times);
  return times.length <= 120;
}

/** Runs one ai_* function as the user, inside a transaction. */
async function rpcAs(uid: string, fn: string, args: Record<string, unknown>) {
  try {
    const rows = await sql.begin(async (tx) => {
      await tx.unsafe(
        "select set_config('role', 'authenticated', true), set_config('request.jwt.claim.sub', $1, true), set_config('request.jwt.claims', $2, true)",
        [uid, JSON.stringify({ sub: uid, role: "authenticated" })],
      );
      return await tx.unsafe("select public.mcp_call($1::text, $2::text::jsonb) as r", [fn, JSON.stringify(args)]);
    });
    return { data: (rows as unknown as { r: unknown }[])[0]?.r ?? null, error: null };
  } catch (err) {
    // Postgres errors from the ai_* functions are short codes ("area_not_found: Gym"); pass them on.
    return { data: null, error: { message: err instanceof Error ? err.message : "database_error" } };
  }
}

function callToolFor(uid: string) {
  return async (name: string, args: unknown): Promise<ToolOutcome> => {
    if (name === "get_context") {
      const { data, error } = await rpcAs(uid, "ai_get_context", {});
      return error ? { ok: false, error: error.message } : { ok: true, result: data, deviceAction: null };
    }
    return runTool(name, args, (fn, a) => rpcAs(uid, fn, a));
  };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: { ...headers, "Access-Control-Allow-Headers": "authorization, content-type, mcp-protocol-version, mcp-session-id" } });
  }
  // Stateless server: no SSE stream to open and no session to delete.
  if (req.method !== "POST") return reply({ error: "method_not_allowed" }, 405);

  const key = keyFrom(req);
  if (!key) return reply({ error: "missing_key" }, 401);
  const [row] = await sql`select public.connector_key_user(${await sha256Hex(key)}) as uid`;
  const uid = row?.uid as string | null;
  if (!uid) return reply({ error: "invalid_key" }, 401);
  if (!allowed(uid)) return reply({ jsonrpc: "2.0", id: null, error: { code: -32000, message: "rate_limited" } }, 429);

  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return reply({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error" } }, 400);
  }
  const res = await handleMessage(body, callToolFor(uid));
  return res === null ? reply(null, 202) : reply(res);
});
