# Design & Triage — Settlement brain-dump → Phase-2 Vendor Order Fulfilment

> **Date:** 2026-07-06 · **Type:** Brainstorm output (triage decision + design spec)
> **Status:** Design approved (founder, this session). **Not yet built** — money-domain,
> plan-gate pending (see §6).
> **Authority:** Subordinate to SOUL.md + ZukaBibleV4. This spec proposes; the ADR
> process disposes. It does **not** amend the Bible.
> **Provenance:** Deep brainstorm of the externally-produced "Settlement Capability"
> brain-dump pasted 2026-07-06 (captured verbatim in
> `docs/concepts/CONCEPT_Settlement_Capability.md` +
> `CONCEPT_Commercial_And_Operational_Dimensions.md`). Method: triage-then-deep-dive.
> **Anchors:** Vendor Marketplace concept Ch 8 (phases), Ch 9 (money), Ch 3H
> (trackability); S018 commission-debt ledger; S013 offline scanner; Scanner Pro +
> Smart Bucket concepts.

---

## 1. Frame & method

The brain-dump was triaged against what ZUKA already has, then the one surviving
idea was deep-designed. The headline finding: **"Settlement" is not a new
subsystem — it is the fulfilment leg of vendor ordering, which the Vendor
Marketplace concept already phased (Ch 8 Phase 2).** The brain-dump's own
implementation was mostly rule-violating (ZUKA-mediated money, `DECIMAL`,
`events`/`persons`, in-place `UPDATE`, self-approval) or already-solved.

## 2. Triage verdicts

| # | Thread | Verdict | Rationale / home |
|---|--------|---------|------------------|
| 1 | **Settlement Capability** | **ABSORB** into Vendor Marketplace **Phase 2** as *order fulfilment*. Drop wallet, platform-split "Settlement Plan", and all payment states. | ZUKA is blind to buyer→vendor money (Ch 9, NPS Act). The keeper is one mechanism (§3). |
| 2 | **CI/CD "Constitution Pipeline"** | **PARK** as backlog fuel for existing ADR-027 enforcement. Not a product concept, not MVP. | Its drift-detectors assume a metadata substrate that doesn't exist. |
| 3 | **Monetization / economic model** | **REFERENCE-ONLY.** Build nothing. | Already lived in Ch 9 + S018. "Settlement Plans / Policy Engine / Commercial Obligations Ledger" are **dormant** (route third-party money = aggregator risk). Only the Flutterwave *ticket* split is shipped. |
| 4 | **Vendor interaction models** | **ABSORB** into the Ch 3H trackability spectrum. Drop the parallel taxonomy. | Type 1/2/3 (product/service/free) ⊂ fully/partial/untrackable. |

**Net:** the entire brain-dump yields **one buildable mechanism** — the Phase-2
order-fulfilment confirmation (§3). Everything else is absorbed, parked, dropped,
or dormant.

## 3. The extracted mechanism — Phase-2 Vendor Order Fulfilment

### 3.1 Money posture (the constraint everything obeys)
ZUKA **never sits in the buyer→vendor money flow** — not even via a Flutterwave
split (Ch 9, NPS Act 2020). The buyer pays the **vendor's own MoMo directly**,
shown in the listing. ZUKA is **blind to the money** and charges the *vendor* a
separate success-based B2B fee, collected via the S018 commission-lock.

Consequence: **there is no `PAID` state.** ZUKA cannot and must not assert
payment. The brain-dump's `AUTHORIZING → PROCESSING → COMPLETE` states are deleted.

### 3.2 New entities (extend Ch 7; for eventual ADR, not yet canonical)
- **`VendorOrder`** — event-sourced (appends to `domain_events`, ADR-015; the row
  is a projection, never `UPDATE`-d in place). Lives as an **order token in the
  buyer's Smart Bucket** (same bucket as their entry ticket).
- **Scanner Pro `FULFILMENT` capability** — a new capability alongside
  Entry/Vendor/Security in the existing capability model (Scanner Pro concept).
  Time-boxed, context-scoped to the vendor + gathering.

### 3.3 Lifecycle (payment-blind, with the mini kitchen queue)
```
             (vendor accepts & starts)   (vendor)      (vendor scans buyer's order QR)
  PLACED ───────────────▶ PREPARING ───────▶ READY ───────────▶ COLLECTED
    │                                          │                 └ the single tracked event
    ├─▶ REJECTED   (vendor declines: sold out / closing)
    ├─▶ CANCELLED  (buyer, only while still PLACED)
    └─────────────────────────────────────────┴─▶ EXPIRED (READY, uncollected in window)

  Buyer-facing:  "Placed"  →  "Being prepared"  →  "Ready for pickup"  →  (done)
```
- The vendor's **"start preparing" tap is their own payment-risk call** (they've
  seen the MoMo land, or choose to trust) — ZUKA never asserts it.
- **Refunds/cancellations move no in-app money** — any refund is vendor↔buyer
  off-rail; ZUKA records `CANCELLED` only.
- The Ch 3G **in-flight-order rule** protects a queued order if the vendor's
  commission lock trips (the lock blocks the *next* activation, not the current
  queue).

### 3.4 Confirmation mechanic (the reframed "scan-to-settle")
At handover the **vendor scans the buyer's order QR** (Scanner Pro `FULFILMENT`
capability) → `READY → COLLECTED`. This is **vendor-scans-buyer**, deliberately:
reuses the vendor's existing scanner, the staffed device is the trusted party,
and it mirrors the 3-tap-ticket / entry-scan pattern. It is **fulfilment
attestation, not payment confirmation** (ZUKA can't see money).

`COLLECTED` is the **one on-platform signal**: it feeds the forgiving fee accrual
*and* is the anchor for a future review/return (Phase 3). Fraud properties are
sound — the order QR is buyer-specific; a vendor marking `COLLECTED` only
*raises* their own fee, so there's no padding incentive.

### 3.5 Offline behaviour (first-class; the brain-dump punted on this)
| Path | Offline requirement |
|------|---------------------|
| Order **placement** | Online-only. No signal → buyer falls back to in-person = Phase 1 (already built). |
| Status updates (**preparing/ready**) | Online best-effort via Supabase Realtime; tolerate staleness. |
| **Collection scan** | **MUST work offline.** Reuses S013: offline manifest + rotating/signed QR (`qr_token_rotation`) + `offline_scan_log`. `COLLECTED` syncs when signal returns. |

### 3.6 Fee base & anti-gaming (both reuse, no reinvention)
- **Fee base = the in-app *listed* order value** (Σ menu items × listed prices),
  **not** real takings — ZUKA is blind to actual money. Forgiving tiers per Ch 9
  (Tier-0 free → small % → slightly higher %, always inside the anti-drain line).
  Fee is **decoupled** from perfect per-order confirmation (hybrid decision): the
  scan exists for correctness/fraud/reviews; the fee never hangs on it.
- **Anti-gaming = Ch 3H trackability spectrum.** A vendor pushing buyers off-app
  to dodge the tracked fee doesn't escape — they're classified **untrackable** and
  pay the higher per-category upfront surcharge instead. Escape hatch already closed.

### 3.7 Reuse map (what this does NOT rebuild)
```
Smart Bucket            → holds the order token (no new credential store)
Scanner Pro             → FULFILMENT is a new capability, not a new scanner
domain_events (S002)    → the order's event trail (no new event store)
commission_debt_ledger  → the fee accrual/collection surface (S018)
S013 offline scanner    → the offline collection scan
Ch 3D menu templates    → the order's line items
FCM / Realtime          → new-order + status-change notifications
```

## 4. Cut lines
```
MVP (Phase 2):  VendorOrder place→prepare→ready→collect · FULFILMENT scan capability ·
                offline collection scan · forgiving fee on the COLLECTED signal (Tier-0 free)
PHASE 3:        reviews/returns anchored on COLLECTED · queue-length / prep-time estimates
DORMANT:        table delivery (own concept) · settlement plans / policy engine ·
                any ZUKA-mediated money movement · settlement "intelligence" (fraud ML, etc.)
```

## 5. Open questions for the plan-gate
1. **Fee thresholds/percentages** (Ch 9 open call) — founder + `zuka-legal`, inside anti-drain bounds.
2. **`EXPIRED` window** — how long a `READY` order waits before it lapses.
3. **Cancellation policy** — can the buyer cancel once `PREPARING`? (recommend: no.)
4. **DPPA-2019** — `VendorOrder` holds personal + transactional data; reconcile
   erasure posture with `CONCEPT_EventStore_PII_Erasure.md`.
5. **Order-token shape in the Smart Bucket** — confirm the bucket schema carries a
   typed order token vs. a reference.

## 6. Governance & next step (NOT generic writing-plans)
Phase 2 is **money-domain** (`touches_money: true`). Per CLAUDE.md this requires
the **plan-gate**, and it ships as a **session** (S0xx pattern), not a generic
implementation plan:
1. `zuka-legal` sign-off on the vendor-direct flow (NPS Act) + `zuka-security` review.
2. `zuka-reality-checker` confirms Phase 2 (not Phase 1) is the right next build.
3. Draft the session prompt (SOLVE for the schema shape; PACT for the money model)
   with the mandatory plan-gate, the way S018/S019/S020 did.

## Cross-links
- Absorbs: `docs/concepts/CONCEPT_Settlement_Capability.md` (retained as provenance).
- Adjudicates: `docs/concepts/CONCEPT_Commercial_And_Operational_Dimensions.md`.
- Extends: `docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md` §9B (this design,
  written into the concept).
