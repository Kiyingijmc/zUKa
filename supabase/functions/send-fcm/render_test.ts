// send-fcm · render tests (Deno). Run: deno test supabase/functions/send-fcm/
import { assert, assertEquals } from "jsr:@std/assert@1";
import { formatUgx, renderRefundPush } from "./render.ts";

// ── ÷100 minor-unit contract: a raw print would be 100× wrong ────────────────
Deno.test("formatUgx divides minor units by 100", () => {
  assertEquals(formatUgx(6_000_000), "UGX 60,000");
  assertEquals(formatUgx(500_000), "UGX 5,000");
});

// ── named single-payment copy ────────────────────────────────────────────────
Deno.test("named single payment renders gathering + amount", () => {
  const c = renderRefundPush({ gatheringName: "Nyege Nyege", totalAmountUgx: 500_000, ticketCount: 1 });
  assert(c.title.includes("ZUKA"));
  assert(c.body.includes("Nyege Nyege"));
  assert(c.body.includes("UGX 5,000"));
  assert(c.body.includes("within 5 business days"));
  assert(c.body.startsWith("Your payment"));
});

// ── coalesced multi-payment copy ─────────────────────────────────────────────
Deno.test("coalesced count renders N payments + total", () => {
  const c = renderRefundPush({ gatheringName: "Nyege Nyege", totalAmountUgx: 6_000_000, ticketCount: 3 });
  assert(c.body.includes("3 payments"));
  assert(c.body.includes("UGX 60,000 total"));
});

// ── name-less fallback (null gathering) omits the "for X" clause ─────────────
Deno.test("null gathering name → generic copy, no dangling 'for'", () => {
  const c = renderRefundPush({ gatheringName: null, totalAmountUgx: 500_000, ticketCount: 1 });
  assert(!c.body.includes(" for "));
  assert(c.body.includes("UGX 5,000"));
});
