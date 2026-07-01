// Edge Function: flutterwave-webhook
// Session: S007 (payments-flutterwave)
//
// ---------------------------------------------------------------------------
// FIELD NAMES UNVERIFIED AGAINST LIVE SANDBOX — confirm data.status,
// data.tx_ref, data.flw_ref, data.id, data.amount, data.currency against
// a real Flutterwave sandbox webhook event before go-live. See the S007
// watch-outs. (Earlier draft of this comment cited "ADR-017" — zuka-reviewer
// found that number is already ratified for an unrelated decision, the DRL
// Activation Contract. No new ADR was written for this field-verification
// gap this session; citation removed rather than ship a false reference.)
// ---------------------------------------------------------------------------
// This session had no Flutterwave sandbox API credentials available in the
// build environment (no .env, no linked Supabase project secrets). Per the
// founder's explicit direction, this handler is built against Flutterwave's
// *documented* v3 payload shape (see verify.ts), NOT a captured live event.
// The defense-in-depth GET /v3/transactions/{id}/verify call below is a real
// second layer — if the webhook's field names are wrong, this handler either
// fails to parse (safe: no state change, logged) or the verify call itself
// exposes the mismatch, rather than silently issuing a ticket on bad data.
//
// Capability: receives Flutterwave's payment notification, validates it two
// ways (signature + independent server-to-server verify call), and — only on
// both passing — calls confirm_ticket_payment (SECURITY DEFINER RPC) to
// transition the ticket PAYMENT_PENDING → ISSUED or → FAILED.
// Authority: Vol 14 Ch10 Rule 2 (payment verified before ticket issued);
//            SOUL.md §7 (webhook secret is a credential — env only, never repo).
//
// API version: pinned to Flutterwave v3 (see S007 zuka-researcher report —
// Flutterwave runs both v3 and v4 concurrently with different webhook
// mechanisms; v3 chosen for stability/Uganda track record). v3 signature
// header is `verif-hash`, a static secret-hash string compare (NOT HMAC).
//
// Idempotency: Flutterwave retries failed webhook deliveries up to 3x at
// 30-minute intervals and may deliver the same event more than once.
// confirm_ticket_payment is idempotent on tx_ref — a second delivery for an
// already-ISSUED or already-FAILED ticket is a no-op there, not here.
//
// verify_jwt = false for this function (supabase/config.toml) — Flutterwave
// carries no Supabase JWT. Authentication is entirely the verif-hash check
// below plus the server-to-server verify call.
//
// zuka-security fixes applied (S007 review pass):
//   - Never log the raw webhook body (it carries customer email/phone/name —
//     DPPA 2019). Log only event type / tx_ref / correlators.
//   - A charge.completed event that fails to parse is NOT the same as an
//     event type we intentionally ignore. The former now returns 5xx (so
//     Flutterwave retries and an alert fires); only genuinely-ignored event
//     types get a 200 ack.
//   - The RPC call is fed the server-to-server VERIFIED values
//     (verifiedData.*), not the webhook body's parsed values — the verify
//     call is the actual source of truth; the equality check above only
//     proves they agreed at that moment, it isn't a reason to prefer the
//     untrusted one.

import { createClient } from "jsr:@supabase/supabase-js@2";
import { parseChargeCompletedPayload, verifySignature } from "./verify.ts";

const FLW_SECRET_HASH = Deno.env.get("FLW_SECRET_HASH");
const FLW_SECRET_KEY = Deno.env.get("FLW_SECRET_KEY");
const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("method not allowed", { status: 405 });
  }
  if (!FLW_SECRET_HASH || !FLW_SECRET_KEY) {
    console.error("FLW_SECRET_HASH or FLW_SECRET_KEY not configured");
    return new Response("server misconfigured", { status: 500 });
  }

  // Raw body FIRST — signature is checked against the exact bytes Flutterwave
  // sent, before any JSON parsing (parsing failure elsewhere must never bypass
  // this check).
  const rawBody = await req.text();
  const headerHash = req.headers.get("verif-hash");

  if (!verifySignature(headerHash, FLW_SECRET_HASH)) {
    console.warn("flutterwave-webhook: signature mismatch — request rejected, no state change");
    return new Response("invalid signature", { status: 401 });
  }

  let json: unknown;
  try {
    json = JSON.parse(rawBody);
  } catch {
    console.error("flutterwave-webhook: signature valid but body is not valid JSON");
    return new Response("invalid body", { status: 400 });
  }

  const eventType =
    typeof json === "object" && json !== null && "event" in json
      ? String((json as Record<string, unknown>).event)
      : "unknown";

  const parsed = parseChargeCompletedPayload(json);
  if (!parsed) {
    if (eventType === "charge.completed") {
      // We recognise the event type but the documented field shape didn't
      // match — per the FIELD NAMES UNVERIFIED flag above, this is exactly
      // the failure mode that must surface loudly, not be silently ACKed.
      // 5xx so Flutterwave retries and this is not a permanently-dropped
      // payment. Never log the raw body (customer PII) — event type + a
      // structural note only.
      console.error(
        "flutterwave-webhook: charge.completed payload did not match the expected field shape — needs live-sandbox verification",
      );
      return new Response("unparseable charge.completed event", { status: 500 });
    }
    // A genuinely different event type (e.g. transfer.completed) — safe to ack.
    console.log(`flutterwave-webhook: ignoring event type=${eventType}`);
    return new Response("unhandled event", { status: 200 });
  }

  // Defense-in-depth: independently re-verify with Flutterwave server-to-server
  // rather than trusting the webhook body alone (S007 zuka-researcher finding).
  const verifyRes = await fetch(
    `https://api.flutterwave.com/v3/transactions/${encodeURIComponent(parsed.flwTxId)}/verify`,
    { headers: { Authorization: `Bearer ${FLW_SECRET_KEY}` } },
  );
  if (!verifyRes.ok) {
    console.error(`flutterwave-webhook: verify call failed with status=${verifyRes.status} tx_ref=${parsed.txRef}`);
    return new Response("verify failed", { status: 502 });
  }
  const verifyJson = await verifyRes.json();
  const verifiedData = verifyJson?.data;
  if (
    !verifiedData ||
    verifiedData.tx_ref !== parsed.txRef ||
    verifiedData.status !== parsed.status ||
    verifiedData.amount !== parsed.amountUgx ||
    verifiedData.currency !== parsed.currency
  ) {
    console.error(
      `flutterwave-webhook: verify response does not match webhook body for tx_ref=${parsed.txRef} — possible spoofed webhook`,
    );
    return new Response("verification mismatch", { status: 409 });
  }

  const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);
  const { data, error } = await supabase.rpc("confirm_ticket_payment", {
    p_tx_ref: verifiedData.tx_ref,
    p_flw_tx_id: parsed.flwTxId,
    p_status: verifiedData.status === "successful" ? "successful" : "failed",
    p_amount_ugx: verifiedData.amount,
    p_currency: verifiedData.currency,
  });

  if (error) {
    console.error(`flutterwave-webhook: confirm_ticket_payment failed for tx_ref=${parsed.txRef}`, error.message);
    return new Response("confirm failed", { status: 500 });
  }

  const result = Array.isArray(data) ? data[0] : data;
  if (result?.status === "MISMATCH") {
    // confirm_ticket_payment detected an amount/currency mismatch against the
    // ticket's server-derived price. The PaymentIntentFailed event is
    // committed; the ticket is deliberately left PAYMENT_PENDING for human
    // review (ADR-014 — money may already be collected, a human decides, not
    // an automated transition). Alert loudly.
    console.error(`flutterwave-webhook: ALERT — amount/currency mismatch for tx_ref=${parsed.txRef}, held for human review`);
    return new Response("integrity mismatch — held for review", { status: 409 });
  }

  console.log(`flutterwave-webhook: tx_ref=${parsed.txRef} → status=${result?.status}`);
  return new Response("ok", { status: 200 });
});
