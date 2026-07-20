// send-sms · renderer tests (Deno). Run: deno test supabase/functions/send-sms/
// Hard-fail asserts. Cited traps: amount-÷100 (100×-wrong trap), GSM-7 segment
// (UCS-2 3×-cost trap), long-name fallback.
import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@1";
import {
  formatUgx,
  GSM7_SINGLE_SEGMENT,
  gsm7Length,
  isGsm7,
  REFUND_WINDOW_N,
  renderPaymentExpiredSms,
  renderRefundSms,
  renderTicketConfirmSms,
} from "./render.ts";

// ── amount ÷100 vs a KNOWN minor-unit value ─────────────────────────────────
Deno.test("formatUgx divides minor units by 100 (2,000,000 minor → UGX 20,000)", () => {
  assertEquals(formatUgx(2_000_000), "UGX 20,000");
  assertEquals(formatUgx(50_000_00), "UGX 50,000"); // 5,000,000 minor
  assertEquals(formatUgx(0), "UGX 0");
});

Deno.test("single-ticket copy: ÷100 amount, window N literal, ZUKA prefix, GSM-7 1 segment", () => {
  const sms = renderRefundSms({
    gatheringName: "Nyege Nyege",
    totalAmountUgx: 2_000_000, // 20,000 UGX
    ticketCount: 1,
  });
  assertStringIncludes(sms, "UGX 20,000");
  assertStringIncludes(sms, REFUND_WINDOW_N); // "within 5 business days"
  assertStringIncludes(sms, "ZUKA:");
  assertStringIncludes(sms, "Nyege Nyege");
  assert(isGsm7(sms), "copy must be pure GSM-7 (no UCS-2 escalation)");
  assert(
    gsm7Length(sms) <= GSM7_SINGLE_SEGMENT,
    `copy must be one segment, got ${gsm7Length(sms)} septets`,
  );
});

// ── coalesced (buyer × gathering) — count + aggregated total ────────────────
Deno.test("coalesced copy names {count} and aggregated {total}", () => {
  const sms = renderRefundSms({
    gatheringName: "City Fest",
    totalAmountUgx: 6_000_000, // 60,000 UGX total across 3 tickets
    ticketCount: 3,
  });
  assertStringIncludes(sms, "3 payments");
  assertStringIncludes(sms, "UGX 60,000");
  assert(gsm7Length(sms) <= GSM7_SINGLE_SEGMENT);
});

// ── long-name fallback guarantees one segment ───────────────────────────────
Deno.test("long gathering name falls back to name-less variant, still 1 segment", () => {
  const longName =
    "The Grand Annual Kampala Cross-Border Music and Cultural Extravaganza Festival Weekend";
  const sms = renderRefundSms({
    gatheringName: longName,
    totalAmountUgx: 2_000_000,
    ticketCount: 1,
  });
  assert(!sms.includes(longName), "long name must be dropped in the fallback");
  assertStringIncludes(sms, "UGX 20,000");
  assertStringIncludes(sms, REFUND_WINDOW_N);
  assert(
    gsm7Length(sms) <= GSM7_SINGLE_SEGMENT,
    `fallback must be one segment, got ${gsm7Length(sms)}`,
  );
});

// ── a non-GSM-7 gathering name never escalates the message to UCS-2 ─────────
Deno.test("emoji/curly-quote gathering name does not force UCS-2 (drops to generic)", () => {
  const sms = renderRefundSms({
    gatheringName: "Beach Party 🎉 “VIP”",
    totalAmountUgx: 2_000_000,
    ticketCount: 1,
  });
  assert(isGsm7(sms), "must stay GSM-7 even with a non-GSM-7 name");
  assert(gsm7Length(sms) <= GSM7_SINGLE_SEGMENT);
});

// ═══════════════════════════════════════════════════════════════════════════
// S071 — S1 (ticket confirm with code) and S2 (expired mid-payment)
// ═══════════════════════════════════════════════════════════════════════════
// NOTE (honest): Deno is not installed on the build machine and CI runs no Deno
// tests, so these assertions are currently UNEXECUTED. The invariants that must
// hold regardless — recipient boundary, code source, grain, epoch — are pinned
// in supabase/tests/s071_sms_ticket_templates.sql instead. What lives HERE is
// the render-only property (GSM-7 / one segment / no PII) that has no DB analogue.

const CODE = "TKT-9F3A2B71";

Deno.test("S1: carries the code, names the gathering, one GSM-7 segment", () => {
  const sms = renderTicketConfirmSms({
    gatheringName: "Blankets And Wine",
    gatheringWhen: "Sat 15 Aug 20:00",
    admissionCode: CODE,
  });
  assertStringIncludes(sms, CODE);
  assertStringIncludes(sms, "Blankets And Wine");
  assertStringIncludes(sms, "Sat 15 Aug 20:00");
  assert(isGsm7(sms), "S1 must be GSM-7");
  assert(gsm7Length(sms) <= GSM7_SINGLE_SEGMENT, `S1 too long: ${gsm7Length(sms)}`);
});

Deno.test("S1: the CODE survives every fallback — name and time are shed first", () => {
  // A name long enough to blow the segment must degrade the NAME, never the code.
  const longName = "The Very Long Kampala Gathering Name That Will Not Fit At All Ever";
  const sms = renderTicketConfirmSms({
    gatheringName: longName,
    gatheringWhen: "Sat 15 Aug 20:00",
    admissionCode: CODE,
  });
  assertStringIncludes(sms, CODE);
  assert(gsm7Length(sms) <= GSM7_SINGLE_SEGMENT);

  // Nothing at all but the code still renders a sendable body.
  const bare = renderTicketConfirmSms({
    gatheringName: null,
    gatheringWhen: null,
    admissionCode: CODE,
  });
  assertStringIncludes(bare, CODE);
  assert(isGsm7(bare));
});

Deno.test("S1: a non-GSM-7 gathering name is dropped, never smuggled through", () => {
  const sms = renderTicketConfirmSms({
    gatheringName: "Café — Naïve 🎉",
    gatheringWhen: "Sat 15 Aug 20:00",
    admissionCode: CODE,
  });
  assert(isGsm7(sms), "a non-GSM-7 name must not force UCS-2");
  assertStringIncludes(sms, CODE);
});

Deno.test("S2: honest, no credential, no amount, one GSM-7 segment", () => {
  const sms = renderPaymentExpiredSms({ gatheringName: "Blankets And Wine" });
  assertStringIncludes(sms, "expired");
  assert(!sms.includes(CODE), "S2 must carry NO admission code");
  assert(!/UGX/.test(sms), "S2 must state no amount-to-pay");
  assert(isGsm7(sms), "S2 must be GSM-7");
  assert(gsm7Length(sms) <= GSM7_SINGLE_SEGMENT, `S2 too long: ${gsm7Length(sms)}`);
});

Deno.test("S2: long name degrades to the generic body, still one segment", () => {
  const sms = renderPaymentExpiredSms({
    gatheringName: "The Very Long Kampala Gathering Name That Will Not Fit At All Ever",
  });
  assert(isGsm7(sms));
  assert(gsm7Length(sms) <= GSM7_SINGLE_SEGMENT);
});

Deno.test("S1/S2 carry no STOP line — transactional basis, not marketing", () => {
  const s1 = renderTicketConfirmSms({
    gatheringName: "X", gatheringWhen: "Sat 15 Aug 20:00", admissionCode: CODE,
  });
  const s2 = renderPaymentExpiredSms({ gatheringName: "X" });
  for (const body of [s1, s2]) {
    assert(!/\bSTOP\b/.test(body), "a transactional SMS must not carry an opt-out");
  }
});
