// CurveCrew Premium: records purchases the server has checked itself.
//
// Two callers:
//   * the app, signed in, with {"transactions": ["<signed transaction>", ...]}
//     from StoreKit. Each one that Apple really signed for this app is stored
//     against the account. Answers {"premium": true|false}.
//   * Apple (App Store Server Notifications V2) with {"signedPayload": "..."}
//     when a subscription renews, lapses or is refunded.
// Nobody is trusted by what they say: everything stored comes out of data
// signed with Apple's certificate chain, checked below.
//
// Deploy: Supabase dashboard > Edge Functions > Deploy a new function >
// "premium", paste this file, then turn OFF "Verify JWT" for it (Apple can't
// send a Supabase login; the app's login is checked in here). No secrets to
// add. Needs migration 0016_premium.sql.
import "npm:reflect-metadata@0.2.2";
import * as x509 from "npm:@peculiar/x509@1.12.3";
import { createClient } from "jsr:@supabase/supabase-js@2";

const BUNDLE_ID = "com.axstrod.CurveCrew";
const PRODUCTS = ["weekly", "monthly", "annual", "lifetime"].map((p) => `${BUNDLE_ID}.premium.${p}`);
// Sandbox is TestFlight and App Review. Only testers on our own team's list can make those.
const ENVIRONMENTS = ["Production", "Sandbox"];
// SHA-256 of "Apple Root CA - G3", from apple.com/certificateauthority.
const APPLE_ROOT = "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179";
// Apple's markers for "signs App Store receipts" and its intermediate.
const LEAF_OID = "1.2.840.113635.100.6.11.1";
const INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const unb64url = (s: string) =>
  Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");

/** The contents of an Apple-signed JWS, or an error if anything about it is off. */
// deno-lint-ignore no-explicit-any
export async function verifyApple(jws: string, root = APPLE_ROOT): Promise<any> {
  const parts = jws.split(".");
  if (parts.length !== 3) throw new Error("not a JWS");
  const text = (p: string) => new TextDecoder().decode(unb64url(p));
  const header = JSON.parse(text(parts[0]));
  if (header.alg !== "ES256" || !Array.isArray(header.x5c) || header.x5c.length !== 3) throw new Error("bad header");
  const [leaf, mid, top] = (header.x5c as string[]).map((c) => new x509.X509Certificate(c));
  if (hex(await crypto.subtle.digest("SHA-256", top.rawData)) !== root) throw new Error("not Apple's root");
  if (!leaf.getExtension(LEAF_OID) || !mid.getExtension(INTERMEDIATE_OID)) throw new Error("wrong kind of certificate");
  const payload = JSON.parse(text(parts[1]));
  // Certificates must have been valid when Apple signed this, which can be long ago.
  const date = new Date(payload.signedDate);
  if (isNaN(date.getTime()) || date.getTime() > Date.now() + 5 * 60_000) throw new Error("bad date");
  if (!(await leaf.verify({ publicKey: await mid.publicKey.export(), date }))) throw new Error("leaf not signed by intermediate");
  if (!(await mid.verify({ publicKey: await top.publicKey.export(), date }))) throw new Error("intermediate not signed by root");
  const key = await leaf.publicKey.export({ name: "ECDSA", namedCurve: "P-256" }, ["verify"]);
  const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, unb64url(parts[2]),
    new TextEncoder().encode(`${parts[0]}.${parts[1]}`));
  if (!ok) throw new Error("bad signature");
  return payload;
}

// deno-lint-ignore no-explicit-any
export function purchaseRow(t: any, user: string | null, renewal?: any) {
  if (t.bundleId !== BUNDLE_ID) throw new Error("another app's purchase");
  if (!PRODUCTS.includes(t.productId)) throw new Error("unknown product");
  if (!ENVIRONMENTS.includes(t.environment)) throw new Error("unknown environment");
  const lifetime = t.productId.endsWith(".lifetime");
  if (!lifetime && !t.expiresDate) throw new Error("subscription without an end date");
  // A failed renewal keeps Premium until Apple's grace period ends.
  const grace = Number(renewal?.gracePeriodExpiresDate ?? 0);
  const inGrace = !lifetime && grace > t.expiresDate;
  return {
    p_original_id: String(t.originalTransactionId), p_user: user, p_product: t.productId,
    p_expires: lifetime ? null : new Date(inGrace ? grace : t.expiresDate).toISOString(),
    p_status: t.revocationDate ? "revoked" : inGrace ? "grace" : "active",
    p_environment: t.environment, p_signed_at: new Date(t.signedDate).toISOString(),
  };
}

export async function handle(req: Request): Promise<Response> {
  if (req.method !== "POST") return json(405, { message: "POST only" });
  const raw = await req.text();
  if (raw.length > 200_000) return json(413, { message: "too big" });
  let body: { transactions?: unknown; signedPayload?: unknown };
  try { body = JSON.parse(raw); } catch { return json(400, { message: "bad JSON" }); }
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  // ---- Apple telling us something changed
  if (typeof body?.signedPayload === "string") {
    let row;
    try {
      const note = await verifyApple(body.signedPayload);
      if (!note.data?.signedTransactionInfo) return json(200, { ok: true });   // test pings, summaries
      const t = await verifyApple(note.data.signedTransactionInfo);
      if (!PRODUCTS.includes(t.productId)) return json(200, { ok: true });
      const renewal = note.data.signedRenewalInfo ? await verifyApple(note.data.signedRenewalInfo) : undefined;
      row = purchaseRow(t, null, renewal);
    } catch (e) {
      console.error("premium: refused a notification:", (e as Error).message);
      return json(400, { message: "not accepted" });
    }
    const { error } = await admin.rpc("apply_purchase", row);
    if (error) { console.error("premium: apply_purchase failed", error); return json(503, { message: "try again" }); }   // Apple retries
    return json(200, { ok: true });
  }

  // ---- the app showing us its purchases
  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  const { data: who, error: whoErr } = await admin.auth.getUser(token);
  if (whoErr || !who?.user) return json(401, { message: "not signed in" });
  const list = Array.isArray(body?.transactions) ? body.transactions.slice(0, 5) : [];
  for (const jws of list) {
    let row;
    try { row = purchaseRow(await verifyApple(String(jws)), who.user.id); } catch (e) {
      console.error("premium: refused a purchase:", (e as Error).message);
      continue;
    }
    const { error } = await admin.rpc("apply_purchase", row);
    if (error) { console.error("premium: apply_purchase failed (is migration 0016 in?)", error); return json(503, { message: "try again" }); }
  }
  const { data: active, error } = await admin.rpc("premium_purchase", { p_user: who.user.id });
  if (error) return json(503, { message: "try again" });
  return json(200, { premium: !!active });
}

if (import.meta.main) Deno.serve(handle);
