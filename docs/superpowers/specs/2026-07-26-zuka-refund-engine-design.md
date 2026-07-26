# ZUKA Refund Engine — Design

- **Date:** 2026-07-26
- **Status:** Design (brainstorm output) — NOT yet a build. Dark/inert; gated on the same rails as S084. **Flutterwave research folded (§14); §15 posture decision = X (ZUKA-fronts-then-recovers) LOCKED 2026-07-26. §3/§5 reflect X. Proceeding to `writing-plans`. New counsel gate: the ZUKA-fronting posture (§15) needs Ugandan-counsel blessing before paid-flag-ON — sharpens S084 gate X6.**
- **Origin:** `refund-no-custody-mechanics-adr026` backlog carry (surfaced by the S084 organiser-subaccount-split plan-gate legal pre-read).
- **Authority touched:** ADR-026 (+ COLLECTION-ADDENDUM-S065) · Bible Vol 14 Ch 10 (refund rules) / Ch 3 (ticket lifecycle) / Ch 15 (event registry) · ADR-014 (revocation is human) · ADR-015 (append-only events) · ADR-016 (Supabase-first) · CLAUDE.md §5 (money posture, three-axis readiness) / §8 (DPPA).

---

## 1 · Problem

ADR-026 Alt-A (built by S084, dark) routes paid-ticket buyer money **directly to the organiser's
Flutterwave subaccount** — it never rests in a ZUKA-controlled balance (the non-aggregator posture,
SOUL red line #4 / NPS Act 2020). The existing refund machinery assumes the opposite:

- Ticket lifecycle already has `REFUND_QUEUED → REFUNDED` (`20260713100000_ticket_status_refund_queued.sql`).
- Today the **only** refund trigger is the *terminal-race edge*: a payment verifies in
  `confirm_ticket_payment` after the gathering is already terminal, so money arrived with nowhere
  to issue a ticket → `PaidTicketRefundQueued` + `REFUND_QUEUED`
  (`20260714090000_fn_confirm_ticket_payment_inflight_gathering_terminal_guard.sql`).
- `mark_ticket_refund_executed(ticket_id, refund_ref)` (service_role) flips `REFUND_QUEUED → REFUNDED`
  + emits `TicketRefundExecuted`. Its own comment names the broken premise: *"a vendor/organiser must
  never discharge **ZUKA's payable**."*

Under Alt-A **ZUKA has no funds to refund from** — the money is with the organiser. Every refund path
must be re-founded on that reality, and (founder directive) with **no room for money errors**.

## 2 · Decisions (locked in brainstorm)

| # | Decision | Value |
|---|---|---|
| Posture | **A — ZUKA orchestrates, organiser's funds pay.** ZUKA stays the buyer-facing refund surface and coordinates, but never custodies. | locked |
| Fee rule | **Buyer always made whole** (full original FACE back). **Organiser bears** the Flutterwave processing/reversal fee gap (they caused the unwind — Rule 3 = refunds only on verified cancellation/organiser authorisation, so every refund is organiser-caused at MVP; no buyer change-of-mind). **ZUKA returns its own platform-fee leg** (no event delivered = no service; refunding its own earned fee is not custody). | locked |
| Scope | The **refund engine** serving triggers **T1/T2/T3**; **T4 (buyer self-service change-of-mind) OUT** (Rule 3). | locked |
| Mechanism | **Approach 3 — hybrid: reversal-first, obligation-fallback.** | locked |
| Pro tier | Build-eligible pro features **1–5** (§7). Trust-graded features are **dormant seams only** (§8). Partial refunds **deferred** (§9). | locked |

## 3 · State machine

```
T1 (payment verifies, gathering terminal):  PAYMENT_PENDING ─┐
T2/T3 (organiser cancels / authorises):      ISSUED ──────────┤
                                                              ▼
                                                        REFUND_QUEUED
                                                     (attempt FW reversal)
                                          success ┌─────┴─────┐ fail / unsupported
                                                  ▼           ▼
                                              REFUNDED    REFUND_OWED   ← new
                                             (terminal)  (organiser payable, tracked+escalated)
                                                  ▲           │ organiser settles
                                                  └───────────┘
        any transition ─(anything that does not cleanly reconcile)→ REFUND_HELD  ← new
                        REFUND_HELD → (human resolves, ADR-014) → REFUNDED | REFUND_OWED
```

- **`REFUND_OWED`** (new): reversal could not pull the money back (organiser already withdrew, or FW
  doesn't support the split-refund) → recorded as a **tracked organiser→buyer payable**, never a silent
  drop. Escalated (§7.3) until settled.
- **`REFUND_HELD`** (new): money state is ambiguous → frozen for a human. Mirrors the proven VS
  settlement `HELD` pattern. Systems flag, people act (ADR-014).
- **`CHECKED_IN` tickets are not refundable** by the engine (attendance rendered) — organiser discretion only, out of scope.

## 4 · Components (trigger-agnostic engine)

1. **`queue_ticket_refund(ticket_id, reason, actor)`** — single entry point every trigger calls.
   Validates refund-eligibility (`ISSUED` or terminal-race `PAYMENT_PENDING`; not `CHECKED_IN`/already
   in a refund state), transitions to `REFUND_QUEUED`, emits `PaidTicketRefundQueued`. Service-role /
   organiser-bound; never buyer-callable.
2. **Reversal Edge Function** — the ONLY component that talks to Flutterwave (RPCs can't do outbound
   HTTPS — same boundary as the split fn). Attempts the FW refund on the original `tx_ref`, reports
   result. Delivered via the **Outbox/pgmq** pattern for exactly-once (§7.3).
3. **`mark_ticket_refund_executed(ticket_id, refund_ref)`** (exists) — records a *confirmed* FW reversal
   → `REFUNDED` + `TicketRefundExecuted`.
4. **`record_refund_owed(ticket_id, …)`** (new) — on reversal failure, writes the `ticket_refund_ledger`
   payable and moves the ticket to `REFUND_OWED`. Emits `TicketRefundOwed`.
5. **`hold_ticket_refund(ticket_id, reason)`** (new) — quarantine to `REFUND_HELD` + `TicketRefundHeld`.
6. **Escalation + reconciliation `pg_cron` sweeps** (§7.3, §7.5).

## 5 · Money-movement & the refund ledger

Every refund writes an **append-only `ticket_refund_ledger`** row (ADR-015). The refund amount is
**re-derived server-side** from the money-fn-written `PaymentIntentVerified` event for that `tx_ref` —
**never** from client/organiser input (the same anti-forgery discipline the webhook already enforces).
Money in UGX integer minor units (SOUL).

The row MUST balance to the penny or it is rejected into `REFUND_HELD` (never written half-way):

```
buyer_refunded (= original FACE)  ==  organiser_debited (organiser_leg + fw_fee_gap)
                                    +  zuka_fee_returned
                                    +  flutterwave_fee_kept
```

- **Buyer** receives the full original FACE.
- **Organiser** is debited their leg **plus** the non-recoverable FW fee gap (bears the charges).
- **ZUKA** returns its own platform-fee leg (its own revenue — not custody).

The reversal Edge Function calls Flutterwave with an **idempotency key** derived from `tx_ref` +
`refund_ref`, so a retried/duplicated call can never double-refund.

## 6 · Money-safety invariants (the backbone — all testable)

1. **Exactly-once.** A ticket is refunded at most once. `REFUND_QUEUED → REFUNDED` is atomic under a
   `FOR UPDATE` row lock + advisory lock keyed on the ticket; a second attempt sees the terminal state
   and no-ops. (s018 concurrency-harness discipline.)
2. **Amount integrity.** Refund amount == the charged amount from the event store; never
   client/organiser-supplied. Over/under-refund is not expressible.
3. **Never-lost.** Every `REFUND_QUEUED` reaches `REFUNDED`, or sits visibly in `REFUND_OWED`/`REFUND_HELD`
   with an active escalation. No silent drop; fully reconstructable from the append-only events
   (`PaidTicketRefundQueued → TicketRefundExecuted | TicketRefundOwed | TicketRefundHeld`).
4. **Reconciliation against Flutterwave.** A `REFUNDED` state must correspond to a *confirmed FW refund*.
   A reconciliation sweep compares the ledger against FW's actual refund records; any divergence →
   `REFUND_HELD`. We never mark REFUNDED on optimism — only on FW confirmation.
5. **Anomaly quarantine.** Wrong amount, currency mismatch, already-refunded-at-FW, ambiguous reversal
   status, "subaccount debited but our write failed" → `REFUND_HELD` for human resolution. Never
   auto-force-closed (ADR-014).
6. **Fault-isolated mass refund (T2).** Cancelling a gathering enqueues N *independent* per-ticket
   refunds; each processes and reconciles on its own. One ticket's failure never blocks, corrupts, or
   rolls back the others.
7. **No client can move refund money.** All money-moving/state-transition fns are service-role only.
   Buyers can neither trigger nor mark their own refund; organisers *authorise* (T2/T3) but never execute
   the ledger write.

## 7 · Pro features (build-eligible now)

1. **Settlement-timing-aware routing.** The engine knows Flutterwave's subaccount settlement schedule.
   A refund inside FW's pre-settlement window is a *guaranteed-recoverable* reversal (money still at FW,
   organiser hasn't withdrawn) → fast path. Past it → obligation + attempt. The reversal-vs-owed route
   becomes *predicted*, not discovered on failure.
2. **Optional FW-held refund buffer.** ZUKA may request Flutterwave to delay organiser settlement by a
   short window (T+N) **at the rail** — refunds in that window are always clean reversals. FW holds the
   float, **not ZUKA** → stays non-aggregator. Tunable knob, conservative default.
3. **Exactly-once outbox delivery to FW.** The FW refund call routes through the existing **Outbox +
   pgmq** pattern, not a bare in-transaction fetch — exactly-once even across a crash mid-call, with
   retry + dedupe. Crash-safe money movement.
4. **Chargeback/dispute reconciliation.** Ingest FW chargeback/dispute webhooks into the *same*
   `ticket_refund_ledger` — ZUKA's books match FW even when a buyer disputes via their bank around ZUKA.
   A forced refund is still a refund.
5. **Continuous three-way reconciliation.** ZUKA ledger ↔ FW settlement report ↔ domain events; drift →
   `REFUND_HELD` + alert. Finance-grade, not just a nightly pass.

## 8 · Dormant seams (DRL-gated — reserve, do NOT build)

These are Trust-OS intelligence; **DRL-1 forbids trust scoring / predictions on immature data**
(CLAUDE.md §5, three-axis readiness). Reserve a zero-cost seam only; build later only when DRL/CRL permit.

- **Trust-graded refund reserves** — a new/unproven organiser has a small % of each payout held (at FW)
  as a refund reserve; a CRL-earned organiser settles instantly. Seam: a nullable reserve-bps parameter +
  a hook. No trust computation now.
- **Predictive refund-exposure monitoring** — flagging organisers whose potential refund liability
  exceeds recoverable funds before a cancellation. Seam only.

## 9 · Explicitly out of scope

- **T4 buyer self-service change-of-mind refunds** (Bible Ch 10 Rule 3).
- **Partial refunds** (downgrade / partial-cancellation, pro-rated fees) — every launch trigger is a
  *full* refund; add when a real partial case exists (YAGNI).
- The **organiser-facing surfaces** that *fire* T2/T3 (a "cancel gathering" flow, an "approve refund"
  action) — separate build sessions; this design is the engine they call.
- Building any dormant seam from §8.

## 10 · Triggers wiring

- **T1 — terminal-race** (`confirm_ticket_payment` terminal guard): re-plumbed so its existing
  `REFUND_QUEUED` transition now feeds the reversal-first engine instead of assuming ZUKA-custody. No
  new trigger surface — the existing guard already sets the state.
- **T2 — organiser cancels a gathering** (`cancel_gathering`, organiser-bound): fans out one
  *independent* `queue_ticket_refund` per sold ticket (fault-isolated, §6.6). Organiser authorises the
  cancellation; the engine executes.
- **T3 — organiser authorises a single-ticket refund** (`authorise_ticket_refund`, organiser-bound):
  per-ticket `queue_ticket_refund`.

## 11 · Security / RLS / DPPA

- Every money-moving / state-transition function: `SECURITY DEFINER`, `auth.uid()`-bound where an actor
  applies (never `current_user`), `REVOKE EXECUTE … FROM PUBLIC, anon, authenticated` + service_role or
  organiser-scoped grant only. Buyers can neither trigger nor mark refunds.
- New tables (`ticket_refund_ledger`, any reserve seam): `REVOKE ALL … FROM anon, authenticated,
  service_role`, RLS enable+force, default-deny (the auto-grant trap — a new table still leaks
  `authenticated` SELECT without the explicit REVOKE).
- **DPPA:** the ledger stores refund amounts + references **by reference only** — no raw bank/MoMo
  settlement PII, and no such PII in any `domain_events.payload` (append-only can't honour erasure). Add a
  `ticket_refund_ledger` row to `DPPA_RETENTION_REGISTER.md` at build time (basis = contract).

## 12 · Testing (pgTAP proof-points)

- Exactly-once: two concurrent refund attempts on one ticket → one `REFUNDED`, one no-op (s018 harness).
- Amount integrity: refund amount is the event-store charge; a forged/mismatched amount → `REFUND_HELD`.
- Ledger balances to the penny; an unbalanced row → `REFUND_HELD`, never a partial write.
- Reversal success → `REFUNDED` + `TicketRefundExecuted`; reversal fail → `REFUND_OWED` + `TicketRefundOwed`.
- Fault-isolated mass refund: N tickets, one made to fail → the other N-1 still reach terminal cleanly.
- Reconciliation: ledger-vs-FW divergence → `REFUND_HELD`.
- ACL/RLS: buyer/anon cannot execute any refund fn or read the ledger (effective-ACL asserted, not
  REVOKE-text).

## 13 · Build boundary & open research gates

- **Dark/inert.** Like S084, the engine is built but the paid flag stays OFF; the same counsel gates
  (NPS-Act, ADR-026 Compliance-check) apply. This design *unblocks* the S084 `refund-no-custody` carry by
  defining the mechanics; it does not clear the flag.
- **Depends on S084** (the subaccount split + `organiser_subaccount` table) being present — the engine
  reverses the split it creates.

## 14 · Flutterwave research findings (2026-07-26, zuka-researcher)

Sourced from Flutterwave help-center / blog / dev-community (the `developer.flutterwave.com` reference
pages were unfetchable; endpoint field names remain UNVERIFIED-pending-FW-confirmation). Version note:
v3 is what ZUKA posts today; a *newly created* account is provisioned on **v4** (OAuth, cannot mix with
v3) — refund/split/settlement semantics are similar but confirm v4 field names.

| Gate | Finding | Confidence |
|---|---|---|
| 1 · split refund | Refund is by transaction id (`POST /v3/transactions/{id}/refund`, optional `amount` → partial). **On a split txn FW debits the organiser subaccount/PSA wallet; if its balance is insufficient it AUTO-FALLS-BACK to debiting ZUKA's MAIN wallet** (FW dev-community). So the reversal rarely "fails" — **ZUKA fronts the shortfall.** | Med (community, not spec page) — **confirm in writing** |
| 2 · settlement timing | Uganda: MoMo payouts **instant**, local settlement ~T+1. A settlement-delay knob exists only as **merchant-level Manual Settlement**, which parks funds in a **ZUKA-controlled payout balance = custody** (collides with non-aggregator). **No documented per-subaccount rail-level hold.** | High on timing; Med-Low on the knob |
| 3 · webhooks | FW emits distinguishable **refund** vs **chargeback** webhooks (`verif-hash` auth) — but both are **OFF by default; must ask FW to enable.** Chargeback on a split txn debits **ZUKA's main account**, not the organiser. Payload field names UNVERIFIED. | Med-High |
| 4 · fee on refund | FW **keeps** the ~3% processing fee on refund; **no separate reversal fee.** Which leg eats the un-returned fee on a split refund is **undocumented.** | High on fee-kept; Low on leg |
| extra | **No documented rail idempotency key** for refunds → ZUKA-side exactly-once (tx_ref+refund_ref + lock + ledger) is correct, not a rail guarantee. MoMo refunds are **async, 1–7 days.** Partial refunds supported. | Med |

## 15 · REQUIRED design change + open posture decision (blocks writing-plans)

The research overturns the §3 premise. The spec assumed *reversal fails → `REFUND_OWED` (organiser owes
the **buyer**)*. FW's actual behavior: when the organiser subaccount is empty — **the common case, because
Uganda MoMo settles instantly** — FW **auto-debits ZUKA's main wallet** to fund the refund. So:

- The buyer is made whole **by ZUKA fronting the cash**, and `REFUND_OWED` reframes from *organiser→buyer*
  to **organiser→ZUKA** (ZUKA already paid; the organiser now owes ZUKA). Recover it via the
  **VS-style commission-debt receivable** (an already-counsel-framed ZUKA B2B receivable), or net it
  against the organiser's future ticket settlements.
- **Money-posture flag:** ZUKA's main wallet fronting buyer refunds looks like custody/aggregation
  (SOUL #4 / NPS Act). It may still be defensible as *short-term credit ZUKA extends to the organiser and
  recovers* (the VS commission-debt frame counsel has seen) — **but this is a qualified-Ugandan-counsel
  question, not a build decision.**

**DECISION = X (founder, 2026-07-26): Embrace "ZUKA fronts, then recovers."** Reframes §3/§5:
- On refund, the buyer is made whole by FW (organiser subaccount first, ZUKA main-wallet fallback). The
  ticket reaches **`REFUNDED`** on FW confirmation of the *buyer* refund — buyer is never left waiting.
- **If ZUKA's main wallet was the fallback payer** (subaccount was short — the common MoMo-instant case),
  the fronted amount opens an **organiser→ZUKA refund receivable** recorded on the **VS commission-debt
  rails** (`commission_debt_ledger` / `settle_commission_debt`), *not* a ticket-blocking state. Recovered
  by settlement or netted against the organiser's future ticket proceeds.
- **`REFUND_OWED`** is therefore **superseded as a ticket state** — the "owed" lives in the receivable
  ledger (organiser→ZUKA), not on the ticket. `REFUND_HELD` remains for genuine FW-refund failures
  (MoMo recipient wallet closed/ported, ambiguous status).
- **Rejected Y** (disable the main-wallet fallback): unverified FW even allows it, and it makes the buyer
  wait — worse trust.
- **New counsel gate (sharpens S084 X6):** ZUKA's main wallet fronting buyer refunds must be blessed by
  qualified Ugandan counsel against SOUL #4 / NPS Act — likely defensible as the same short-term ZUKA→
  organiser receivable frame counsel already saw for VS commission debt, but not a build decision.

Also revise: §7.1 window is **narrow** (MoMo instant → fast path is the exception); §7.2 FW-held buffer is
**not a documented capability** (only ZUKA-custody Manual Settlement) — treat as unavailable; §7.4 requires
FW to **enable** refund+chargeback webhooks and reconciles against **ZUKA main-wallet** debits; §5 fee-gap
leg + the main-wallet-fallback debit must be re-derived from the **actual FW refund record**, never assumed.

## 16 · Next step

`writing-plans` is **held** pending the §15 posture decision (X vs Y) — it reshapes the state machine and
ledger the plan would encode. Once decided (and counsel-noted), fold the resolution here, then plan. Build
remains gated behind S084 landing + written FW-support confirmation of the §14 items.
