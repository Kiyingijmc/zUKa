// send-sms · pure pipeline core (no Deno.serve, no network) — unit-testable.
// Session: S033 (refund-queued-buyer-sms-notification).
//
// This module holds the queue-processing logic and its dependency contract so it
// can be tested against STUBBED AT + STUBBED FLW verify with zero network and no
// side-effect of starting an HTTP server (the webhook precedent: test the module,
// not index.ts). index.ts wires the real deps and calls processQueue.
import {
  renderPaymentExpiredSms,
  renderRefundSms,
  renderTicketConfirmSms,
} from "./render.ts";

// Shape returned by sms_dispatch_claim (the trust boundary RPC).
export interface ClaimResult {
  claimable: boolean;
  flw_transaction_id: string | null;
  total_amount_ugx: number;
  ticket_count: number;
  gathering_name: string | null;
  template_key: string;
  owner_id: string;
  gathering_id: string;
  event_type: string;
  // S071 — the template seam's new fields. recipient_phone is the §12.3
  // boundary made structural: for the ticket templates the SERVER chooses the
  // number (person.phone_e164 via the ledger's owner_id) and this consumer has
  // no code path that can substitute another one. NULL on the refund template,
  // which resolves its number from the PSP instead.
  recipient_phone: string | null;
  admission_code: string | null;
  gathering_when: string | null;
}

export interface QueueMessage {
  msg_id: number;
  message: { dispatch_id?: string } | null;
}

// Injected side-effects — the pure core never imports the network/DB directly.
export interface Deps {
  readQueue: (qty: number) => Promise<QueueMessage[]>;
  claim: (dispatchId: string) => Promise<ClaimResult | null>;
  markSent: (dispatchId: string, atMessageId: string) => Promise<void>;
  markNoPhone: (dispatchId: string) => Promise<void>;
  markFailed: (dispatchId: string, statusCode: number) => Promise<string | null>;
  deleteMsg: (msgId: number) => Promise<void>;
  // Resolves the MoMo number BY REFERENCE from the PSP; null if absent. MUST
  // extract only the phone and discard the rest of the verify body.
  resolvePhone: (flwTxId: string) => Promise<string | null>;
  sendSms: (
    phone: string,
    message: string,
  ) => Promise<{ ok: boolean; messageId?: string; status: number }>;
  // PII-safe sinks: callers pass ONLY correlators/codes, never phone/body.
  log: (msg: string) => void;
  sentry: (msg: string) => void;
}

export interface DrainSummary {
  sent: number;
  noPhone: number;
  dead: number;
  skipped: number;
}

// The pure pipeline core. Returns a small counter summary (no PII).
export async function processQueue(
  deps: Deps,
  batchSize: number,
): Promise<DrainSummary> {
  const summary: DrainSummary = { sent: 0, noPhone: 0, dead: 0, skipped: 0 };
  const messages = await deps.readQueue(batchSize);

  for (const m of messages) {
    const dispatchId = m.message?.dispatch_id;
    if (!dispatchId) {
      // Malformed handle — nothing to send; drop it so it does not loop.
      deps.log(`send-sms: dropping malformed queue msg_id=${m.msg_id} (no dispatch_id)`);
      await deps.deleteMsg(m.msg_id);
      summary.skipped++;
      continue;
    }

    // Trust boundary: re-fetch + PENDING→SENDING guard + server-side re-derive.
    const claim = await deps.claim(dispatchId);
    if (!claim || !claim.claimable) {
      // Unknown id, non-allowlisted event, or already SENDING/terminal
      // (redelivery). Ack + skip — no double-send.
      deps.log(`send-sms: dispatch=${dispatchId} not claimable — ack+skip`);
      await deps.deleteMsg(m.msg_id);
      summary.skipped++;
      continue;
    }

    // ── Recipient resolution (S071) ──────────────────────────────────────────
    // §12.3 BOUNDARY: for the ticket templates the recipient is decided ENTIRELY
    // server-side and arrives on the claim result. This branch is the whole of
    // the recipient logic — there is deliberately no other assignment to `phone`
    // and no input on this path that a caller could influence: the queue message
    // is a bare {dispatch_id}, and claim() takes only that id. The refund
    // template keeps its JIT PSP resolution (no phone_e164 involved).
    let phone: string | null = null;
    if (claim.recipient_phone) {
      phone = claim.recipient_phone;
    } else if (claim.flw_transaction_id) {
      phone = await deps.resolvePhone(claim.flw_transaction_id);
    }
    if (!phone) {
      // No reachable number — terminal NO_PHONE; passive surface is the channel.
      await deps.markNoPhone(dispatchId);
      await deps.deleteMsg(m.msg_id);
      deps.log(`send-sms: dispatch=${dispatchId} event=${claim.event_type} → NO_PHONE`);
      summary.noPhone++;
      continue;
    }

    // ── Template seam (S071) ─────────────────────────────────────────────────
    // The consumer switches on template_key, exactly as CONCEPT §8 designed the
    // seam. An UNKNOWN key sends NOTHING: it is not a reason to fall through to
    // the refund copy, which would tell a person their money is coming back when
    // it is not. Unknown → ack + skip, and the ledger row stays PENDING for a
    // human to see.
    // An UNSENDABLE dispatch (unknown key, or a confirm whose code no longer
    // resolves) must NOT be acked-and-forgotten: claim() has already flipped the
    // row to SENDING, so dropping it here would strand the row in SENDING
    // forever, invisible to both retry and ops. It goes through the SAME
    // mark_failed path as a provider failure — which self-terminates at the
    // attempt cap and leaves an honest DEAD row behind.
    let body: string | null;
    switch (claim.template_key) {
      case "refund_queued_sms_v1":
        body = renderRefundSms({
          gatheringName: claim.gathering_name,
          totalAmountUgx: claim.total_amount_ugx,
          ticketCount: claim.ticket_count,
        });
        break;
      case "ticket_confirm_code_sms_v1":
        // No live code for this holder (ticket revoked/refunded between drain
        // and send, or ownership moved). "You are in" with no code is useless
        // and misleading — send nothing.
        body = claim.admission_code
          ? renderTicketConfirmSms({
            gatheringName: claim.gathering_name,
            gatheringWhen: claim.gathering_when,
            admissionCode: claim.admission_code,
          })
          : null;
        break;
      case "payment_expired_sms_v1":
        body = renderPaymentExpiredSms({ gatheringName: claim.gathering_name });
        break;
      default:
        // Never fall through to the refund copy: telling someone their money is
        // coming back when it is not is far worse than sending nothing.
        body = null;
        break;
    }

    // status 0 = "unsendable by us", distinct from any real AT/HTTP status.
    const result = body === null
      ? { ok: false as const, status: 0 }
      : await deps.sendSms(phone, body);
    if (result.ok && result.messageId) {
      await deps.markSent(dispatchId, result.messageId);
      await deps.deleteMsg(m.msg_id);
      // NOTE: no phone, no body — only correlators/state (C1/C2).
      deps.log(`send-sms: dispatch=${dispatchId} event=${claim.event_type} → SENT`);
      summary.sent++;
    } else {
      const newState = await deps.markFailed(dispatchId, result.status);
      if (newState === "DEAD") {
        // Scrubbed alert: status code only, never the AT body.
        deps.sentry(`send-sms DEAD: dispatch=${dispatchId} status=${result.status}`);
        await deps.deleteMsg(m.msg_id);
        summary.dead++;
      } else {
        // Leave in queue (no delete): the visibility timeout redelivers it and
        // the PENDING guard permits a bounded retry.
        deps.log(`send-sms: dispatch=${dispatchId} transient fail status=${result.status} → PENDING retry`);
        summary.skipped++;
      }
    }
  }

  return summary;
}
