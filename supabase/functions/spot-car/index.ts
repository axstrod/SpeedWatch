// SpeedWatch car spotting: names the car in a photo with Claude.
// Deploy: Supabase dashboard > Edge Functions > Deploy a new function >
// "spot-car", paste this file. Then add one secret (Edge Functions > Secrets):
//   ANTHROPIC_API_KEY   (from console.anthropic.com > API keys)
// Until the secret exists it answers 501 and the app falls back to the
// phone's own guess (body style only) plus typing the make and model.
// The photo is sent as the app already prepared it: resized, metadata
// stripped, plates the phone could read blurred. Nothing is stored here
// except a row in ai_usage (who, a hash of the network, when, ok) for the
// limits. Needs migration 0011_abuse_limits.sql. In any 24 hours: 40 lookups
// per account, 80 per network, 500 for everyone together (the real cap on the
// Anthropic bill). The slot is reserved BEFORE Claude is called, in one locked
// step, so requests sent at the same moment can't all slip under the cap.
// Accounts need a handle first, which is itself limited per network.
import Anthropic from "npm:@anthropic-ai/sdk";
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const LIMITS = { user: 40, ip: 80, everyone: 500 };

async function ipHash(req: Request): Promise<string | null> {
  const ip = (req.headers.get("cf-connecting-ip") ?? req.headers.get("x-forwarded-for")?.split(",")[0] ?? "").trim();
  if (!ip) return null;
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("speedwatch:" + ip));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}
const RARITIES = ["common", "uncommon", "rare", "epic", "legendary"] as const;

const schema = {
  type: "object",
  additionalProperties: false,
  required: ["is_vehicle", "make", "model", "trim", "years", "body", "confidence", "rarity", "why_rare", "tells"],
  properties: {
    is_vehicle: { type: "boolean", description: "false if there is no car, truck or motorcycle clearly in the photo" },
    make: { type: "string" },
    model: { type: "string" },
    trim: { type: "string", description: "trim or variant if visible (e.g. Type R, GT3 RS), else empty" },
    years: { type: "string", description: "model-year range of this generation, e.g. 2017-2021" },
    body: { type: "string", description: "coupe, sedan, hatchback, wagon, convertible, SUV, truck, van, motorcycle" },
    confidence: { type: "number", description: "0 to 1" },
    rarity: { type: "string", enum: [...RARITIES], description: "how rare it is to see on Bay Area roads" },
    why_rare: { type: "string", description: "one short sentence a car person would say about it" },
    tells: { type: "string", description: "the visual details that identify it, short" },
  },
};

const prompt = `You identify cars for car enthusiasts from a phone photo taken on the street or at a meet.
Name the main vehicle in the photo: make, model, trim if you can see badges or tells, and the generation's model years.
Be honest about uncertainty: if you can only tell the body style, say so with low confidence and your best guess.
Rarity is how often you'd see one on Bay Area roads: common (Camry, Model 3), uncommon (Miata, WRX), rare (NSX, E30 M3),
epic (Carrera GT, F40-era classics), legendary (one-offs, hypercars). Modified cars keep the base car's rarity unless
the build itself is famous. Ignore people and license plates; never read out or repeat a plate.`;

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { message: "POST only" });
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  const { data: who, error: whoErr } = await admin.auth.getUser(token);
  if (whoErr || !who?.user) return json(401, { message: "not signed in" });
  const userId = who.user.id;

  let body: { image?: string };
  try { body = await req.json(); } catch { return json(400, { message: "bad JSON" }); }
  const image = body.image ?? "";
  if (image.length < 1000 || image.length > 4_000_000) return json(400, { message: "need a JPEG photo under 3 MB" });

  const key = Deno.env.get("ANTHROPIC_API_KEY");
  if (!key) return json(501, { message: "car lookup not set up" });

  const { data: slot, error: slotErr } = await admin.rpc("reserve_ai", {
    p_kind: "spot", p_user: userId, p_ip_hash: await ipHash(req),
    p_user_limit: LIMITS.user, p_ip_limit: LIMITS.ip, p_global_limit: LIMITS.everyone,
  });
  if (slotErr || !slot) {
    console.error("spot-car: reserve_ai failed (is migration 0011 in?)", slotErr);
    return json(503, { message: "Car lookup isn't available right now." });
  }
  if (!slot.ok) {
    const why: Record<string, [number, string]> = {
      handle: [403, "Pick a handle first, then try again."],
      account: [429, `That's ${LIMITS.user} lookups today. Try again tomorrow.`],
      network: [429, "Lots of lookups from this network today. Try again tomorrow."],
      everyone: [503, "Car lookup is resting for today. Type the make and model instead."],
    };
    const [status, message] = why[slot.reason] ?? [429, "Try again later."];
    return json(status, { message, reason: slot.reason });
  }
  const finish = (ok: boolean) => admin.from("ai_usage").update({ ok }).eq("id", slot.id);

  const client = new Anthropic({ apiKey: key });
  const request = {
    model: "claude-opus-5-5",
    max_tokens: 4000,
    output_config: { effort: "low", format: { type: "json_schema", schema } },
    system: prompt,
    messages: [{
      role: "user",
      content: [
        { type: "image", source: { type: "base64", media_type: "image/jpeg", data: image } },
        { type: "text", text: "What car is this?" },
      ],
    }],
  };
  try {
    // deno-lint-ignore no-explicit-any
    let msg: any;
    try {
      // Server-side fallback: if the model declines, another model answers in the same call.
      msg = await client.beta.messages.create(
        // deno-lint-ignore no-explicit-any
        { ...request, betas: ["server-side-fallback-2026-07-01"], fallbacks: "default" } as any,
      );
    } catch (e) {
      if (!(e instanceof Anthropic.BadRequestError)) throw e;
      console.error("spot-car: fallback request refused, retrying plain", e.message);
      // deno-lint-ignore no-explicit-any
      msg = await client.messages.create(request as any);
    }
    if (msg.stop_reason === "refusal") {
      await finish(false);
      return json(422, { message: "Couldn't name this one." });
    }
    // deno-lint-ignore no-explicit-any
    const text = (msg.content as any[]).filter((b) => b.type === "text").map((b) => b.text).join("");
    const out = JSON.parse(text);
    if (!RARITIES.includes(out.rarity)) out.rarity = "common";
    out.confidence = Math.max(0, Math.min(1, Number(out.confidence) || 0));
    await finish(true);
    return json(200, out);
  } catch (e) {
    console.error("spot-car error", e);
    await finish(false);
    if (e instanceof Anthropic.AuthenticationError) return json(502, { message: "Car lookup key was refused. Check ANTHROPIC_API_KEY.", status: 401 });
    if (e instanceof Anthropic.RateLimitError) return json(503, { message: "Busy right now. Try again in a minute.", status: 429 });
    // deno-lint-ignore no-explicit-any
    if (e instanceof Anthropic.APIError) return json(502, { message: "Car lookup service error.", status: e.status, detail: String((e as any).message ?? "").slice(0, 300) });
    return json(502, { message: "Couldn't read the answer.", detail: String(e).slice(0, 200) });
  }
});
