---
name: zuka-payments
description: >
  Use for ANY ZUKA money-flow work — ticket purchase, Flutterwave collection,
  MTN/Airtel MoMo, refunds, organiser subaccount splits, vendor commission,
  payouts, or settlement. Carries the money posture that constrains all of it
  (ZUKA is not a payment aggregator under NPS Act 2020; the Wallet is frozen;
  vendor order money is vendor-direct), the real RPC surface, and the standing
  legal gates. Triggers: "payment", "Flutterwave", "MoMo", "refund", "payout",
  "settlement", "escrow", "hold funds", "split", "commission".
---

# ZUKA Payments

**Authority:** CLAUDE.md §5 (money posture) · SOUL red line 4 · ADR-026 (+ the
S065 collection addendum) · Vol 14 (Ticketing & Commerce) · Vol 23 (Legal).
**Gate:** payment_rails is a `careful` domain. `zuka-security` **and**
`zuka-legal` lead any change before it ships. This is not optional.

## The posture everything obeys

- **ZUKA is not a payment aggregator (NPS Act 2020).** Collection runs through
  **Flutterwave**; ZUKA does not sit in the middle of money it does not own.
- **The ZUKA Wallet is FROZEN** pending NPS Act clearance. Do not build it, do
  not build a thing that is it under another name.
- **Vendor order money is VENDOR-DIRECT.** The buyer pays the vendor's own MoMo.
  ZUKA is blind to that flow and charges the *vendor* a fee — it does not route
  the payment.
- **Money is `BIGINT`, integer minor units, UGX.** Never `DECIMAL`, never float.

## The rejection you will meet repeatedly

> *"Flutterwave has no escrow, so the platform should hold organiser funds and
> release them when conditions are met."*

**Rejected.** This is ADR-026 Alternative B, and it is custody. It has been
proposed at least three times — as a founder note ("hold funds 48 hours"), as
an external architecture brain-dump, and as a trust-tier release ladder. The
adjudication is
`docs/superpowers/specs/2026-08-07-event-platform-braindump-adjudication-design.md`
§4.1. **Cite it rather than re-litigating.**

The **Refund Protection Toggle** is a *posture*, not custody: an
EXPRESS/STANDARD payout choice, where STANDARD is only reachable via a
Flutterwave enterprise arrangement. Written Flutterwave confirmation on that
arrangement is **still outstanding** — do not design as if it exists.

## Real surface (grep before assuming)

Purchase and settlement path: `initiate_ticket_purchase` ·
`confirm_ticket_payment` · `_issue_pending_ticket` · `expire_pending_tickets` ·
`mark_ticket_refund_executed` · `claim_free_ticket`.
Vendor commission: `commission_debt_ledger_append_only` ·
`_commission_debt_ledger_recompute_fee_cleared` · `_vendor_order_accrual_fee_ugx`.

Organiser subaccount split is **fail-closed** (S084): if the split cannot be
established, the sale does not proceed. Do not soften this into a warning.

## Hard rules for any change here

- **Never promote client-supplied paid-from numbers.** `payment_verified` stays
  INERT until a PSP-attested payer exists. A client-asserted payment is a claim,
  not a fact.
- **Webhooks:** verify signature (constant-time) **and** amount against the
  order before transacting. Duplicate and out-of-order delivery are normal PSP
  behaviour, not edge cases — the handler must be idempotent and converge.
- **Signature changes to a money RPC** mean DROP+recreate, which breaks
  exact-signature grants and test teeth. See `zuka-schema-contracts`.
- **Emit domain events after the state change**, never inside a path that may
  `RAISE` — a rollback destroys the event.
- Concurrency on tier inventory is proven by the two-psql harness at
  `supabase/tests/s018_concurrency/`. `run_all.sh` is an explicit array —
  register new harnesses or they silently do not run.

## Standing open items

- Flutterwave **C4 escalation** on refunds is open; the tier-1 reply did not
  close it.
- Vendor Settlement (VS) track: four unmerged branches, security-PASS,
  **counsel-gated**.
- Any market-facilitation fee may trigger NPS-Act obligations *regardless of
  custody* — seller-direct is necessary but **not sufficient** (`zuka-legal`).

**Output rule:** any finding here ends with the counsel/security gate it needs,
not with a green light.
