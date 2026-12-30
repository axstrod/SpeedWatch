// SpeedWatch road finder: picks US roads for what a driver describes.
// The app sends the question plus up to 20 candidate roads (its own ratings,
// measured shape, distance, and live NWS/Caltrans conditions). Claude chooses
// and explains; it can only pick from the candidates it was sent.
//
// Deploy: Supabase dashboard > Edge Functions > Deploy a new function >
// "road-finder", paste this file. Then Edge Functions > Secrets: add
//   ANTHROPIC_API_KEY  (from console.anthropic.com > API keys)
// Needs migration 0016_premium.sql (reserve_road_ai). Premium only: accounts
// without a checked purchase get 402. Each purchase gets 60 AI answers in any
// 30 days (the app picks roads on the phone after that). Limits in any 24 hours:
// 40 questions per account, 80 per network, 500 for everyone together (the
// real cap on the Anthropic bill), reserved BEFORE Claude is called so
// requests sent together can't slip past. Accounts need a handle first.
// Until the secret exists it answers 501 and the app answers on the phone.
import Anthropic from "npm:@anthropic-ai/sdk";
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const LIMITS = { month: 60, user: 40, ip: 80, everyone: 500 };
// What one question may send to Claude (keeps each call small and cheap).
const MAX_CANDIDATES_JSON = 60_000;

async function ipHash(req: Request): Promise<string | null> {
  const ip = (req.headers.get("cf-connecting-ip") ?? req.headers.get("x-forwarded-for")?.split(",")[0] ?? "").trim();
  if (!ip) return null;
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("speedwatch:" + ip));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

const SYSTEM = `You help drivers in the CurveCrew app pick roads near them to drive for fun.
You get the driver's request and a list of candidate roads with CurveCrew's 1-5 ratings
(twisty, flow, views, traffic, pedestrians, cyclists, remote), notes, cautions, distance
from the driver, and live conditions where checked ("Go", "Go with care", "Wait").

A road may say where its ratings are from. If it doesn't, CurveCrew rated it by hand. "Estimated from map data" means a computer rated it
from its shape and surroundings: say "looks" or "should", never claim to know the road, its traffic,
its people or its cell service, and pass on any caution about its surface or a gate.

Rules:
- Pick 3 to 6 roads, only from the candidates, by their exact id. Best fit first.
- Weigh live conditions: move "Wait" roads down or leave them out and say why.
- If they want to drive at night, never pick a road whose night note says the gates close.
- "Fast" means flowing roads with long sight lines and few stops, not speed. Never
  encourage speeding, racing, or timing runs on public roads. Don't mention speeds.
- Be specific and plain: what makes each road fit (corners, views, traffic, people),
  and one honest caution when it matters (deer at night, cyclists on weekend mornings).
- reply: 1-3 short sentences addressed to the driver. No headings, no lists, no emoji,
  no filler like "Great question". US units only.
- why: one sentence per road, under 25 words.`;

const SCHEMA = {
  type: "object",
  properties: {
    reply: { type: "string" },
    picks: {
      type: "array",
      items: {
        type: "object",
        properties: { id: { type: "string" }, why: { type: "string" } },
        required: ["id", "why"],
        additionalProperties: false,
      },
    },
  },
  required: ["reply", "picks"],
  additionalProperties: false,
};

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { message: "POST only" });
  const url = Deno.env.get("SUPABASE_URL")!;
  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  const { data: who, error: whoErr } = await admin.auth.getUser(token);
  if (whoErr || !who?.user) return json(401, { message: "not signed in" });
  const userId = who.user.id;

  const key = Deno.env.get("ANTHROPIC_API_KEY");
  if (!key) return json(501, { message: "road finder not set up" });

  let body: { question?: string; history?: { role: string; text: string }[]; local_time?: string;
    dark_now?: boolean; candidates?: { id: string }[] };
  try { body = await req.json(); } catch { return json(400, { message: "bad JSON" }); }
  const question = (body.question ?? "").slice(0, 500).trim();
  const candidates = (body.candidates ?? []).slice(0, 25);
  if (!question || candidates.length === 0) return json(400, { message: "need a question and candidates" });
  const candidatesJSON = JSON.stringify(candidates);
  if (candidatesJSON.length > MAX_CANDIDATES_JSON) return json(413, { message: "too many road details" });
  const ids = new Set(candidates.map((c) => String(c.id)));

  const { data: slot, error: slotErr } = await admin.rpc("reserve_road_ai", {
    p_user: userId, p_ip_hash: await ipHash(req), p_month_limit: LIMITS.month,
    p_user_limit: LIMITS.user, p_ip_limit: LIMITS.ip, p_global_limit: LIMITS.everyone,
  });
  if (slotErr || !slot) {
    console.error("road-finder: reserve_road_ai failed (is migration 0016 in?)", slotErr);
    return json(503, { message: "road finder isn't available right now" });
  }
  if (!slot.ok) {
    const why: Record<string, [number, string]> = {
      premium: [402, "Premium needed"],
      month: [429, "monthly limit reached"],
      handle: [403, "pick a handle first"],
      account: [429, "daily limit reached"],
      network: [429, "daily limit reached on this network"],
      everyone: [429, "road finder is resting for today"],
    };
    const [status, message] = why[slot.reason] ?? [429, "try again later"];
    return json(status, { message, reason: slot.reason });
  }
  const finish = (ok: boolean) => admin.from("ai_usage").update({ ok }).eq("id", slot.id);

  const history = (body.history ?? []).slice(-6).map((h) => `${h.role === "user" ? "Driver" : "You"}: ${String(h.text).slice(0, 600)}`);
  const content = [
    `Local time: ${body.local_time ?? "unknown"}. ${body.dark_now ? "It is dark now." : "It is daylight now."}`,
    history.length ? `Earlier in this conversation:\n${history.join("\n")}` : "",
    `Candidate roads (JSON):\n${candidatesJSON}`,
    `Driver's request: ${question}`,
  ].filter(Boolean).join("\n\n");

  const client = new Anthropic({ apiKey: key });
  try {
    // deno-lint-ignore no-explicit-any
    const params: any = {
      model: "claude-opus-5-5",
      max_tokens: 2000,
      system: SYSTEM,
      messages: [{ role: "user", content }],
      output_config: { effort: "low", format: { type: "json_schema", schema: SCHEMA } },
      betas: ["server-side-fallback-2026-07-01"],
      fallbacks: "default",
    };
    const msg = await client.beta.messages.create(params);
    if (msg.stop_reason === "refusal") { await finish(false); return json(502, { message: "declined" }); }
    // deno-lint-ignore no-explicit-any
    const text = (msg.content as any[]).filter((b) => b.type === "text").map((b) => b.text).join("");
    const out = JSON.parse(text) as { reply: string; picks: { id: string; why: string }[] };
    out.picks = (out.picks ?? []).filter((p) => ids.has(p.id)).slice(0, 6);
    await finish(true);
    return json(200, out);
  } catch (e) {
    await finish(false);
    if (e instanceof Anthropic.RateLimitError) return json(429, { message: "busy, try again" });
    if (e instanceof Anthropic.APIError) return json(502, { message: `model error ${e.status}` });
    return json(502, { message: "could not read the answer" });
  }
});
