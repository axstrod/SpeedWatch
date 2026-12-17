// SpeedWatch road finder: picks Bay Area roads for what a driver describes.
// The app sends the question plus up to 20 candidate roads (its own ratings,
// measured shape, distance, and live NWS/Caltrans conditions). Claude chooses
// and explains; it can only pick from the candidates it was sent.
//
// Deploy: Supabase dashboard > Edge Functions > Deploy a new function >
// "road-finder", paste this file. Then Edge Functions > Secrets: add
//   ANTHROPIC_API_KEY  (from console.anthropic.com > API keys)
// Optional: run migration 0009_road_ai.sql for the 40-a-day limit per account.
// Until the secret exists it answers 501 and the app answers on the phone.
import Anthropic from "npm:@anthropic-ai/sdk";
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const DAILY_LIMIT = 40;

const SYSTEM = `You help drivers in the SpeedWatch app pick Bay Area roads to drive for fun.
You get the driver's request and a list of candidate roads with SpeedWatch's 1-5 ratings
(twisty, flow, views, traffic, pedestrians, cyclists, remote), notes, cautions, distance
from the driver, and live conditions where checked ("Go", "Go with care", "Wait").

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

  // Per-account daily limit (skipped if the 0009 table isn't there yet).
  const since = new Date(Date.now() - 86_400_000).toISOString();
  const { count, error: countErr } = await admin.from("road_ai_log").select("id", { count: "exact", head: true })
    .eq("user_id", userId).gte("created_at", since);
  if (!countErr && (count ?? 0) >= DAILY_LIMIT) return json(429, { message: "daily limit reached" });

  let body: { question?: string; history?: { role: string; text: string }[]; local_time?: string;
    dark_now?: boolean; candidates?: { id: string }[] };
  try { body = await req.json(); } catch { return json(400, { message: "bad JSON" }); }
  const question = (body.question ?? "").slice(0, 500).trim();
  const candidates = (body.candidates ?? []).slice(0, 25);
  if (!question || candidates.length === 0) return json(400, { message: "need a question and candidates" });
  const ids = new Set(candidates.map((c) => c.id));

  const history = (body.history ?? []).slice(-6).map((h) => `${h.role === "user" ? "Driver" : "You"}: ${String(h.text).slice(0, 600)}`);
  const content = [
    `Local time: ${body.local_time ?? "unknown"}. ${body.dark_now ? "It is dark now." : "It is daylight now."}`,
    history.length ? `Earlier in this conversation:\n${history.join("\n")}` : "",
    `Candidate roads (JSON):\n${JSON.stringify(candidates)}`,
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
    if (msg.stop_reason === "refusal") return json(502, { message: "declined" });
    // deno-lint-ignore no-explicit-any
    const text = (msg.content as any[]).filter((b) => b.type === "text").map((b) => b.text).join("");
    const out = JSON.parse(text) as { reply: string; picks: { id: string; why: string }[] };
    out.picks = (out.picks ?? []).filter((p) => ids.has(p.id)).slice(0, 6);
    await admin.from("road_ai_log").insert({ user_id: userId });
    return json(200, out);
  } catch (e) {
    if (e instanceof Anthropic.RateLimitError) return json(429, { message: "busy, try again" });
    if (e instanceof Anthropic.APIError) return json(502, { message: `model error ${e.status}` });
    return json(502, { message: "could not read the answer" });
  }
});
