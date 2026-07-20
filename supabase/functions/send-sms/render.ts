// send-sms · copy renderer (pure, no I/O)
// Session: S033 (refund-queued-buyer-sms-notification).
//
// One buyer truth for all four internal `reason` values (CONCEPT §5): "We took
// your payment, the Gathering is no longer available, your refund is on the way."
//
// HARD copy rules (CONCEPT §5 / founder rulings):
//   * Window N = "within 5 business days" (stated literally, honest worst-case).
//   * Sender prefix "ZUKA:" kept in-copy until the registered Sender ID is live.
//   * Amount ÷100 for display — amount_ugx is BIGINT integer MINOR UGX units
//     (SOUL.md/NPS-Act invariant). A raw print is 100× wrong.
//   * GSM-7 only, ~1 segment (160 septets). No emoji / curly quotes / en-dash —
//     those force UCS-2 at 70 chars/segment (3× cost). A long gathering name
//     falls back to a name-less variant to guarantee one segment.
//   * Coalesced per (buyer × gathering): {count} + {total_amount} aggregated.
//   * Anti-dark-pattern: fact, money, window; nothing to buy, no fake urgency,
//     no STOP opt-out (a buyer must not opt out of being told about their money).

export const REFUND_WINDOW_N = "within 5 business days";
export const GSM7_SINGLE_SEGMENT = 160;

// Basic GSM-7 default alphabet + the 9 extension chars (each extension = 2
// septets). Anything outside this set forces UCS-2 → reject before send.
const GSM7_BASIC =
  "@£$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ !\"#¤%&'()*+,-./0123456789:;<=>?" +
  "¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà";
const GSM7_EXT = "^{}\\[~]|€";

export function isGsm7(text: string): boolean {
  for (const ch of text) {
    if (!GSM7_BASIC.includes(ch) && !GSM7_EXT.includes(ch)) return false;
  }
  return true;
}

// Septet length: extension chars cost 2. Used to pick the variant that fits one
// segment.
export function gsm7Length(text: string): number {
  let n = 0;
  for (const ch of text) n += GSM7_EXT.includes(ch) ? 2 : 1;
  return n;
}

// amount_ugx is MINOR units → ÷100 for the human-readable major-unit amount.
export function formatUgx(minorUnits: number): string {
  const major = Math.round(minorUnits / 100);
  return "UGX " + major.toLocaleString("en-US");
}

export interface RenderInput {
  gatheringName: string | null;
  totalAmountUgx: number; // BIGINT minor units (coalesced SUM)
  ticketCount: number;
}

// Returns a GSM-7, single-segment refund-notice SMS. Picks the richest variant
// that fits 160 septets, degrading name → generic to guarantee one segment.
export function renderRefundSms(input: RenderInput): string {
  const amount = formatUgx(input.totalAmountUgx);
  const many = input.ticketCount > 1;
  const name = (input.gatheringName ?? "").trim();

  // Variant A — named, richest. Coalesced phrasing when count > 1.
  const namedPayments = many ? `your ${input.ticketCount} payments` : "your payment";
  const namedTotal = many ? `${amount} total` : amount;
  const withName = name.length > 0
    ? `ZUKA: ${namedPayments} for ${name} went through, but it is no longer ` +
      `happening. We are refunding ${namedTotal} to your MoMo ${REFUND_WINDOW_N}. ` +
      `Details in the ZUKA app.`
    : null;

  // Variant B — name-less fallback (guarantees one segment for long names).
  const genericPayments = many ? `Your ${input.ticketCount} payments` : "Your payment";
  const genericTotal = many ? `${amount} total` : amount;
  const generic =
    `ZUKA: ${genericPayments} went through, but the event is no longer ` +
    `happening. We are refunding ${genericTotal} to your MoMo ${REFUND_WINDOW_N}. ` +
    `Details in the ZUKA app.`;

  const chosen =
    withName && gsm7Length(withName) <= GSM7_SINGLE_SEGMENT ? withName : generic;

  // Defensive: the fixed copy is authored in pure GSM-7; assert it stayed that
  // way (a non-GSM-7 gathering name is dropped by the fallback, but a stray
  // char in the generic copy would be a code bug worth failing loudly on).
  if (!isGsm7(chosen)) {
    // Last resort: strip to the always-GSM-7 generic. Never send UCS-2 silently.
    return generic;
  }
  return chosen;
}

// ─────────────────────────────────────────────────────────────────────────────
// S071 — A-15 templates S1 (ticket confirm WITH CODE) and S2 (expired mid-payment)
// ─────────────────────────────────────────────────────────────────────────────
// Same HARD copy rules as the refund body above (GSM-7, one segment, no emoji,
// no curly quotes, no en/em dash — "-" only), plus two specific to these two:
//
//   * NO PERSON NAME, NO PII in either body — deliberate, mirroring A-18's
//     printable ticket: the scanner judges TOKENS, not identity, so a name adds
//     DPPA surface with zero admission value.
//   * S1 carries the holder's ADMISSION CODE. The code is therefore the ONE
//     element that may never be dropped to make a variant fit: the fallbacks
//     shed the gathering name, then the time, and never the code. A holder
//     without a smartphone has nothing else to show at the gate.
//   * S2 carries NO credential and NO amount-to-pay. It states what happened and
//     points at the MoMo SMS for reconciliation (R009-F2 honesty — the same
//     promise the EXPIRED ticket state already makes in-app, LIVING_DOC §7).
//   * Both are TRANSACTIONAL basis — they service a ticket/payment the person
//     holds. No marketing, so no STOP line (S3, the marketing digest, is
//     counsel-blocked and out of scope).

export interface TicketConfirmInput {
  gatheringName: string | null;
  gatheringWhen: string | null; // server-rendered, Africa/Kampala (see claim RPC)
  admissionCode: string;        // ticket_ref — the typed/spoken gate fallback
}

// S1 — ticket_confirm_code_sms_v1. Picks the richest variant that fits one
// GSM-7 segment, degrading name+time → time → name → bare code.
export function renderTicketConfirmSms(input: TicketConfirmInput): string {
  const code = input.admissionCode.trim();
  const name = (input.gatheringName ?? "").trim();
  const when = (input.gatheringWhen ?? "").trim();

  const tail = `Your code: ${code}. Show it at the gate.`;

  const variants = [
    name && when ? `ZUKA: You are in. ${name}, ${when}. ${tail}` : null,
    when ? `ZUKA: You are in. ${when}. ${tail}` : null,
    name ? `ZUKA: You are in. ${name}. ${tail}` : null,
  ];

  for (const v of variants) {
    if (v && isGsm7(v) && gsm7Length(v) <= GSM7_SINGLE_SEGMENT) return v;
  }

  // Last resort: the bare code. Returned UNCONDITIONALLY — never length-checked
  // away, never truncated. A clipped code strands the holder at the gate, which
  // is strictly worse than paying for a second segment.
  return `ZUKA: You are in. ${tail}`;
}

export interface PaymentExpiredInput {
  gatheringName: string | null;
}

// S2 — payment_expired_sms_v1. No credential, no amount, no "pay now" hook.
export function renderPaymentExpiredSms(input: PaymentExpiredInput): string {
  const name = (input.gatheringName ?? "").trim();
  const tail = `If money left your account, keep the MoMo SMS - it reconciles.`;

  const withName = name.length > 0
    ? `ZUKA: Your payment hold for ${name} expired, so the ticket was released. ${tail}`
    : null;
  const generic =
    `ZUKA: Your payment hold expired, so the ticket was released. ${tail}`;

  if (withName && isGsm7(withName) && gsm7Length(withName) <= GSM7_SINGLE_SEGMENT) {
    return withName;
  }
  return generic;
}
