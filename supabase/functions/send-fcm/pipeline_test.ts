// send-fcm · handler-core tests (Deno) against a STUBBED FCM sender + STUBBED claim.
// Run: deno test supabase/functions/send-fcm/
// No live external call. Hard-fail asserts. Cited traps: untrusted-queue-input
// (dispatch_id re-fetch), PENDING→SENDING→SENT no-double-send, NO_TOKEN terminal,
// DEAD cap + scrubbed Sentry, PII-never-logged (tokens never reach a log/Sentry).
import { assert, assertEquals } from "jsr:@std/assert@1";
import { type ClaimResult, type Deps, processQueue, type QueueMessage } from "./pipeline.ts";

const TOKEN = "dEviceTOKEN-abc123"; // the PII that must NEVER reach a log/Sentry sink

function harness(overrides: Partial<Deps> = {}) {
  const logs: string[] = [];
  const sentries: string[] = [];
  const calls: Record<string, number> = {
    markSent: 0,
    markNoToken: 0,
    markFailed: 0,
    deleteMsg: 0,
    sendPush: 0,
  };
  const base: Deps = {
    readQueue: () =>
      Promise.resolve<QueueMessage[]>([{ msg_id: 1, message: { dispatch_id: "D1" } }]),
    claim: (_id) =>
      Promise.resolve<ClaimResult>({
        claimable: true,
        device_tokens: [TOKEN],
        total_amount_ugx: 2_000_000,
        ticket_count: 1,
        gathering_name: "Nyege Nyege",
        template_key: "refund_queued_fcm_v1",
        owner_id: "O1",
        gathering_id: "G1",
        event_type: "PaidTicketRefundQueued",
      }),
    markSent: (_id, _mid) => (calls.markSent++, Promise.resolve()),
    markNoToken: (_id) => (calls.markNoToken++, Promise.resolve()),
    markFailed: (_id, _sc) => (calls.markFailed++, Promise.resolve("PENDING")),
    deleteMsg: (_id) => (calls.deleteMsg++, Promise.resolve()),
    sendPush: (_t, _c) => (calls.sendPush++, Promise.resolve({ ok: true, messageId: "projects/x/messages/1", status: 200 })),
    log: (m) => void logs.push(m),
    sentry: (m) => void sentries.push(m),
    ...overrides,
  };
  return { deps: base, logs, sentries, calls };
}

// ── happy path → SENT, queue deleted, exactly one send ───────────────────────
Deno.test("SENT path: claim → resolve tokens → send → markSent → delete", async () => {
  const h = harness();
  const s = await processQueue(h.deps, 20);
  assertEquals(s.sent, 1);
  assertEquals(h.calls.sendPush, 1);
  assertEquals(h.calls.markSent, 1);
  assertEquals(h.calls.deleteMsg, 1);
});

// ── multi-device: sends to every token, SENT if at least one delivers ────────
Deno.test("multi-token: pushes each device, SENT once, delete once", async () => {
  const h = harness({
    claim: (_id) =>
      Promise.resolve<ClaimResult>({
        claimable: true,
        device_tokens: [TOKEN, TOKEN + "-2", TOKEN + "-3"],
        total_amount_ugx: 500_000,
        ticket_count: 1,
        gathering_name: "Nyege Nyege",
        template_key: "refund_queued_fcm_v1",
        owner_id: "O1",
        gathering_id: "G1",
        event_type: "PaidTicketRefundQueued",
      }),
  });
  const s = await processQueue(h.deps, 20);
  assertEquals(h.calls.sendPush, 3);
  assertEquals(s.sent, 1);
  assertEquals(h.calls.markSent, 1);
});

// ── redelivery (claimable=false) acks+skips, never re-sends ──────────────────
Deno.test("redelivery (claimable=false) acks+skips, never re-sends", async () => {
  const h = harness({
    claim: (_id) =>
      Promise.resolve<ClaimResult>({
        claimable: false,
        device_tokens: null,
        total_amount_ugx: 0,
        ticket_count: 0,
        gathering_name: null,
        template_key: "refund_queued_fcm_v1",
        owner_id: "O1",
        gathering_id: "G1",
        event_type: "PaidTicketRefundQueued",
      }),
  });
  const s = await processQueue(h.deps, 20);
  assertEquals(s.skipped, 1);
  assertEquals(h.calls.sendPush, 0);
  assertEquals(h.calls.markSent, 0);
  assertEquals(h.calls.deleteMsg, 1); // acked
});

// ── no tokens (all deleted since drain) → NO_TOKEN terminal ──────────────────
Deno.test("empty device_tokens → markNoToken, no send", async () => {
  const h = harness({
    claim: (_id) =>
      Promise.resolve<ClaimResult>({
        claimable: true,
        device_tokens: [],
        total_amount_ugx: 500_000,
        ticket_count: 1,
        gathering_name: "Nyege Nyege",
        template_key: "refund_queued_fcm_v1",
        owner_id: "O1",
        gathering_id: "G1",
        event_type: "PaidTicketRefundQueued",
      }),
  });
  const s = await processQueue(h.deps, 20);
  assertEquals(s.noToken, 1);
  assertEquals(h.calls.markNoToken, 1);
  assertEquals(h.calls.sendPush, 0);
  assertEquals(h.calls.deleteMsg, 1);
});

// ── malformed handle → dropped, no claim ─────────────────────────────────────
Deno.test("malformed queue msg (no dispatch_id) is dropped", async () => {
  const h = harness({
    readQueue: () => Promise.resolve<QueueMessage[]>([{ msg_id: 9, message: {} }]),
  });
  const s = await processQueue(h.deps, 20);
  assertEquals(s.skipped, 1);
  assertEquals(h.calls.sendPush, 0);
  assertEquals(h.calls.deleteMsg, 1);
});

// ── transient failure below cap → PENDING retry, message left in queue ───────
Deno.test("send fail below cap → markFailed(PENDING), NOT deleted (retry)", async () => {
  const h = harness({
    sendPush: (_t, _c) => Promise.resolve({ ok: false, status: 503 }),
    markFailed: (_id, _sc) => Promise.resolve("PENDING"),
  });
  const s = await processQueue(h.deps, 20);
  assertEquals(s.skipped, 1);
  assertEquals(h.calls.markFailed, 1);
  assertEquals(h.calls.deleteMsg, 0); // left for redelivery
});

// ── at cap → DEAD, scrubbed Sentry (status only), deleted ────────────────────
Deno.test("send fail at cap → DEAD, scrubbed sentry, deleted", async () => {
  const h = harness({
    sendPush: (_t, _c) => Promise.resolve({ ok: false, status: 400 }),
    markFailed: (_id, _sc) => Promise.resolve("DEAD"),
  });
  const s = await processQueue(h.deps, 20);
  assertEquals(s.dead, 1);
  assertEquals(h.calls.deleteMsg, 1);
  assertEquals(h.sentries.length, 1);
  assert(h.sentries[0].includes("status=400"));
});

// ── PII: the device token NEVER appears in any log or sentry line ────────────
Deno.test("device token never leaks to logs/sentry (C1/C2)", async () => {
  const h = harness({
    sendPush: (_t, _c) => Promise.resolve({ ok: false, status: 400 }),
    markFailed: (_id, _sc) => Promise.resolve("DEAD"),
  });
  await processQueue(h.deps, 20);
  for (const line of [...h.logs, ...h.sentries]) {
    assert(!line.includes(TOKEN), `token leaked into a sink: ${line}`);
  }
});
