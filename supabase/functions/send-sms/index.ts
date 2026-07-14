// Edge Function: send-sms
// Session: S033 (refund-queued-buyer-sms-notification).
//
// ROLE: ZUKA's first async-notification consumer. Drains the `notify_sms` pgmq
// queue, resolves the buyer's MoMo number JUST-IN-TIME from the Flutterwave
// transaction, sends ONE coalesced refund-notice SMS via Africa's Talking, and
// advances the notification_dispatch state machine. It is a PURE downstream
// reader of the already-committed PaidTicketRefundQueued event — the money
// function, domain_events, ticket, and person are never touched (ADR-015).
//
// ── SECURITY POSTURE (zuka-security fold-ins, all HARD) ──────────────────────
// CALLER-AUTH (CRITICAL): verify_jwt = ON (config.toml). The pg_cron→Edge POST
//   presents the SERVICE_ROLE bearer; the Supabase gateway rejects any other
//   caller. Belt-and-suspenders: this handler additionally decodes the bearer
//   and asserts role === 'service_role' (verify_jwt alone would also admit a
//   plain authenticated user).
// UNTRUSTED INPUT: the pgmq message body carries ONLY a dispatch_id handle. The
//   handler re-fetches the ledger row + re-derives flw_transaction_id from the
//   money-fn-written domain_events row via sms_dispatch_claim BY ID, and sends
//   only when state = PENDING and event_type is on the one-value allowlist. It
//   NEVER trusts amount/phone/tx from the queue.
// ZERO PII IN LOGS/SENTRY (C1/C2): the resolved phone, the raw FLW verify body,
//   and the AT request/response body are NEVER logged, Sentry'd, or persisted.
//   Logs carry ONLY dispatch id / event type / state / numeric status code.
// SECRETS: AT_API_KEY / AT_USERNAME / AT_SENDER_ID + FLW_SECRET_KEY come from
//   Edge secrets ONLY — never the DB, never the repo (mirrors the Flutterwave
//   key boundary, SOUL.md §7).
//
// ── FIELD-NAME CAVEAT (inherited from flutterwave-webhook) ───────────────────
// The buyer phone is read as `data.customer.phone_number` on the v3
// /transactions/{id}/verify response. This field name is PLAUSIBLE but
// UNVERIFIED against a live Flutterwave sandbox transaction (same caveat as
// flutterwave-webhook/index.ts:5-11). Until confirmed, a missing/renamed field
// resolves to null → the dispatch goes NO_PHONE (the passive my_tickets surface
// covers it) rather than crashing or sending to a bad number. CI stubs this.

import { createClient } from "jsr:@supabase/supabase-js@2";
import { type Deps, processQueue, type QueueMessage } from "./pipeline.ts";
import type { ClaimResult } from "./pipeline.ts";
import { jwtRole } from "./auth.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const FLW_SECRET_KEY = Deno.env.get("FLW_SECRET_KEY");
const AT_API_KEY = Deno.env.get("AT_API_KEY");
const AT_USERNAME = Deno.env.get("AT_USERNAME");
const AT_SENDER_ID = Deno.env.get("AT_SENDER_ID") ?? "ZUKA";
const AT_API_URL = Deno.env.get("AT_API_URL") ??
  "https://api.africastalking.com/version1/messaging";

const BATCH_SIZE = 20; // messages read per invocation (queue drains over ticks)

// ── Real dependency wiring (network + DB) ────────────────────────────────────
function buildDeps(): Deps {
  const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);

  return {
    readQueue: async (qty) => {
      const { data, error } = await supabase.rpc("sms_queue_read", { p_qty: qty });
      if (error) throw new Error(`sms_queue_read failed: ${error.message}`);
      return (data ?? []) as QueueMessage[];
    },
    claim: async (dispatchId) => {
      const { data, error } = await supabase.rpc("sms_dispatch_claim", {
        p_dispatch_id: dispatchId,
      });
      if (error) throw new Error(`sms_dispatch_claim failed: ${error.message}`);
      const row = Array.isArray(data) ? data[0] : data;
      return (row ?? null) as ClaimResult | null;
    },
    markSent: async (dispatchId, atMessageId) => {
      const { error } = await supabase.rpc("sms_dispatch_mark_sent", {
        p_dispatch_id: dispatchId,
        p_at_message_id: atMessageId,
      });
      if (error) throw new Error(`sms_dispatch_mark_sent failed: ${error.message}`);
    },
    markNoPhone: async (dispatchId) => {
      const { error } = await supabase.rpc("sms_dispatch_mark_no_phone", {
        p_dispatch_id: dispatchId,
      });
      if (error) throw new Error(`sms_dispatch_mark_no_phone failed: ${error.message}`);
    },
    markFailed: async (dispatchId, statusCode) => {
      const { data, error } = await supabase.rpc("sms_dispatch_mark_failed", {
        p_dispatch_id: dispatchId,
        p_status_code: statusCode,
      });
      if (error) throw new Error(`sms_dispatch_mark_failed failed: ${error.message}`);
      return (data as string | null) ?? null;
    },
    deleteMsg: async (msgId) => {
      const { error } = await supabase.rpc("sms_queue_delete", { p_msg_id: msgId });
      if (error) throw new Error(`sms_queue_delete failed: ${error.message}`);
    },
    resolvePhone: async (flwTxId) => {
      if (!FLW_SECRET_KEY) throw new Error("FLW_SECRET_KEY not configured");
      // Reuse the flutterwave-webhook verify-by-reference pattern (index.ts:116-127).
      // SECURITY: the verify URL embeds flwTxId (a payment correlator). A network
      // THROW here yields a Deno error whose message embeds that URL — so the
      // fetch + its json() are wrapped and NO exception text is ever surfaced. On
      // any throw we log a GENERIC marker only (no URL, no tx id, no e.message)
      // and return null → the dispatch degrades to NO_PHONE. The !res.ok and
      // happy paths below stay scrubbed as before.
      let res: Response;
      try {
        res = await fetch(
          `https://api.flutterwave.com/v3/transactions/${encodeURIComponent(flwTxId)}/verify`,
          { headers: { Authorization: `Bearer ${FLW_SECRET_KEY}` } },
        );
      } catch {
        // Network/DNS/TLS throw — the message would carry the tx-id URL. Marker only.
        console.error("send-sms: FLW verify network error (unreachable) → NO_PHONE");
        return null;
      }
      if (!res.ok) {
        // Log ONLY the numeric status — never the tx id's response body.
        console.error(`send-sms: FLW verify failed status=${res.status}`);
        return null;
      }
      let json: unknown;
      try {
        json = await res.json();
      } catch {
        // Malformed body read can also carry request context — marker only.
        console.error("send-sms: FLW verify body unreadable → NO_PHONE");
        return null;
      }
      // Extract ONLY the phone; the rest of the verify body is discarded and
      // never logged/stored (PII-by-reference, CONCEPT §3).
      const phone =
        (json as { data?: { customer?: { phone_number?: unknown } } })?.data
          ?.customer?.phone_number;
      return typeof phone === "string" && phone.length > 0 ? phone : null;
    },
    sendSms: async (phone, message) => {
      if (!AT_API_KEY || !AT_USERNAME) throw new Error("AT credentials not configured");
      const form = new URLSearchParams();
      form.set("username", AT_USERNAME);
      form.set("to", phone);
      form.set("message", message);
      form.set("from", AT_SENDER_ID);
      const res = await fetch(AT_API_URL, {
        method: "POST",
        headers: {
          "Content-Type": "application/x-www-form-urlencoded",
          Accept: "application/json",
          apiKey: AT_API_KEY,
        },
        body: form.toString(),
      });
      if (!res.ok) {
        // Numeric status only — never the AT response body (may echo the number).
        return { ok: false, status: res.status };
      }
      const json = await res.json();
      const recipient = json?.SMSMessageData?.Recipients?.[0];
      const messageId: string | undefined = recipient?.messageId;
      // AT returns 201 with per-recipient status; a missing messageId = not sent.
      if (!messageId) return { ok: false, status: res.status };
      return { ok: true, messageId, status: res.status };
    },
    log: (msg) => console.log(msg),
    sentry: (msg) => console.error(msg), // Sentry sink is wired at deploy; msg is scrubbed
  };
}

// jwtRole (caller-auth) lives in ./auth.ts so it is unit-testable without the
// Deno.serve side-effect (see index.test.ts). It decodes ONLY the role claim of
// the already-gateway-verified bearer.

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("method not allowed", { status: 405 });
  }
  // Caller-auth: only the service_role (the cron pg_net POST) may drive the drain.
  if (jwtRole(req.headers.get("Authorization")) !== "service_role") {
    console.warn("send-sms: rejected non-service_role caller");
    return new Response("forbidden", { status: 403 });
  }
  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
    console.error("send-sms: SUPABASE_URL / SERVICE_ROLE_KEY not configured");
    return new Response("server misconfigured", { status: 500 });
  }

  try {
    const summary = await processQueue(buildDeps(), BATCH_SIZE);
    console.log(
      `send-sms: sent=${summary.sent} no_phone=${summary.noPhone} dead=${summary.dead} skipped=${summary.skipped}`,
    );
    return new Response(JSON.stringify(summary), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  } catch {
    // SECURITY: never log raw provider-exception text here — an unwrapped
    // downstream throw (e.g. a FLW/AT network error) can embed a request URL
    // that carries flw_transaction_id / PII in e.message. Log a GENERIC marker
    // only. resolvePhone already contains its own throws; this is the last-line
    // guard for any other dep. No dispatch id is available at this scope (the
    // drain summary is per-batch), so the marker is intentionally bare.
    console.error("send-sms: drain failed (see per-dispatch state in the ledger)");
    return new Response("drain failed", { status: 500 });
  }
});
