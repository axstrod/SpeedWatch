// SpeedWatch crash SOS: texts the user's emergency contact through Twilio.
// Deploy: Supabase dashboard > Edge Functions > Deploy a new function > "sos",
// paste this file. Then add secrets (Edge Functions > Secrets):
//   TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, TWILIO_FROM (your Twilio number, +1...)
// Until the secrets exist it answers 501 and the app falls back to a one-tap
// Messages button.
//
// Limits (so a free account can't use this as a "text anyone" service on your
// Twilio bill): US/Canada numbers only; the text must be a SpeedWatch crash
// alert; 3 an hour and 6 a day per account; 3 a day to the same number;
// 10 a day per network; 200 a day for everyone together. Needs migration
// 0012_launch_hardening.sql (adds the network columns to sos_log).
// Also set Twilio > Messaging > Settings > Geo permissions to United States
// and Canada only.
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

async function sha(text: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("speedwatch:" + text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { message: "POST only" });
  const url = Deno.env.get("SUPABASE_URL")!;
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const admin = createClient(url, service);

  // Who is asking (the app sends the user's access token).
  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  const { data: who, error: whoErr } = await admin.auth.getUser(token);
  if (whoErr || !who?.user) return json(401, { message: "not signed in" });
  const userId = who.user.id;

  let body: { to?: string; message?: string };
  try { body = await req.json(); } catch { return json(400, { message: "bad JSON" }); }
  const digits = (body.to ?? "").replace(/[^0-9]/g, "");
  const national = digits.length === 11 && digits.startsWith("1") ? digits.slice(1) : digits;
  const to = `+1${national}`;
  const message = (body.message ?? "").slice(0, 600);
  if (!/^[2-9][0-9]{9}$/.test(national) || !message) {
    return json(400, { message: "need a US or Canada phone number and a message" });
  }
  // The app always sends its own crash alert; anything else isn't an SOS.
  // Both names: builds from before the rename still say SpeedWatch.
  if (!/^(CurveCrew|SpeedWatch) crash alert:/.test(message)) return json(400, { message: "not a crash alert" });

  const ipRaw = (req.headers.get("cf-connecting-ip") ?? req.headers.get("x-forwarded-for")?.split(",")[0] ?? "").trim();
  const ipHash = ipRaw ? await sha(ipRaw) : null;
  const toHash = await sha(to);
  // deno-lint-ignore no-explicit-any
  const count = async (since: number, filter: (q: any) => any) => {
    // deno-lint-ignore no-explicit-any
    const q: any = admin.from("sos_log").select("id", { count: "exact", head: true })
      .gte("created_at", new Date(Date.now() - since).toISOString());
    const { count: n, error } = await filter(q);
    if (error) throw error;
    return n ?? 0;
  };
  const HOUR = 3600_000, DAY = 86_400_000;
  try {
    if (await count(HOUR, (q) => q.eq("user_id", userId)) >= 3) return json(429, { message: "SOS limit reached (3 an hour)" });
    if (await count(DAY, (q) => q.eq("user_id", userId)) >= 6) return json(429, { message: "SOS limit reached for today" });
    if (await count(DAY, (q) => q.eq("to_hash", toHash)) >= 3) return json(429, { message: "That number already got 3 alerts today" });
    if (ipHash && await count(DAY, (q) => q.eq("ip_hash", ipHash)) >= 10) return json(429, { message: "SOS limit reached on this network" });
    if (await count(DAY, (q) => q) >= 200) return json(503, { message: "SOS texting is paused for today" });
  } catch (e) {
    console.error("sos: limit check failed (is migration 0012 in?)", e);
    return json(503, { message: "SOS texting isn't available right now" });
  }
  const log = (delivered: boolean, detail: string | null) =>
    admin.from("sos_log").insert({ user_id: userId, delivered, detail, ip_hash: ipHash, to_hash: toHash });

  const sid = Deno.env.get("TWILIO_ACCOUNT_SID");
  const auth = Deno.env.get("TWILIO_AUTH_TOKEN");
  const from = Deno.env.get("TWILIO_FROM");
  if (!sid || !auth || !from) {
    await log(false, "twilio not configured");
    return json(501, { message: "texting not set up" });
  }
  const r = await fetch(`https://api.twilio.com/2010-04-01/Accounts/${sid}/Messages.json`, {
    method: "POST",
    headers: {
      Authorization: "Basic " + btoa(`${sid}:${auth}`),
      "Content-Type": "application/x-www-form-urlencoded",
    },
    body: new URLSearchParams({ To: to, From: from, Body: message }),
  });
  const ok = r.ok;
  await log(ok, ok ? null : (await r.text()).slice(0, 300));
  return ok ? json(200, { sent: true }) : json(502, { message: "text provider refused" });
});
