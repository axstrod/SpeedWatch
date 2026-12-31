// npx deno test supabase/tests/photo_check_test.ts
import { decide } from "../functions/photo-check/rules.ts";
const want = (name: string, got: string, expected: string) => Deno.test(name, () => { if (got !== expected) throw new Error(`${got}, wanted ${expected}`); });
const j = (category: string, sure: unknown = true) => JSON.stringify({ category, sure, reason: "x" });
want("fine", decide("end_turn", j("none")).verdict, "allow");
want("fine but unsure", decide("end_turn", j("none", false)).verdict, "review");
want("sure must be true, not truthy", decide("end_turn", j("none", "yes")).verdict, "review");
want("nudity", decide("end_turn", j("sexual")).verdict, "block");
want("maybe nudity", decide("end_turn", j("sexual", false)).verdict, "review");
want("minor, even when unsure", decide("end_turn", j("minor_sexual", false)).verdict, "illegal");
want("takeover goes to a person", decide("end_turn", j("illegal_driving")).verdict, "review");
want("refusal", decide("refusal", "").verdict, "review");
want("cut off", decide("max_tokens", j("none")).verdict, "review");
want("not JSON", decide("end_turn", "ok!").verdict, "review");
want("null", decide("end_turn", "null").verdict, "review");
want("made-up category", decide("end_turn", j("approved")).verdict, "review");
