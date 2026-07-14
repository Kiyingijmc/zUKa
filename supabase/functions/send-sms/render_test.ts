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
  renderRefundSms,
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
