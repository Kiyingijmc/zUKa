// send-fcm · push-copy renderer (pure, no I/O)
// Session: S049 (outbox-fcm-notification-worker-pgmq-consumer).
//
// The push twin of send-sms/render.ts. Same buyer truth (CONCEPT §5): "We took
// your payment, the Gathering is no longer available, your refund is on the way."
// Push has no GSM-7 / single-segment constraint (it is a JSON notification, not an
// SMS septet stream), so the copy is a simple {title, body} — but it keeps the
// anti-dark-pattern rules: fact, money, window; nothing to buy, no fake urgency.
//
// HARD copy rules (CONCEPT §5 / founder rulings):
//   * Window N = "within 5 business days" (honest worst-case).
//   * Amount ÷100 for display — amount is BIGINT integer MINOR UGX units
//     (SOUL.md/NPS-Act invariant). A raw print is 100× wrong.
//   * Coalesced per (buyer × gathering): {count} + {total_amount} aggregated.

export const REFUND_WINDOW_N = "within 5 business days";

// amount is MINOR units → ÷100 for the human-readable major-unit amount.
export function formatUgx(minorUnits: number): string {
  const major = Math.round(minorUnits / 100);
  return "UGX " + major.toLocaleString("en-US");
}

export interface RenderInput {
  gatheringName: string | null;
  totalAmountUgx: number; // BIGINT minor units (coalesced SUM)
  ticketCount: number;
}

export interface PushCopy {
  title: string;
  body: string;
}

export function renderRefundPush(input: RenderInput): PushCopy {
  const amount = formatUgx(input.totalAmountUgx);
  const many = input.ticketCount > 1;
  const name = (input.gatheringName ?? "").trim();

  const payments = many ? `your ${input.ticketCount} payments` : "your payment";
  const total = many ? `${amount} total` : amount;
  const forWhat = name.length > 0 ? ` for ${name}` : "";

  return {
    title: "Your ZUKA refund is on the way",
    body:
      `${cap(payments)}${forWhat} went through, but it is no longer happening. ` +
      `We are refunding ${total} to your MoMo ${REFUND_WINDOW_N}. ` +
      `Details in the ZUKA app.`,
  };
}

function cap(s: string): string {
  return s.length === 0 ? s : s[0].toUpperCase() + s.slice(1);
}
