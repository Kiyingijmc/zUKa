// send-sms · handler-core tests (Deno) against STUBBED AT + STUBBED FLW verify.
// Run: deno test supabase/functions/send-sms/
// No live external call. Hard-fail asserts. Cited traps: untrusted-queue-input
// (dispatch_id re-fetch), PENDING→SENDING→SENT no-double-send, NO_PHONE terminal,
// DEAD cap + scrubbed Sentry, PII-never-logged (C1/C2).
import { assert, assertEquals } from "jsr:@std/assert@1";
import { type ClaimResult, type Deps, processQueue, type QueueMessage } from "./pipeline.ts";

const PHONE = "+256772123456"; // the PII that must NEVER reach a log/Sentry sink

// A recording stub harness. Captures every log/sentry line + tracks calls.
function harness(overrides: Partial<Deps> = {}) {
  const logs: string[] = [];
  const sentries: string[] = [];
  const calls: Record<string, number> = {
    markSent: 0,
    markNoPhone: 0,
    markFailed: 0,
    deleteMsg: 0,
    sendSms: 0,
    resolvePhone: 0,
  };
  const base: Deps = {
    readQueue: () =>
      Promise.resolve<QueueMessage[]>([{ msg_id: 1, message: { dispatch_id: "D1" } }]),
    claim: (_id) =>
      Promise.resolve<ClaimResult>({
        claimable: true,
        flw_transaction_id: "FLW-TX-1",
        total_amount_ugx: 2_000_000,
        ticket_count: 1,
        gathering_name: "Nyege Nyege",
        template_key: "refund_queued_sms_v1",
        owner_id: "O1",
        gathering_id: "G1",
        event_type: "PaidTicketRefundQueued",
      }),
    markSent: (_id, _mid) => (calls.markSent++, Promise.resolve()),
    markNoPhone: (_id) => (calls.markNoPhone++, Promise.resolve()),
    markFailed: (_id, _sc) => (calls.markFailed++, Promise.resolve("PENDING")),
    deleteMsg: (_id) => (calls.deleteMsg++, Promise.resolve()),
    resolvePhone: (_tx) => (calls.resolvePhone++, Promise.resolve(PHONE)),
    sendSms: (_p, _m) => (calls.sendSms++, Promise.resolve({ ok: true, messageId: "AT-1", status: 201 })),
    log: (m) => void logs.push(m),
    sentry: (m) => void sentries.push(m),
    ...overrides,
  };
  return { deps: base, logs, sentries, calls };
}

// ── happy path → SENT, queue deleted, exactly one send ──────────────────────
Deno.test("SENT path: claim → resolve → send → markSent → delete", async () => {
  const h = harness();
  const s = await processQueue(h.deps, 20);
  assertEquals(s.sent, 1);
  assertEquals(h.calls.sendSms, 1);
  assertEquals(h.calls.markSent, 1);
  assertEquals(h.calls.deleteMsg, 1);
});

// ── PENDING→SENDING→SENT no double-send: a redelivery finds claimable=false ──
Deno.test("redelivery (claimable=false) acks+skips, never re-sends", async () => {
  const h = harness({
    claim: (_id) =>
      Promise.resolve<ClaimResult>({
        claimable: false, // guard: already SENDING/terminal
        flw_transaction_id: null,
        total_amount_ugx: 0,
        ticket_count: 0,
        gathering_name: null,
        template_key: "refund_queued_sms_v1",
        owner_id: "O1",
        gathering_id: "G1",
        event_type: "PaidTicketRefundQueued",
      }),
  });
  const s = await processQueue(h.deps, 20);
  assertEquals(s.sent, 0);
  assertEquals(h.calls.sendSms, 0, "must NOT send on a non-claimable redelivery");
  assertEquals(h.calls.deleteMsg, 1, "redelivery is acked");
});

// ── no-phone → NO_PHONE terminal, no send, no crash ─────────────────────────
Deno.test("no phone resolved → NO_PHONE terminal, no send", async () => {
  const h = harness({ resolvePhone: (_tx) => Promise.resolve(null) });
  const s = await processQueue(h.deps, 20);
  assertEquals(s.noPhone, 1);
  assertEquals(h.calls.markNoPhone, 1);
  assertEquals(h.calls.sendSms, 0);
  assertEquals(h.calls.deleteMsg, 1);
});

// ── AT failure at cap → DEAD + scrubbed Sentry (status code only) ───────────
Deno.test("AT fail at cap → DEAD, Sentry carries status code only (no PII)", async () => {
  const h = harness({
    sendSms: (_p, _m) => Promise.resolve({ ok: false, status: 502 }),
    markFailed: (_id, _sc) => Promise.resolve("DEAD"),
  });
  const s = await processQueue(h.deps, 20);
  assertEquals(s.dead, 1);
  assertEquals(h.sentries.length, 1);
  assert(h.sentries[0].includes("502"), "Sentry must carry the numeric status");
  assert(!h.sentries[0].includes(PHONE), "Sentry must NOT carry the phone");
});

// ── AT transient failure below cap → left in queue for retry (no delete) ─────
Deno.test("AT transient fail below cap → PENDING retry, message left in queue", async () => {
  const h = harness({
    sendSms: (_p, _m) => Promise.resolve({ ok: false, status: 500 }),
    markFailed: (_id, _sc) => Promise.resolve("PENDING"),
  });
  await processQueue(h.deps, 20);
  assertEquals(h.calls.markFailed, 1);
  assertEquals(h.calls.deleteMsg, 0, "transient failure must NOT delete the message");
});

// ── malformed handle (no dispatch_id) is dropped, never sent ────────────────
Deno.test("malformed queue message (no dispatch_id) is dropped", async () => {
  const h = harness({
    readQueue: () => Promise.resolve<QueueMessage[]>([{ msg_id: 9, message: {} }]),
  });
  const s = await processQueue(h.deps, 20);
  assertEquals(s.sent, 0);
  assertEquals(h.calls.deleteMsg, 1);
});

// ── PII-NEVER-LOGGED (C1/C2): no phone-shaped string in ANY log/Sentry line ─
Deno.test("PII never reaches log/Sentry across SENT + DEAD + NO_PHONE runs", async () => {
  const phoneRe = /\+?\d[\d\s-]{7,}\d/; // phone-shaped run of digits
  const captured: string[] = [];

  // SENT run
  {
    const h = harness();
    await processQueue(h.deps, 20);
    captured.push(...h.logs, ...h.sentries);
  }
  // DEAD run
  {
    const h = harness({
      sendSms: (_p, _m) => Promise.resolve({ ok: false, status: 400 }),
      markFailed: (_id, _sc) => Promise.resolve("DEAD"),
    });
    await processQueue(h.deps, 20);
    captured.push(...h.logs, ...h.sentries);
  }
  // NO_PHONE run
  {
    const h = harness({ resolvePhone: (_tx) => Promise.resolve(null) });
    await processQueue(h.deps, 20);
    captured.push(...h.logs, ...h.sentries);
  }

  for (const line of captured) {
    assert(!line.includes(PHONE), `phone leaked into a sink: "${line}"`);
    assert(
      !phoneRe.test(line),
      `phone-shaped string reached a sink: "${line}"`,
    );
  }
  assert(captured.length > 0, "sinks were exercised (guard is meaningful)");
});
