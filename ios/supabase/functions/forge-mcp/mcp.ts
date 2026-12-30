// Minimal MCP server (Streamable HTTP, stateless, JSON responses): initialize, ping, tools/list, tools/call.
// Runtime-agnostic so tests can drive it with a fake tool runner.
import { APP_CONFIRM_ONLY_TOOLS, CHAT_ONLY_TOOLS, DEVICE_ONLY_TOOLS, TOOL_DEFINITIONS, type ToolOutcome } from "../ai-agent/tools.ts";

export const SERVER_INFO = { name: "forge", version: "1.0.0" };
const PROTOCOL_VERSIONS = ["2025-06-18", "2025-03-26", "2024-11-05"];

export const INSTRUCTIONS = `Forge is the user's life dashboard: areas (gym, tasks, goals, habits, finance, custom) holding items, logs, metrics, reminders, people, documents and more.
- Call get_context first when dates or times matter: it gives the user's local time, timezone and UTC offset. Send timestamps in ISO 8601 with that offset.
- Look things up (query_area, list_reminders, search_all) before changing them, and reuse ids so items are updated, not duplicated.
- Never invent numbers. If the user says "remind me" without a time, ask for one.
- Reminders created or changed here reach Apple Reminders and notifications the next time the user opens the app.`;

// Extra tool that only the connector needs (the in-app assistant gets this in its prompt instead).
export const CONTEXT_TOOL = {
  name: "get_context",
  description: "The user's current local date and time, timezone, UTC offset and default notification mode. Call before working with dates.",
  input_schema: { type: "object" as const, properties: {}, additionalProperties: false },
};

// Hints for Claude clients: lookups are read-only; deletes are destructive (clients may ask before running them).
const READ_ONLY = /^(get_|list_|query_|search_|recall$|person_history$)/;
const DESTRUCTIVE = /^(delete_|forget$)/;
export const toolAnnotations = (name: string) =>
  READ_ONLY.test(name) ? { readOnlyHint: true } : { readOnlyHint: false, destructiveHint: DESTRUCTIVE.test(name) };

// Hevy and Calendar proposals need the phone (the user confirms them there), and show_chart only draws in the app,
// so the connector leaves them out.
export const MCP_TOOLS = [CONTEXT_TOOL, ...TOOL_DEFINITIONS.filter((t) => !DEVICE_ONLY_TOOLS.has(t.name) && !CHAT_ONLY_TOOLS.has(t.name) && !APP_CONFIRM_ONLY_TOOLS.has(t.name))].map((t) => ({
  name: t.name,
  description: t.description,
  inputSchema: t.input_schema,
  annotations: toolAnnotations(t.name),
}));

type Json = Record<string, unknown>;
export type CallTool = (name: string, args: unknown) => Promise<ToolOutcome>;

const ok = (id: unknown, result: unknown) => ({ jsonrpc: "2.0", id, result });
const fail = (id: unknown, code: number, message: string) => ({ jsonrpc: "2.0", id: id ?? null, error: { code, message } });

/** Handles one JSON-RPC message. Returns null for notifications (HTTP 202, no body). */
export async function handleMessage(msg: unknown, callTool: CallTool): Promise<Json | null> {
  if (!msg || typeof msg !== "object" || Array.isArray(msg)) return fail(null, -32600, "Invalid request");
  const { id, method, params } = msg as { id?: unknown; method?: unknown; params?: Json };
  // A JSON-RPC response from the client (this server sends no requests): accept it like a notification.
  if (method === undefined && id !== undefined && ("result" in msg || "error" in msg)) return null;
  if (typeof method !== "string") return fail(id, -32600, "Invalid request");
  // Notifications never get a response, whatever the method.
  if (id === undefined) return null;
  // MCP: request ids are strings or numbers, never null.
  if (typeof id !== "string" && typeof id !== "number") return fail(null, -32600, "Invalid request");

  switch (method) {
    case "initialize": {
      const asked = typeof params?.protocolVersion === "string" ? params.protocolVersion : "";
      return ok(id, {
        protocolVersion: PROTOCOL_VERSIONS.includes(asked) ? asked : PROTOCOL_VERSIONS[0],
        capabilities: { tools: { listChanged: false } },
        serverInfo: SERVER_INFO,
        instructions: INSTRUCTIONS,
      });
    }
    case "ping":
      return ok(id, {});
    case "tools/list":
      return ok(id, { tools: MCP_TOOLS });
    case "tools/call": {
      const name = params?.name;
      if (typeof name !== "string") return fail(id, -32602, "Missing tool name");
      if (!MCP_TOOLS.some((t) => t.name === name)) return fail(id, -32602, `Unknown tool: ${name}`);
      let outcome: ToolOutcome;
      try {
        outcome = await callTool(name, params?.arguments ?? {});
      } catch (err) {
        console.error("forge-mcp tool failed", name, err);
        outcome = { ok: false, error: "internal_error" };
      }
      // Tool failures are results (isError), so Claude sees them and can correct its call.
      return ok(id, outcome.ok
        ? { content: [{ type: "text", text: JSON.stringify(outcome.result ?? null) }] }
        : { content: [{ type: "text", text: outcome.error }], isError: true });
    }
    default:
      return fail(id, -32601, `Method not found: ${method}`);
  }
}

/** Most messages one HTTP request may carry (JSON-RPC batch, protocol 2025-03-26). */
export const MAX_BATCH = 20;

/**
 * Handles a request body: one message, or a JSON-RPC batch (an array, allowed by protocol 2025-03-26).
 * A batch gets an array of the responses to its requests; null when it held only notifications (HTTP 202).
 */
export async function handleBody(body: unknown, callTool: CallTool): Promise<Json | Json[] | null> {
  if (!Array.isArray(body)) return handleMessage(body, callTool);
  if (body.length === 0) return fail(null, -32600, "Invalid request");
  if (body.length > MAX_BATCH) return fail(null, -32600, `Batch too large (max ${MAX_BATCH})`);
  // In order: a later call may depend on an earlier write.
  const out: Json[] = [];
  for (const msg of body) {
    // Batches don't nest.
    const res = Array.isArray(msg) ? fail(null, -32600, "Invalid request") : await handleMessage(msg, callTool);
    if (res) out.push(res);
  }
  return out.length ? out : null;
}

/** The connector key from `Authorization: Bearer fk_…`, `/k/<key>` in the path, or `?key=`. */
export function keyFrom(req: Request): string | null {
  const auth = req.headers.get("Authorization");
  // The auth scheme is case-insensitive (RFC 9110).
  const bearer = auth?.match(/^bearer\s+(fk_\S+)\s*$/i);
  if (bearer) return bearer[1];
  const url = new URL(req.url);
  const m = url.pathname.match(/\/k\/(fk_[0-9a-f]{64})\/?$/);
  if (m) return m[1];
  const q = url.searchParams.get("key");
  return q?.startsWith("fk_") ? q : null;
}

export async function sha256Hex(s: string) {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return Array.from(new Uint8Array(buf), (b) => b.toString(16).padStart(2, "0")).join("");
}

/**
 * What a database error may tell Claude: messages the ai_* functions raise ("area_not_found: Gym") and
 * data/constraint errors (bad input) pass through; anything else (connection, permission, internal) is
 * logged and replaced, so hosts, roles and schema details stay server-side.
 */
export function dbErrorMessage(err: unknown): string {
  const e = err as { code?: unknown; message?: unknown } | null;
  const code = typeof e?.code === "string" ? e.code : "";
  if (/^(P0001|22[0-9A-Z]{3}|23[0-9A-Z]{3})$/.test(code) && typeof e?.message === "string") return e.message;
  console.error("forge-mcp database error", err);
  return "database_error";
}

/** Sliding-window limit per key (e.g. 120 calls/min per user). Idle keys are pruned so memory stays bounded. */
export class RateLimiter {
  private recent = new Map<string, number[]>();
  constructor(private max = 120, private windowMs = 60_000) {}

  allowed(key: string, now = Date.now()): boolean {
    if (this.recent.size > 1000) {
      for (const [k, ts] of this.recent) if (!ts.length || now - ts[ts.length - 1] >= this.windowMs) this.recent.delete(k);
    }
    const times = (this.recent.get(key) ?? []).filter((t) => now - t < this.windowMs);
    times.push(now);
    this.recent.set(key, times);
    return times.length <= this.max;
  }

  get size() { return this.recent.size; }
}
