// send-fcm · pure pipeline core (no Deno.serve, no network) — unit-testable.
// Session: S049 (outbox-fcm-notification-worker-pgmq-consumer).
//
// The push twin of send-sms/pipeline.ts. Holds the queue-processing logic and its
// dependency contract so it can be tested against STUBBED FCM + a STUBBED claim
// with zero network. index.ts wires the real deps and calls processQueue.
import { type PushCopy, renderRefundPush } from "./render.ts";

// Shape returned by fcm_dispatch_claim (the trust-boundary RPC). device_tokens is
// resolved server-side from person_device_token (never the queue); it may be [].
export interface ClaimResult {
  claimable: boolean;
  device_tokens: string[] | null;
  total_amount_ugx: number;
  ticket_count: number;
  gathering_name: string | null;
  template_key: string;
  owner_id: string;
  gathering_id: string;
  event_type: string;
}

export interface QueueMessage {
  msg_id: number;
  message: { dispatch_id?: string } | null;
}

export interface SendResult {
  ok: boolean;
  messageId?: string;
  status: number;
}

// Injected side-effects — the pure core never imports the network/DB directly.
export interface Deps {
  readQueue: (qty: number) => Promise<QueueMessage[]>;
  claim: (dispatchId: string) => Promise<ClaimResult | null>;
  markSent: (dispatchId: string, providerMessageId: string) => Promise<void>;
  markNoToken: (dispatchId: string) => Promise<void>;
  markFailed: (dispatchId: string, statusCode: number) => Promise<string | null>;
  deleteMsg: (msgId: number) => Promise<void>;
  // Send one push to one device token; must NOT throw for a normal delivery
  // failure (return {ok:false,status}); scrubbed result only (no body).
  sendPush: (deviceToken: string, copy: PushCopy) => Promise<SendResult>;
  // PII-safe sinks: callers pass ONLY correlators/codes, never tokens/body.
  log: (msg: string) => void;
  sentry: (msg: string) => void;
}

export interface DrainSummary {
  sent: number;
  noToken: number;
  dead: number;
  skipped: number;
}

export async function processQueue(
  deps: Deps,
  batchSize: number,
): Promise<DrainSummary> {
  const summary: DrainSummary = { sent: 0, noToken: 0, dead: 0, skipped: 0 };
  const messages = await deps.readQueue(batchSize);

  for (const m of messages) {
    const dispatchId = m.message?.dispatch_id;
    if (!dispatchId) {
      deps.log(`send-fcm: dropping malformed queue msg_id=${m.msg_id} (no dispatch_id)`);
      await deps.deleteMsg(m.msg_id);
      summary.skipped++;
      continue;
    }

    // Trust boundary: re-fetch + PENDING→SENDING guard + server-side token resolve.
    const claim = await deps.claim(dispatchId);
    if (!claim || !claim.claimable) {
      // Unknown id, non-allowlisted event, non-fcm channel, or already
      // SENDING/terminal (redelivery). Ack + skip — no double-send.
      deps.log(`send-fcm: dispatch=${dispatchId} not claimable — ack+skip`);
      await deps.deleteMsg(m.msg_id);
      summary.skipped++;
      continue;
    }

    const tokens = claim.device_tokens ?? [];
    if (tokens.length === 0) {
      // Every token was deleted between drain and send — terminal NO_TOKEN.
      await deps.markNoToken(dispatchId);
      await deps.deleteMsg(m.msg_id);
      deps.log(`send-fcm: dispatch=${dispatchId} event=${claim.event_type} → NO_TOKEN`);
      summary.noToken++;
      continue;
    }

    const copy = renderRefundPush({
      gatheringName: claim.gathering_name,
      totalAmountUgx: claim.total_amount_ugx,
      ticketCount: claim.ticket_count,
    });

    // Send to every registered device; SENT if at least one delivered. (Stale-
    // token pruning on an FCM UNREGISTERED response is a future enhancement, not
    // built here — out of S049 scope.)
    let firstMessageId: string | undefined;
    let lastStatus = 0;
    for (const t of tokens) {
      const r = await deps.sendPush(t, copy);
      lastStatus = r.status;
      if (r.ok && r.messageId) {
        firstMessageId ??= r.messageId;
      }
    }

    if (firstMessageId) {
      await deps.markSent(dispatchId, firstMessageId);
      await deps.deleteMsg(m.msg_id);
      // NOTE: no token, no body — only correlators/state.
      deps.log(`send-fcm: dispatch=${dispatchId} event=${claim.event_type} → SENT`);
      summary.sent++;
    } else {
      const newState = await deps.markFailed(dispatchId, lastStatus);
      if (newState === "DEAD") {
        deps.sentry(`send-fcm DEAD: dispatch=${dispatchId} status=${lastStatus}`);
        await deps.deleteMsg(m.msg_id);
        summary.dead++;
      } else {
        // Leave in queue (no delete): the visibility timeout redelivers and the
        // PENDING guard permits a bounded retry.
        deps.log(`send-fcm: dispatch=${dispatchId} transient fail status=${lastStatus} → PENDING retry`);
        summary.skipped++;
      }
    }
  }

  return summary;
}
