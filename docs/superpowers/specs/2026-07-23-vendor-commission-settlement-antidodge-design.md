# ZUKA — Design Spec
# Vendor Commission Settlement + Anti-Dodge (Flow 2)

> **Type:** Design Spec (extends `CONCEPT_In_Event_Vendor_Marketplace.md` Ch 9 "Collection"
> + Ch 3G "the commission lock"). A spec, not the Bible; the canonical entities it
> introduces graduate via ADR only if/when ratified for build.
> **Status:** Brainstormed + founder-approved 2026-07-23 (layered-soft Sybil posture,
> both flows kept, saved-number picker). **Not yet planned. Not yet built.**
> **Domain:** money + identity → **plan-gated**: `zuka-security` + `zuka-legal` LEAD
> any implementation (payment_rails / smart_bucket_qr posture). This document is
> design space; the build is a supervised money-domain session, never an auto-promote.
> **Authority:** Subordinate to SOUL.md + ZukaBibleV4. Money posture per NPS Act 2020
> (SOUL red line 4); personal-data posture per DPPA 2019.

---

## 1. The gap this closes (one paragraph)

The vendor commission model has a **built back half and a missing front half.** The
back half exists and is proof-gated: the per-order platform fee **accrues** into the
append-only `commission_debt_ledger` on `COLLECTED` (`fn_vendor_order.sql`, currently
**dormant** — zero-rate, S024 pattern), the gate **lock** reads the balance and blocks
a locked company's listing (`fn_check_in_ticket_vendor_branch.sql` →
`VendorPresenceBlocked`), and the terminal **settlement** is armed and tamper-proof
(`settle_commission_debt(company, payment_ref, amount)` — `service_role`-only,
asserts the confirmed PSP amount covers the outstanding balance, records the PSP
`payment_ref`, flips `fee_cleared → true`, emits `VendorCompanyUnlocked`, instant
unlock). **What does not exist:** any way for a vendor to *initiate* payment of the
accrued balance, any webhook branch that *auto-detects* that payment and calls
`settle_commission_debt`, and any defense against the **new-account dodge** — a vendor
abandoning a debt-carrying company and opening a fresh one to escape the lock.

---

## 2. Scope — decided in brainstorming (2026-07-23)

```
IN
  · Flow 2 = the accrued commission_debt_ledger balance (this spec's whole subject).
  · Both money flows kept SEPARATE:
      Flow 1 (credential fee) rides public.ticket + confirm_ticket_payment  — BUILT.
      Flow 2 (accrued commission) rides the ledger + settle_commission_debt — this spec.
  · The gate lock stays exactly as built (Ch 3G). No change to accrual, lock, or the
    settle terminal — this spec builds the FRONT half that feeds the terminal.
  · Sybil-resistance posture = LAYERED SOFT (see §5).
  · Onboarding fingerprint form collected at FIRST vendor-credential purchase (§4).
  · Two settlement channels (§3): A "Settle now", B "bundle at next purchase".
  · Saved-number picker for the paid-from number (§3.3).

OUT / NOT NOW
  · Turning the per-order accrual rate ON — that is a marketplace Phase-2 money
    decision + rate config, tracked separately; this loop is built ahead of it.
  · Any change that puts ZUKA in the buyer→vendor flow (aggregator — forbidden).
  · Mandatory KYC-at-onboarding for every vendor (disproportionate — §5).
  · Vendor↔vendor, wallet, or any custody. Wallet is frozen.
```

---

## 3. The settlement mechanic (the actual "how a vendor pays")

Both channels land on the **same** proof-gated terminal —
`settle_commission_debt(company, tx_ref, amount)` — via the Flutterwave webhook.
`settle_commission_debt` itself needs **no change**; the net-new work is the
*initiation* and the *webhook routing*.

### 3.1 The one missing primitive — a payment-purpose discriminator

The webhook (`flutterwave-webhook/index.ts`) today assumes every `charge.completed`
is a ticket → it only ever calls `confirm_ticket_payment`. It has no way to know a
payment's *purpose*. We add a **purpose discriminator** carried end-to-end:

```
initiate-flutterwave-payment  →  sets purpose ∈ {ticket, fee_settlement, bundled}
        │                          + the target (ticket_id | vendor_company_id | both)
        │                          into the Flutterwave charge metadata (tx_ref-linked)
        ▼
Flutterwave charge.completed  →  webhook reads purpose from the verified payload
        ▼
webhook branches:
   ticket        → confirm_ticket_payment(tx_ref, …)                 (today)
   fee_settlement→ settle_commission_debt(company, tx_ref, amount)   (NEW)
   bundled       → confirm_ticket_payment(…) AND settle_commission_debt(…)  (NEW, §3.2)
```

Money posture (ADR-026 collection rule): a `fee_settlement` (and the fee portion of a
`bundled`) charge is **ZUKA's own B2B receivable** → POSTed with **no `subaccounts`
key**, settles to ZUKA's main merchant account. Never split to an organiser (that
would be aggregator routing). This is the same rule the credential-fee charge already
obeys, and the same reasoning that makes collecting one's *own* fee legally clean —
ZUKA is the merchant here, not an aggregator of someone else's sale.

### 3.2 Channel A — "Settle now" (active)

```
Vendor taps "Settle balance" (from the lock flag OR the vendor console)
  → initiate-flutterwave-payment(purpose=fee_settlement,
        vendor_company_id, amount = current outstanding balance,
        payer_msisdn = picked number §3.3)
  → Flutterwave STK push to payer_msisdn (PIN prompt on the vendor's handset)
  → charge.completed → webhook → settle_commission_debt(company, tx_ref, amount)
  → trigger flips fee_cleared → true, emits VendorCompanyUnlocked → EVERY team unlocks
    instantly. No appeal queue (Ch 3G "instant unlock is what makes a hard lock fair").
```

### 3.3 Channel B — bundle at next purchase (passive collection)

Closes the Ch 9 "settles against the vendor's next listing" idea, and the dodge it
otherwise invites (a locked vendor who *can't* buy the next credential just walks):

```
Vendor buys the next credential for another event while carrying a balance:
  · At checkout they are NOTIFIED of the outstanding balance and the consequence
    ("Unpaid: your listing will NOT activate at <new event> — you'll be told to pay
     at the gate"). No silent surprise.
  · Checkout total = credential fee + outstanding balance, ONE Flutterwave charge,
    purpose=bundled.
  · webhook confirms the credential ticket AND settles the debt from the same tx_ref:
      - confirm_ticket_payment(tx_ref, …)  for the credential-fee portion
      - settle_commission_debt(company, tx_ref, fee_portion_amount)  for the balance
    p_amount_ugx passed to settle = the DEBT portion only (it asserts ≥ outstanding).
```

> Interaction with the ledger's global `payment_ref` UNIQUE index: one `tx_ref` maps
> to exactly one settlement row. In `bundled`, the same `tx_ref` proves *both* the
> ticket confirm and the one ledger settlement — no collision (the ticket confirm
> writes to `ticket`, not the ledger). The webhook must be idempotent across a
> partial-failure retry (confirm succeeds, settle 5xx): both underlying RPCs are
> already idempotent on their own keys (`confirm_ticket_payment` on `tx_ref`,
> `settle_commission_debt` replay-safe on `payment_ref`), so a full webhook retry is
> safe. **This ordering/idempotency is a `zuka-security` review item.**

### 3.4 The paid-from number — saved-number picker (founder addition)

The STK push needs a target number; that number is also our sharpest anti-dodge
signal (§5). At settle time the vendor gets a **picker**, not a bare box:

```
[ Primary registered number ]        ← default-selected (from the §4 form)
[ Secondary registered numbers ]     ← the 2–4 from the form
[ Frequently-used numbers ]          ← any paid-from msisdn seen 3+ times, not registered
[ Pay from a different number →  ]   ← always-present free entry (the override)
```

Rules:
- **Pre-fill, allow override.** Never enforce "pay only from a registered number" —
  a vendor whose registered line is out of float must still be able to clear the
  debt from any wallet (anti-drain, Vol 23). A non-match is not a block.
- **Signal, never proof.** The settlement *proof* is the PSP `tx_ref` + confirmed
  amount (the webhook). The paid-from number is *auxiliary identity metadata*.
- **The "3+ used" threshold does triple duty:** convenience suggestion · fingerprint
  promotion (a habitually-used undeclared number is a real wallet → folded into the
  fingerprint set, §5) · data-minimization (a one-off number never becomes a stored
  suggestion).
- **Dedupe + mask.** A number both registered and frequently-used shows once, labeled
  by strongest status; digits masked in the list (`077 ••• 456`) — third-party lines,
  phone held in a crowd.
- **Day-one empty state.** First settlement has no usage history → the picker collapses
  cleanly to registered numbers + "different number". The frequently-used group must
  not render as broken when empty.

Storage separation: the paid-from number is an **identity signal → lives in the
fingerprint record (§4), not in the append-only receivable ledger.** The ledger keeps
`payment_ref` as its money proof; the settlement event references the fingerprint.
Two concerns, two homes.

---

## 4. The onboarding fingerprint form (collected at first credential purchase)

The natural moment a vendor first pays ZUKA is also the natural moment to capture the
identity a debt will stick to. A new durable record on the **VendorCompany** (which
already owns the debt ledger, Ch 3G):

```
VendorPaymentProfile (proposed; keyed to vendor_company_id)
  · commission_payment_method    (how ZUKA's fee is collected — MoMo network/channel)
  · account_holder_name(s)       (the business / owner names)
  · primary_msisdn               + its registered MoMo name        (required)
  · secondary_msisdn[2..4]       each + its registered MoMo name    (optional)
  · fingerprint number-set       (normalized msisdns: declared ∪ payment-verified §3.4)
  · consent + purpose + captured_at  (DPPA — see below)
```

**DPPA-2019 (design-in from the first form, not bolted on):**
- Secondary MoMo numbers *with registered names* are the **personal data of people who
  are not ZUKA users** (the relative whose line it is). The vendor attests on their
  behalf → the consent surface must state this.
- **Purpose must explicitly include "settlement AND fraud / dodge detection,"** or the
  §5 cross-company matching + the §3.4 silent fingerprint promotion are purpose creep.
- Retention posture stated (how long fingerprint numbers persist after a debt clears /
  a company goes dormant). Numbers surface as suggestions only at the 3+ threshold, so
  one-offs self-minimize; explicit retention still required.
- This is a **`zuka-legal` gate item** before any build.

---

## 5. Anti-dodge — the Sybil-resistance posture (LAYERED SOFT, approved)

The lock only has teeth if a debt sticks to a **real-world identity**, not an account.
Three layers, cheapest first, KYC held in reserve:

```
LAYER 1 — MoMo-number fingerprint (the default gate)
  · At NEW company creation AND at each credential purchase, normalize the provided
    msisdns and match against the fingerprint set of any company carrying an unsettled
    ledger balance (or recently locked).
  · HARD key = the number (exact, normalized). Uganda's mandatory SIM/MoMo
    registration ties a number to a national ID at the telco, so a number is already a
    proxy for a verified person.
  · Registered NAME = soft corroborator ONLY. Never a hard block on a name match
    (fuzzy spelling / aliases → false positives that would wrongly block an honest new
    vendor, violating Ch 3G proportionality "a vendor is also a Person").
  · The §3.4 paid-from number is the SHARPEST input: payment-verified (money moved
    through it), and a paid-from number appearing on a DIFFERENT debt-carrying company
    is a near-certain "same operator, two accounts" signal.

LAYER 2 — reputation-from-zero (the passive economic deterrent, mostly already built)
  · Rating travels with the VendorCompany (Ch 5d); a dodger's fresh account starts at
    zero reputation and history. At good events organisers/attendees prefer rated
    vendors. When the accrued debt is small + forgiving (Tier-0 free, small %), the
    reputation reset can already cost more than the debt.
  · Strongest lever = make the LEGITIMATE identity valuable, not make escape
    technically impossible.

LAYER 3 — Smile Identity KYC (in the locked stack) — TRIGGERED, not universal
  · Verify the national ID behind the VendorCompany. A new account with the same person
    behind it is then detectable no matter how many SIMs are burned.
  · Held in RESERVE: triggered ONLY when a Layer-1 cross-company number match fires OR a
    debt crosses a threshold — NOT imposed on every micro-vendor at first purchase
    (that friction + DPPA weight is disproportionate for a skewer-seller).
```

**Accepted residual (founder-acknowledged):** a determined dodger using a fresh SIM /
an unrelated person's line defeats Layer 1 and stays technically possible under the
soft posture — bounded by the Layer-2 reputation cost and the small forgiving debt,
and escalated to Layer-3 KYC only on a triggering signal. This is a deliberate
proportionality choice, not an oversight.

**The behaviour at the gate is unchanged (built):** a locked company's team scan →
presence does NOT activate → the phone shows "Listing locked. <Company> has an
unsettled platform fee of UGX X. Settle to go live." → Channel A settles it → instant
unlock. This spec only adds the *matching* that makes a NEW account inherit / be
flagged for the old debt, and the *payment paths* that clear it.

---

## 6. What gets built (sub-projects, phased, all plan-gated)

```
COUNSEL GATE (founder action, gates the build rows)
  vendor-settlement-counsel-dppa-clearance — qualified Ugandan counsel on:
    (a) collecting third-party MoMo registered names under DPPA (consent/purpose/
        retention), (b) the Smile Identity KYC-on-trigger lawful basis, (c) confirming
        the STK-push collection of ZUKA's OWN B2B receivable is not aggregator activity.

BACKEND / SECURITY
  VS-1 vendor-payment-profile-fingerprint-schema (S) — VendorPaymentProfile table +
     DPPA consent/purpose/retention + normalized fingerprint number-set. Foundation.
  VS-2 vendor-commission-settle-fronthalf (S) — the purpose discriminator in
     initiate-flutterwave-payment (fee_settlement + bundled, no-subaccounts) + the
     webhook branch routing to settle_commission_debt (+ the bundled ordering/
     idempotency §3.2). Money-domain; zuka-security + zuka-legal LEAD.
  VS-3 vendor-sybil-fingerprint-match-engine (S) — cross-company matching at company-
     create / credential-purchase + paid-from cross-check + 3+ promotion + the
     triggered Smile Identity escalation hook. Security-domain LEADS. Needs VS-1.

CLIENT
  VS-4 vendor-settle-debt-client (F) — the "Settle balance" flow: saved-number picker
     (§3.3) + STK handoff + the at-next-purchase outstanding-balance notification
     (§3.3 Channel B). Needs VS-2 + VS-1. flutter_client verify + zuka-security (money).
```

Dependency order: **counsel → VS-1 → {VS-2, VS-3} → VS-4.** The loop is most *valuable*
once the per-order accrual rate is turned on (marketplace Phase 2), but VS-1…VS-4 are
the foundation and can be built ahead of that switch. (VS = "Vendor Settlement"; this
is NOT vendor sub-project E "paid plans".)

---

## 7. Constitutional / posture checklist

```
· NPS Act 2020 — ZUKA never touches buyer→vendor money. All charges here collect
  ZUKA's OWN B2B receivable to ZUKA's merchant account (no subaccounts). Legally clean.
· ADR-015 append-only — ledger unchanged; settlement is an appended row, status is a
  projection. No in-place UPDATE.
· ADR-026 collection rule — fee/bundled charges carry no organiser subaccount.
· DPPA-2019 — third-party MoMo-name consent + purpose(incl. fraud detection) +
  retention, designed into the §4 form. zuka-legal gate.
· Ch 3G proportionality — restrict only the vendor domain; a vendor is also a Person;
  instant unlock on settle; name is soft-signal only; no universal KYC wall.
· Vol 23 anti-drain — forgiving fee; never block settling from any wallet; KYC is
  triggered, not universal.
· settle_commission_debt is UNCHANGED — its R018-F1 proof assert (amount ≥ outstanding,
  PSP ref required, cross-company ref refused) is the tamper-proof terminal all paths
  land on.
```

---

## 8. Open questions (resolve at plan-gate, with zuka-security / zuka-legal)

```
1. bundled webhook (§3.2): exact ordering + idempotency across partial-failure retry
   — confirm both-RPC path is replay-safe end to end. (zuka-security)
2. Smile Identity trigger threshold (§5 L3): what debt amount / what match strength
   fires KYC. (zuka-security + founder)
3. Fingerprint retention window after debt clears / company dormant (§4). (zuka-legal)
4. "recently locked" definition for L1 matching (§5) — how long a cleared company's
   fingerprint still participates in the debt-carrier match set.
5. STK-push failure UX (§3.2/§3.4): mistyped/declined/timeout — surfaced as retry;
   no charge = no settlement (self-correcting), but confirm the vendor-facing states.
6. Does E2's fee_settlement initiation reuse initiate-flutterwave-payment or warrant a
   sibling edge function? (keep the vendor-exclusion trip-wire intact either way)
```

---

> **Vendor Commission Settlement + Anti-Dodge — Design Spec, 2026-07-23**
> The back half was built and armed; this is the front half. A vendor pays their own
> B2B fee to ZUKA's own account, ZUKA auto-detects it via the webhook and the
> proof-gated terminal, and the debt sticks to a real identity — softly by MoMo
> fingerprint, passively by reputation, and hard by KYC only when someone tells on
> themselves. Never in the buyer→vendor flow. Never a universal wall.
