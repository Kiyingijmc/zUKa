# Flutterwave Payment Process — Consolidated Question Pack

```
Status:   ACTIVE outreach document (founder-executed — support will only talk to
          the account holder)
Created:  2026-08-01
Audience: Flutterwave support / Uganda office (+256 31 5100400) and, where
          flagged, Flutterwave enterprise account management
Rule:     Ask IN WRITING, get answers IN WRITING (email/ticket, not phone-only).
          A phone answer is a lead, not a fact — every gate below unlocks only
          on a written answer that names ZUKA's actual account.
```

**Why this exists.** ZUKA's entire payment architecture hangs on a small set of
Flutterwave facts that public documentation does not settle. They are scattered
across the refund-engine spec (§14), `CONCEPT_Refund_Protection_Toggle` (§4b/§6),
the sandbox runbook (`FLUTTERWAVE_SANDBOX_SETUP.md`), and five backlog rows. This
pack consolidates every open question in one place, ordered by theme, each with
its context and what the answer decides.

**Account context to give support up front** (it explains the anomalies): the
account was created 2026-07-26; signup was initially entered through a
Nigeria-scoped funnel (CAC company-type options), so the account may be
mis-provisioned; the dashboard offered only v4 credentials (Client ID / Client
Secret / Encryption Key), no `FLWSECK_TEST-` static key. ZUKA's integration is
v3, Uganda, UGX, mobile money (MTN + Airtel), server-to-server hosted checkout.

---

## Already verified — do NOT re-ask as open questions

Verified 2026-07-31 against Flutterwave's own v3 docs (split-payments page,
create-subaccount API reference, settlements docs, settlement-schedule and
manual-settlements support articles). Ask support only to **confirm these apply
to ZUKA's account**, not to explain them:

- The create-subaccount API has **no settlement-timing parameters** — only bank
  details, `split_type`/`split_value`, contacts, and metadata.
- Uganda settlement cycle is **fixed T+1 local / T+5 international**; no
  documented merchant-level configurability.
- **"Manual settlements" is a merchant-wide dashboard toggle** ("Settle to my
  payout balance") that parks ALL incoming funds in the merchant's payout
  balance. For ZUKA that is the aggregator posture in one click — it will
  **never** be enabled on the ticket-collecting account, and no question below
  should be answered by support suggesting it.
- v3 refunds are by transaction id (`POST /v3/transactions/{id}/refund`),
  partial refunds supported, MoMo refunds async (1–7 days), no documented
  rail-side idempotency key.

---

## Part A — Account & API version (blocks everything else)

**A1. Can this account issue v3 API keys (`FLWPUBK_TEST-`/`FLWSECK_TEST-` and
their live equivalents)?** If not, why is it v4-only — and can it be
re-provisioned, given the Nigeria-funnel signup?
*Context:* the entire codebase is v3 (static bearer, `/v3/payments`,
`/v3/transactions/{id}/verify`, `verif-hash` webhook). Flutterwave's own blog
says v3 has "no plans to deprecate" and the v4 announcement's "Switch to v4 Live
API Keys" button implies accounts hold both key sets. A v4-only account forces a
premature money-path migration (`flutterwave-v4-migration-oauth`) onto a public
beta with **no hosted checkout**.
*Decides:* Path A (use v3, zero code change — strongly preferred) vs Path B
(v4 migration before any transaction is possible).
*Gate for:* `flutterwave-v3-key-issuance-support-ask`,
`flutterwave-sandbox-acquire-test-keys`, and transitively VS-4 + VS-2b.

**A2. Are test-mode keys issued without full business verification/KYC?** If KYC
gates even test keys, what exactly is required for an unincorporated Ugandan
founder (entity registration is in progress)?
*Context:* the sandbox runbook stalls at step 1 if test keys are KYC-gated.
*Decides:* whether sandbox work proceeds now or becomes a post-incorporation task.

**A3. When v4 hosted checkout ships, will it support the payment-link /
hosted-collection flow for Uganda mobile money?** Is there a timeline?
*Context:* ZUKA's anti-phishing posture (ADR-034 §7.2) requires the MoMo PIN to
be entered on a hosted page in the external browser (or the telco's own STK
prompt) — never inside ZUKA's app chrome. v4 currently cannot express that.
*Decides:* whether a future v4 migration is ever viable for the ticket path.

**A4. What are the current processing fees for Uganda mobile-money collections
(MTN and Airtel, UGX), for our account?** Percentage, caps, VAT treatment, and
whether fees differ on split transactions.
*Context:* the commission arithmetic and the refund fee-gap accounting
(refund spec §5) both need the real number, not the assumed ~3%.

---

## Part B — Webhooks (gates the first sandbox transaction)

**B1. Which signature header does a 2026-created account send on webhooks:
`verif-hash` (secret echoed verbatim) or `flutterwave-signature`
(HMAC-SHA256 of the raw body)? Or both?**
*Context:* `verify.ts` implements only the `verif-hash` string compare. If only
the HMAC header arrives, every webhook is rejected 401 (fail-closed — loud, but
the whole flow is dead until an HMAC branch is added).
*Decides:* whether `verify.ts` needs the HMAC branch before the first sandbox
transaction. (The first webhook's logged headers will also answer this
empirically — ask anyway, for the written record.)

**B2. Are `refund.completed` / refund-status and chargeback/dispute webhooks OFF
by default, and what is the enablement process for our account?**
*Context:* refund spec §14 item 3 found both are off-by-default and must be
requested. R4 (chargeback ingestion + three-way reconciliation) is blocked on
this.
*Decides:* refund-engine R4 start.
*Gate for:* `flutterwave-refund-mechanics-research` item 3.

**B3. Provide (or point to) the exact payload schemas — field names and types —
for: `charge.completed` on a Uganda MoMo charge, the refund webhook, and the
chargeback/dispute webhook, as they arrive for a v3 account today.**
*Context:* `parseChargeCompletedPayload` carries a standing FIELD-NAMES-
UNVERIFIED flag; it was written against documented shape, never an observed one.
*Decides:* striking the UNVERIFIED flag; R4 payload contract.

---

## Part C — Split payments & subaccounts (the ADR-026 Alt-A rail)

**C1. Does the split/subaccount mechanism work on Uganda mobile-money
collections (MTN/Airtel, UGX)?** Any UG-specific restrictions vs the
Nigeria-documented behaviour?
*Context:* the S084 organiser-direct subaccount split — ZUKA's non-aggregator
posture — assumes splits work on the MoMo rail ZUKA actually uses.
*Decides:* whether ADR-026 Alt-A is buildable as designed.

**C2. Can a subaccount settle to a mobile-money wallet, or only to a bank
account, in Uganda?** What onboarding details/KYC does an organiser need to
supply to become a subaccount?
*Context:* Kampala organisers are MoMo-first; many have no business bank
account. The create-subaccount API asks for `account_bank` + `account_number` —
unclear whether a MoMo wallet qualifies in UG.
*Decides:* organiser onboarding friction for paid ticketing; the shape of the
`organiser_subaccount` table (S084).

**C3. On a split transaction, when does each leg settle?** Does the subaccount
leg follow the same T+1 as the main account? Is there ANY difference in timing
between ZUKA's platform-fee leg and the organiser's leg?
*Context:* refund spec §14 item 2 — the pre-settlement fast path (pro-feature 1)
only exists if there is a window before the organiser leg settles. Uganda MoMo
research says payouts are near-instant, making fronting the default; confirm.
*Decides:* how often refunds can reverse un-settled money vs ZUKA fronting.

**C4. Is there ANY arrangement — enterprise account management, risk-profile
override, marketplace product — under which the settlement of a specific
subaccount's funds can be held/delayed until a merchant-defined release event
(e.g. "after the event date"), with the float remaining at Flutterwave?**
If yes: eligibility, volume thresholds, terms, and whether the release trigger
can be API-driven.
*Context:* the public v3 surface has no such control (verified 2026-07-31). An
earlier third-party summary claimed enterprise arrangements exist; the docs are
silent, not negative. This is the single question that decides whether the
founder's EXPRESS vs STANDARD payout product
(`organiser-payout-speed-express-standard`) can exist as a rail feature —
mechanism (b) in `CONCEPT_Refund_Protection_Toggle` — or whether ZUKA stays on
posture X permanently. **ZUKA cannot and will not hold the funds itself**
(NPS Act 2020 posture); the hold is only acceptable if the money rests at
Flutterwave.
*Decides:* mechanism (b) vs (c); the entire STANDARD payout mode.

> **2026-08-07 — PARTIAL answer received, question NOT closed.** Flutterwave
> Instagram Business Chat (tier-1 support, "~S.J", 07:11, 10-min auto-close) replied
> to the founder's framing of the payout-hold idea: *"Flutterwave for Business does
> not currently offer an escrow service where funds are held pending approval from
> the merchant's end"* — then pointed to the Split Payments and Manual Settlements
> pages, both already fetched and verified 2026-07-31 (see "Already verified"
> above). This is a real but weak negative signal against mechanism (b) as a
> *standard* product; it does **not** address the actual ask — an
> enterprise/risk-profile arrangement — which a tier-1 script-following agent isn't
> positioned to confirm or deny. **Do not treat C4 as answered.** Follow-up: ask to
> be escalated to account/enterprise management and resend the concise pasteable
> question below verbatim, explicitly requesting a written answer on enterprise
> arrangements specifically (not the standard product).

> **Concise version, ready to paste into an email/ticket:** "Does Flutterwave
> support delaying settlement of a specific subaccount's funds until a
> merchant-triggered release event, with the money remaining in Flutterwave's
> custody (not ours) until then? Context: we split ticket revenue to
> event-organiser subaccounts and want some organisers' payouts held until
> after the event date rather than released on the standard T+1 cycle, without
> our platform account ever taking custody. Is this available — e.g. via an
> enterprise/risk-profile arrangement — and if so, what are the eligibility
> terms, and is the release trigger controllable via API?"

> **2026-08-07 — Escalation reply drafted and sent** in the same Instagram
> thread, naming what the tier-1 answer missed and asking for (1) escalation
> to account/enterprise management and (2) a written email answer for the
> record:
>
> > Hi S.J, thank you for the quick reply — and for confirming there's no
> > escrow-style hold with merchant approval built into the standard product.
> > That's useful.
> >
> > I want to flag that my question was actually a bit more specific than the
> > escrow/Split Payments/Manual Settlements case, so I don't think it's fully
> > answered yet. To restate it precisely:
> >
> > **Does Flutterwave support delaying settlement of a specific subaccount's
> > funds until a merchant-triggered release event, with the money remaining
> > in Flutterwave's custody (not ours) until then?**
> >
> > Context: we split ticket revenue to event-organiser subaccounts via Split
> > Payments, and for some events we'd like the organiser's payout held until
> > after the event date rather than released on the standard T+1 cycle —
> > without our own platform account ever taking custody of that money. I
> > understand this isn't available as a standard Split Payments or Manual
> > Settlements feature. My question is specifically: **is there any
> > enterprise account management or risk-profile arrangement under which
> > this kind of per-subaccount hold is possible** — even as a
> > custom/negotiated setup — and if so, what are the eligibility terms, and
> > can the release trigger be controlled via API?
> >
> > Since this is a structural question for how we build our payout product,
> > could you escalate this to account management or the enterprise team, and
> > send the answer by email so I have it in writing for our records? Happy
> > to provide our account details/business name on that thread.
> >
> > Thank you again for your help.
>
> **Status: awaiting reply.** Update this entry with Flutterwave's response
> when it lands (or with a note if the thread auto-closes without an
> escalation, per the pack's 10-minute auto-close pattern already observed
> once — in which case the next move is a direct email to Flutterwave Uganda
> support rather than continuing on Instagram).

**C5. Who is merchant of record on a split transaction under Flutterwave's
terms — the platform (ZUKA), the subaccount holder (organiser), or
Flutterwave?**
*Context:* dossier CL-NPS-09 Q1 (BLOCKS-LAUNCH) asks this of Ugandan counsel;
Flutterwave's own contractual characterisation is an input counsel needs.
*Decides:* input to CL-NPS-08/09 counsel rulings; EFRIS receipt issuer.

---

## Part D — Refunds on split transactions (gates the refund engine R2)

These four were researched from community sources 2026-07-26 (refund spec §14)
and drove the locked posture X. Each needs **written confirmation** — the
engine's money-safety invariants reconcile against these behaviours.

**D1. When `POST /v3/transactions/{id}/refund` is called on a SPLIT
transaction, which balance is debited?** Confirm: the subaccount leg is debited
first, and if the subaccount balance is insufficient, Flutterwave
**auto-falls-back to debiting the platform's (ZUKA's) main wallet** for the
shortfall. Is that fallback configurable or suppressible?
*Context:* this community-sourced behaviour is the load-bearing fact behind
posture X ("ZUKA fronts, then recovers"). If wrong in either direction, the
engine's §3/§5 mechanics change.
*Decides:* refund-engine R2 build; the organiser→ZUKA receivable trigger.

**D2. On a refund, is the original processing fee returned to any party, or
kept by Flutterwave?** On a split refund, which leg bears the un-returned fee —
main account, subaccount, pro-rata?
*Context:* §14 item 4 — fee-kept is high-confidence, the leg is undocumented.
ZUKA's fee rule (buyer always whole; organiser bears the gap; ZUKA returns its
own platform-fee leg) needs the rail's actual arithmetic.
*Decides:* the §5 fee-gap accounting; receivable amounts.

**D3. What are the refund status states and timing for Uganda MoMo refunds**
(research says async, 1–7 days)? Is there a terminal "refund failed" state, and
what happens then?
*Decides:* the `REFUND_HELD` escalation windows; reconciliation sweep cadence.

**D4. Is there any idempotency mechanism on the refund endpoint** (header, key,
or dedupe by reference)? If we retry a refund call after a timeout, can it
double-refund?
*Context:* §14 found no documented rail-side idempotency; ZUKA implements its
own exactly-once (lock + ledger + unique `refund_ref`). Confirm the rail cannot
double-execute a retried call.
*Decides:* whether ZUKA's exactly-once discipline is belt-and-braces or the
only guard.

**D5. Can a partial refund be issued against a split transaction**, and how is
the partial amount apportioned across legs?
*Decides:* future partial-refund support (currently OUT of scope, but the
answer is cheap to collect now).

---

## Part E — Chargebacks & disputes

**E1. On a chargeback against a split transaction, which account is debited?**
Community sources say the **platform's main account**, not the subaccount —
confirm, and state whether the platform can contractually pass the debit to the
subaccount holder.
*Context:* if true, every organiser chargeback is a ZUKA-fronted cost from day
one — it feeds the CL-LDS-03 loss-allocation counsel question and the organiser
agreement (LDS-O tranche).
*Decides:* chargeback loss-allocation clauses; R4 reconciliation.

**E2. What is the dispute/chargeback flow for Uganda MoMo specifically** —
do MoMo disputes even exist in the card-style chargeback sense, what evidence
windows apply, and what webhooks fire at each stage?
*Decides:* whether R4's chargeback ingestion is a real UG surface or
card-only.

---

## Part F — Direct mobile-money charge / STK push (gates VS-4)

**F1. On v3, does the account support a DIRECT mobile-money charge to a
customer-submitted number** (server-initiated STK/USSD prompt on the payer's
handset), as distinct from hosted checkout? For MTN Uganda and Airtel Uganda?
*Context:* VS-4 (`vendor-fee-direct-stk-activation`) arms the dormant
`payment_verified` anti-dodge promotion, which is only trustworthy if the
charged number is **the number ZUKA submitted** — a PSP-attested payer.
*Decides:* VS-4 buildability on v3; whether it must wait for the v4 direct
charge (`POST /payment-methods`, `type: mobile_money`).

**F2. In the charge-completed/verify response for a direct MoMo charge, is the
actual debited MSISDN returned, and is it guaranteed to be the submitted
number** (i.e. can the payer approve from a different wallet)?
*Context:* if the payer can substitute a wallet, `payment_verified` promotion
must bind to the returned MSISDN, not the submitted one — or not promote at all.
*Decides:* the exact promotion rule in the anti-dodge engine.

**F3. Does test mode simulate direct MoMo STK flows** (auto-approve, failure
cases), or is direct charge only testable live?
*Decides:* whether VS-4 can be verified in the sandbox at all.

---

## Part G — Settlement configuration (confirm-only)

**G1. Confirm for our account: settlement is T+1 (local UG) with no
per-subaccount configurability on the standard product** — and that nothing
about our account (Nigeria-funnel provisioning) changes the UG schedule.

**G2. Does Flutterwave apply rolling reserves or risk holds to new accounts in
Uganda** (events/ticketing MCC)? At what thresholds, and are they lifted on
history?
*Context:* an undisclosed reserve would silently break the refund engine's
settlement-timing assumptions and the organiser payout promise.

**G3. Confirm that enabling "Manual settlements" affects the ENTIRE merchant
account** (all inflows to the payout balance) and cannot be scoped to specific
transactions or subaccounts.
*Context:* verified from docs; confirm-only, because the answer being "actually
it can be scoped" would reopen C4 favourably.

---

## Priority order (if support answers only three things)

| Rank | Question | Why first |
|---|---|---|
| 1 | **A1** (v3 keys) | Every other test, webhook capture, and build is dead until keys exist that the codebase can use. |
| 2 | **D1 + D2** (split-refund debit path + fee leg) | Posture X — the locked refund architecture — is built on a community-sourced answer; it must become a written one before R2 code exists. |
| 3 | **C4** (enterprise per-subaccount hold — see concise pasteable version under C4) | Decides whether the EXPRESS/STANDARD organiser payout product exists as a rail feature or dies; every other path around it is either custody (forbidden) or posture X (already covered). |

Then B1–B3 (unblocks the first sandbox transaction proof), C1–C2 (S084
buildability), F1–F3 (VS-4), E1–E2, G1–G3.

## What NO answer changes

- `paidTicketingEnabled` stays `false` — that is a **counsel** gate (CL-NPS-01/
  09, ADR-026 compliance checks), not a Flutterwave gate.
- ZUKA never holds buyer→organiser funds. If support's suggested solution to any
  question is "enable manual settlements" or "collect to your balance and pay
  out", the answer is recorded and **not adopted** (ADR-026 Alt B, rejected).
- Vendor order money stays vendor-direct (pay-at-booth); nothing here touches it.

## Bookkeeping

Answers land in: `flutterwave-refund-mechanics-research` (D/B items) ·
`flutterwave-v3-key-issuance-support-ask` (A1) ·
`flutterwave-sandbox-acquire-test-keys` (A2, B1) ·
`organiser-payout-speed-express-standard` (C4) ·
`vendor-fee-direct-stk-activation` (F1–F3) · dossier CL-NPS-08/09 + CL-LDS-03
(C5, E1) — update the row / matter with the written answer and date, then strike
the corresponding question here with a dated note. Sources for the pre-verified
section: `CONCEPT_Refund_Protection_Toggle.md` §4b ·
`docs/superpowers/specs/2026-07-26-zuka-refund-engine-design.md` §14 ·
`docs/ops/FLUTTERWAVE_SANDBOX_SETUP.md`.

---

*Operational outreach document. Contains no legal conclusions; C5/E1 answers are
inputs to qualified Ugandan counsel via the clearance dossier.*
