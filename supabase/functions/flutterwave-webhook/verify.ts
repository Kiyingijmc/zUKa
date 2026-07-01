// Pure helper functions for flutterwave-webhook — split out from index.ts so
// they can be unit-tested without live Flutterwave credentials or a running
// Edge Function server (see supabase/functions/flutterwave-webhook/verify.test.ts).

/**
 * v3 webhook signature check: Flutterwave sends a static "Secret Hash" (set in
 * the dashboard) back verbatim in the `verif-hash` header — this is a string
 * equality check, NOT an HMAC (that's the v4 mechanism, which this codebase is
 * not using — see the S007 API-version decision in the webhook's index.ts).
 * Must be compared against the RAW request body's headers, before any JSON
 * parsing (parsing doesn't affect header validity here, but reading the raw
 * body before parsing is still required so the body itself can be logged/
 * re-verified unmodified if needed).
 *
 * Constant-time comparison to avoid timing side-channels on the secret hash.
 */
export function verifySignature(headerHash: string | null, expectedSecretHash: string): boolean {
  if (!headerHash || !expectedSecretHash) return false;
  if (headerHash.length !== expectedSecretHash.length) return false;
  let mismatch = 0;
  for (let i = 0; i < headerHash.length; i++) {
    mismatch |= headerHash.charCodeAt(i) ^ expectedSecretHash.charCodeAt(i);
  }
  return mismatch === 0;
}

export interface ParsedChargeEvent {
  event: string;
  flwTxId: string;
  txRef: string;
  status: string;
  amountUgx: number;
  currency: string;
}

// ---------------------------------------------------------------------------
// FIELD NAMES UNVERIFIED AGAINST LIVE SANDBOX — confirm data.status,
// data.tx_ref, data.flw_ref, data.id, data.amount, data.currency against
// a real Flutterwave sandbox webhook event before go-live. See the S007
// watch-outs. (No ratified ADR covers this gap — a prior draft cited
// "ADR-017" in error; that number is already ratified for the unrelated DRL
// Activation Contract decision. Citation removed rather than left wrong.)
// ---------------------------------------------------------------------------
// Shape below matches Flutterwave's *documented* v3 charge.completed payload
// (developer.flutterwave.com/docs/webhooks — the canonical field-list page
// returned partial content during S007 research; the /v3/transactions/verify
// response, which shares this data.* shape, was used as corroboration but not
// a live webhook capture). Do not trust this parser against real traffic
// until it has been checked against an actual sandbox delivery.
export function parseChargeCompletedPayload(json: unknown): ParsedChargeEvent | null {
  if (typeof json !== "object" || json === null) return null;
  const body = json as Record<string, unknown>;
  if (body.event !== "charge.completed") return null;

  const data = body.data as Record<string, unknown> | undefined;
  if (!data) return null;

  const status = data.status;
  const txRef = data.tx_ref;
  const flwTxId = data.id;
  const amount = data.amount;
  const currency = data.currency;

  if (
    typeof status !== "string" ||
    typeof txRef !== "string" ||
    (typeof flwTxId !== "string" && typeof flwTxId !== "number") ||
    typeof amount !== "number" ||
    typeof currency !== "string"
  ) {
    return null;
  }

  return {
    event: body.event,
    flwTxId: String(flwTxId),
    txRef,
    status,
    amountUgx: amount,
    currency,
  };
}
