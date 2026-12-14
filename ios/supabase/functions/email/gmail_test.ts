import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import { authUrl, classifyPrompt, parseFrom, parseReport, REPORT_TOOL, scanQuery, signState, verifyState } from "./gmail.ts";

Deno.test("state round-trips, rejects tampering, other secrets and expiry", async () => {
  const s = await signState("user-1", "secret", 1_000);
  assertEquals(await verifyState(s, "secret", 2_000), "user-1");
  assertEquals(await verifyState(s, "other", 2_000), null);
  assertEquals(await verifyState(s, "secret", 1_000 + 11 * 60_000), null);
  const [body, sig] = s.split(".");
  const forged = btoa(JSON.stringify({ u: "user-2", e: 9e15 })).replace(/=+$/, "");
  assertEquals(await verifyState(`${forged}.${sig}`, "secret", 2_000), null);
  assertEquals(await verifyState(body, "secret", 2_000), null);
  assertEquals(await verifyState("", "secret"), null);
});

Deno.test("auth URL asks for offline read-only Gmail", () => {
  const u = new URL(authUrl("cid", "https://x/functions/v1/email/callback", "st"));
  assertEquals(u.searchParams.get("access_type"), "offline");
  assert(u.searchParams.get("scope")!.includes("gmail.readonly"));
  assertEquals(u.searchParams.get("state"), "st");
});

Deno.test("scan query: first scan 3 days, then since last scan with overlap", () => {
  const now = Date.UTC(2026, 11, 14);
  assert(scanQuery(null, now).startsWith(`after:${(now - 3 * 86_400_000) / 1000} `));
  assert(scanQuery(new Date(now).toISOString(), now).startsWith(`after:${(now - 300_000) / 1000} `));
  assert(scanQuery(null, now).includes("-category:promotions"));
});

Deno.test("parseFrom", () => {
  assertEquals(parseFrom('"Jane Doe" <Jane@X.com>'), { name: "Jane Doe", email: "jane@x.com" });
  assertEquals(parseFrom("bob@y.com"), { name: null, email: "bob@y.com" });
  assertEquals(parseFrom(null), { name: null, email: null });
});

Deno.test("parseReport keeps only valid, known, unique keys", () => {
  const keys = new Set(["0", "1"]);
  const r = parseReport({ important: [
    { key: "0", category: "business", importance: 3, why: "Client" },
    { key: "0", category: "business", importance: 3, why: "dup" },
    { key: "9", category: "bills", importance: 2, why: "unknown" },
  ] }, keys);
  assertEquals(r.length, 1);
  assertEquals(parseReport({ important: [{ key: "1", category: "spam", importance: 2, why: "" }] }, keys), []);
  assertEquals(parseReport("nope", keys), []);
});

Deno.test("classify prompt carries memories and emails; tool schema is an object", () => {
  const p = classifyPrompt([{ key: "0", account: "a@g.com", from: "Mrs. Lopez", subject: "Friday?", snippet: "Can you mow", date: "2026-12-14" }], "- Mrs. Lopez is a client");
  assert(p.includes("Mrs. Lopez is a client") && p.includes('<email key="0">'));
  assertEquals(REPORT_TOOL.input_schema.type, "object");
});
