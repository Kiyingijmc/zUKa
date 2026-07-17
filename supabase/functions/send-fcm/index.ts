// Edge Function: send-fcm
// Session: S049 (outbox-fcm-notification-worker-pgmq-consumer).
//
// ROLE: the FCM push twin of send-sms. Drains the `notify_fcm` pgmq queue,
// resolves the buyer's registered device tokens JUST-IN-TIME from
// person_device_token (via fcm_dispatch_claim), sends ONE coalesced refund-notice
// push per device via FCM HTTP v1, and advances the notification_dispatch state
// machine. A PURE downstream reader of the already-committed PaidTicketRefundQueued
// event — the money fn, domain_events, ticket, and person are never touched
// (ADR-015).
//
// ── SECURITY POSTURE (zuka-security fold-ins, all HARD) ──────────────────────────
// CALLER-AUTH (CRITICAL): verify_jwt = ON (config.toml). The pg_cron→Edge POST
//   presents the SERVICE_ROLE bearer; the gateway rejects any other caller. Belt-
//   and-suspenders: this handler also decodes the bearer and asserts
//   role === 'service_role' (verify_jwt alone would also admit a plain user).
// UNTRUSTED INPUT: the pgmq message carries ONLY a dispatch_id handle. The handler
//   re-fetches the ledger row + resolves tokens via fcm_dispatch_claim BY ID, and
//   sends only when state = PENDING, channel = fcm, and event_type is on the
//   one-value allowlist. It NEVER trusts amount/token from the queue.
// ZERO PII IN LOGS/SENTRY (C1/C2): device tokens, the SA private key, and the FCM
//   response body are NEVER logged, Sentry'd, or persisted. Logs carry ONLY
//   dispatch id / event type / state / numeric status.
// SECRETS: SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY + FCM_SA_PROJECT_ID /
//   FCM_SA_CLIENT_EMAIL / FCM_SA_PRIVATE_KEY come from Edge secrets ONLY — never
//   the DB, never the repo (SOUL.md §7). See fcm.ts for the secret contract.

import { createClient } from "jsr:@supabase/supabase-js@2";
import { type Deps, processQueue, type QueueMessage } from "./pipeline.ts";
import type { ClaimResult } from "./pipeline.ts";
import { fcmSend, getAccessToken } from "./fcm.ts";
import { jwtRole } from "./auth.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const FCM_SA_PROJECT_ID = Deno.env.get("FCM_SA_PROJECT_ID");
const FCM_SA_CLIENT_EMAIL = Deno.env.get("FCM_SA_CLIENT_EMAIL");
const FCM_SA_PRIVATE_KEY = Deno.env.get("FCM_SA_PRIVATE_KEY");

const BATCH_SIZE = 20; // messages read per invocation (queue drains over ticks)

function buildDeps(): Deps {
  const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);

  // One access token per invocation (lazily minted on first send). Cached so a
  // batch of pushes reuses it; scoped to this request so it never leaks.
  let accessTokenPromise: Promise<string> | null = null;
  const accessToken = (): Promise<string> => {
    if (!FCM_SA_CLIENT_EMAIL || !FCM_SA_PRIVATE_KEY) {
      throw new Error("FCM service-account credentials not configured");
    }
    accessTokenPromise ??= getAccessToken(
      FCM_SA_CLIENT_EMAIL,
      FCM_SA_PRIVATE_KEY,
      Math.floor(Date.now() / 1000),
    );
    return accessTokenPromise;
  };

  return {
    readQueue: async (qty) => {
      const { data, error } = await supabase.rpc("fcm_queue_read", { p_qty: qty });
      if (error) throw new Error(`fcm_queue_read failed: ${error.message}`);
      return (data ?? []) as QueueMessage[];
    },
    claim: async (dispatchId) => {
      const { data, error } = await supabase.rpc("fcm_dispatch_claim", {
        p_dispatch_id: dispatchId,
      });
      if (error) throw new Error(`fcm_dispatch_claim failed: ${error.message}`);
      const row = Array.isArray(data) ? data[0] : data;
      return (row ?? null) as ClaimResult | null;
    },
    markSent: async (dispatchId, providerMessageId) => {
      const { error } = await supabase.rpc("fcm_dispatch_mark_sent", {
        p_dispatch_id: dispatchId,
        p_provider_message_id: providerMessageId,
      });
      if (error) throw new Error(`fcm_dispatch_mark_sent failed: ${error.message}`);
    },
    markNoToken: async (dispatchId) => {
      const { error } = await supabase.rpc("fcm_dispatch_mark_no_token", {
        p_dispatch_id: dispatchId,
      });
      if (error) throw new Error(`fcm_dispatch_mark_no_token failed: ${error.message}`);
    },
    markFailed: async (dispatchId, statusCode) => {
      const { data, error } = await supabase.rpc("fcm_dispatch_mark_failed", {
        p_dispatch_id: dispatchId,
        p_status_code: statusCode,
      });
      if (error) throw new Error(`fcm_dispatch_mark_failed failed: ${error.message}`);
      return (data as string | null) ?? null;
    },
    deleteMsg: async (msgId) => {
      const { error } = await supabase.rpc("fcm_queue_delete", { p_msg_id: msgId });
      if (error) throw new Error(`fcm_queue_delete failed: ${error.message}`);
    },
    sendPush: async (deviceToken, copy) => {
      if (!FCM_SA_PROJECT_ID) throw new Error("FCM_SA_PROJECT_ID not configured");
      try {
        return await fcmSend(
          await accessToken(),
          FCM_SA_PROJECT_ID,
          deviceToken,
          copy.title,
          copy.body,
        );
      } catch {
        // Network/DNS/TLS throw would carry request context — marker only, treat
        // as a transient failure (status 0) so the dispatch retries.
        console.error("send-fcm: FCM send network error (unreachable)");
        return { ok: false, status: 0 };
      }
    },
    log: (msg) => console.log(msg),
    sentry: (msg) => console.error(msg), // Sentry sink wired at deploy; msg scrubbed
  };
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("method not allowed", { status: 405 });
  }
  // Caller-auth: only the service_role (the cron pg_net POST) may drive the drain.
  if (jwtRole(req.headers.get("Authorization")) !== "service_role") {
    console.warn("send-fcm: rejected non-service_role caller");
    return new Response("forbidden", { status: 403 });
  }
  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
    console.error("send-fcm: SUPABASE_URL / SERVICE_ROLE_KEY not configured");
    return new Response("server misconfigured", { status: 500 });
  }

  try {
    const summary = await processQueue(buildDeps(), BATCH_SIZE);
    console.log(
      `send-fcm: sent=${summary.sent} no_token=${summary.noToken} dead=${summary.dead} skipped=${summary.skipped}`,
    );
    return new Response(JSON.stringify(summary), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  } catch {
    // SECURITY: never log raw provider-exception text — it can embed a device
    // token or request URL. Generic marker only; per-dispatch state is in the
    // ledger.
    console.error("send-fcm: drain failed (see per-dispatch state in the ledger)");
    return new Response("drain failed", { status: 500 });
  }
});
