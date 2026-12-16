// SpeedWatch crash SOS: texts the user's emergency contact through Twilio.
// Deploy: Supabase dashboard > Edge Functions > Deploy a new function > "sos",
// paste this file. Then add secrets (Edge Functions > Secrets):
//   TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, TWILIO_FROM (your Twilio number, +1...)
// Until the secrets exist it answers 501 and the app falls back to a one-tap
// Messages button. Each account can send at most 3 SOS texts an hour.
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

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
  const digits = (body.to ?? "").replace(/[^0-9+]/g, "");
  const to = digits.startsWith("+") ? digits : digits.length === 10 ? `+1${digits}` : `+${digits}`;
  const message = (body.message ?? "").slice(0, 600);
  if (to.replace(/\D/g, "").length < 10 || !message) return json(400, { message: "need a phone number and a message" });

  const since = new Date(Date.now() - 3600_000).toISOString();
  const { count } = await admin.from("sos_log").select("id", { count: "exact", head: true })
    .eq("user_id", userId).gte("created_at", since);
  if ((count ?? 0) >= 3) return json(429, { message: "SOS limit reached (3 an hour)" });

  const sid = Deno.env.get("TWILIO_ACCOUNT_SID");
  const auth = Deno.env.get("TWILIO_AUTH_TOKEN");
  const from = Deno.env.get("TWILIO_FROM");
  if (!sid || !auth || !from) {
    await admin.from("sos_log").insert({ user_id: userId, delivered: false, detail: "twilio not configured" });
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
  await admin.from("sos_log").insert({ user_id: userId, delivered: ok, detail: ok ? null : (await r.text()).slice(0, 300) });
  return ok ? json(200, { sent: true }) : json(502, { message: "text provider refused" });
});
