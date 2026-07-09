# ZUKA — Concept Document
# Secondary Ticket Marketplace: Verified Ownership Exchange

> **Type:** Feature Concept (commercial / ticketing + payment-rails) · **Tier:** 2
> **Status:** **Proposed.** Concept-capture with an explicit MVP cut-line. The
> free ownership-transfer slice is near-buildable (reuses V4's existing transfer
> engine); the **paid** marketplace is **dormant** behind an ADR + `zuka-legal`.
> **Authority:** Subordinate to ZukaBibleV4 and SOUL.md. A concept does not amend
> the Bible; it proposes, the ADR process disposes.
> **Provenance:** Founder-directed brainstorm, 2026-07-09 (Ying). Consolidated from
> a pasted "platform-managed secondary marketplace" design, reconciled against the
> constitution in this session (`superpowers:brainstorming`). Design record:
> `docs/superpowers/specs/2026-07-09-secondary-ticket-marketplace-design.md` (this
> concept is the canonical home; the spec is the brainstorm trail).
> **Reviews required before ANY build:** the money slice is `payment_rails` —
> `zuka-legal` + `zuka-security` lead (careful + freeze `payments/`), then
> `zuka-reality-checker`. The free-transfer MVP slice is `ticketing` —
> `zuka-backend` + `zuka-tester`, `zuka-reviewer` on the schema change.
> **Shared entities (referenced, never redefined here):** the ticket lifecycle +
> QR token + provenance doctrine (owner: **Bible Vol 14**, `14_Ticketing_Commerce.md`);
> Scanner Pro (`CONCEPT_Scanner_Pro_Capability_Model.md`); Smart Bucket
> (`CONCEPT_Smart_Bucket_Reconciliation.md`); the money-posture ruling + payment-blind
> fulfilment (`CONCEPT_Settlement_Capability.md` → Vendor Marketplace §9B); the
> append-only ownership chain (ADR-015); PII-by-reference in events
> (`CONCEPT_EventStore_PII_Erasure.md`).

---

## 1. The idea in one paragraph

A **platform-managed secondary marketplace** that lets ticket ownership move safely
after the initial sale, under organizer control. The thesis:

> **ZUKA never resells screenshots or QR codes; it transfers verified digital
> ownership.**

A seller never shares a screenshot, sends a QR image, or exchanges money directly
with a buyer. Instead ownership is reassigned inside ZUKA, a fresh access
credential is issued, the previous credential is permanently revoked, and (when the
paid path is eventually activated) money moves **seller-direct**, never through a
ZUKA-held account. Every transfer is permanently recorded as an immutable chain.
This removes the fraud vectors of social-media/WhatsApp resale without ZUKA
becoming a payment aggregator.

---

## 2. Constitutional status & the one hard collision (read before referencing anything below)

The proposal's **core mechanic is already ZUKA canon** — it invents almost nothing.
Its one genuinely new-and-dangerous element is **paid** resale, which collides with
the money posture. Both facts are established here so nothing below drifts.

### 2a · What already exists (reuse-first — do not re-invent)

| Proposal claim | Already in the constitution |
|---|---|
| Tickets are digital assets with persistent identity | Vol 14 Ch 1 (Provenance Doctrine) + Ch 3 (lifecycle) |
| Ownership transfers, not copies | Vol 14 Ch 3: `ISSUED → TRANSFERRING → ISSUED (new owner)` |
| New QR each transfer; previous QR permanently invalid | Vol 14 Ch 4: token rotated on every significant state change, invalidated on escrow, nulled after check-in |
| No screenshots / external tickets enter the system | Vol 14 Ch 1: origin-constraint trigger — "the bucket cannot be poisoned" |
| Immutable ownership chain | ADR-015 append-only Event Store; `TicketTransferInitiated` / `TicketTransferCompleted` events already defined (Vol 14 Ch, event catalogue) |
| Scanner validates only the latest active credential | Scanner Pro model + Vol 14 Ch 6 (session binding) |
| Smart Bucket holds the current credential; change → regen + revoke | Vol 14 Ch 5 (Smart Bucket QR) |

The transfer engine, the QR regeneration, the revocation of old credentials, and
the audit chain are **already built or specified**. This concept adds **policy,
market, and allocation on top of that engine** — not a new QR system.

### 2b · The hard collision: paid resale vs. money posture

The original design said *"Payment is processed by ZUKA"* and *"Settlement OS
automates payouts."* That is **escrow / hold-and-payout** behaviour — ZUKA holding
a seller's proceeds and disbursing them. It collides head-on with:

- **SOUL red line 4 / CLAUDE.md money posture:** ZUKA is **not** a payment
  aggregator; **vendor order money is vendor-direct**; the **wallet is frozen**
  pending NPS Act 2020 clearance.
- The **already-adjudicated** `CONCEPT_Settlement_Capability` ruling, where
  wallet / platform-split / payment-holding were **dropped** for exactly this
  reason.

**Resolution (this session):** the dormant paid path is reframed to the one money
pattern the Bible already blesses — **seller-direct settlement** (§5, Phase 2).
The escrow framing is **rejected**; see §7. Even so, the paid path stays **dormant**
until a formal ADR (candidate **ADR-029**) + a `zuka-legal` money-routing review.

---

## 3. The MVP cut-line — *the money engine is the wall*

Everything **money-free** and reusing the existing transfer engine is buildable now;
**everything that moves money, prices a ticket, or runs a market is dormant.** The
line is drawn exactly at the constitutional fault line.

```
  BUILDABLE NOW (MVP)                    │  DORMANT (Proposed — ADR + legal gated)
  ─────────────────────────────────────┼──────────────────────────────────────────
  organizer transfer policy toggle       │  paid resale listings + pricing policy
  free owner→owner transfer (reuse V4)    │  platform fee + organizer commission
  QR regen + old-QR revoke (already built)│  seller-direct settlement (money)
  immutable ownership chain (already built)│  waitlist auto-allocation-to-purchase
  organizer "no transfer" lock (anti-scalp)│  markup caps / cooldowns / listing caps
                                          │  suspicious-reseller detection (DRL 2+)
                        ▲ money · pricing · market = the wall ▲
```

---

## 4. MVP slice (Option B — buildable now, no ADR needed; money-free)

Two small additions, both reusing the existing `TRANSFERRING` path:

1. **Organizer transfer policy** — a new field on the gathering:
   `transfer_policy ∈ {none, transfer_only}`.
   - `none` (default) — tickets are locked to the original buyer. This is
     **anti-scalping by default** and preserves current behaviour.
   - `transfer_only` — free owner→owner reassignment is permitted (no money).
2. **Enforce the policy on the existing transfer state machine.** The only new
   backend logic is the **policy gate** in front of `ISSUED → TRANSFERRING`, plus
   surfacing the organizer control and the transfer action in the UI. QR
   regeneration, old-credential revocation, and the ownership-chain event are the
   **existing** mechanics — unchanged.

**Explicitly out of the MVP slice:** any price on a transfer, any listing/browse
surface, any fee, any waitlist, any market. Free transfer only.

**Constitutional check for the MVP slice:** money posture — N/A (no money). Trust —
uses ticket authenticity, no scoring. Terminology — "Gathering", "Person", trust as
a state. Three MVP proofs — untouched (transfer is an owner action, not the 3-tap
buy or zero-login discovery path). Schema change → `zuka-reviewer` + forward-only
migration. **Nothing here needs an ADR.**

> Even this slice is a **separate, later, founder-scheduled build session** — it is
> not authorized by this concept doc. Concept capture ≠ build authorization.

---

## 5. Dormant beyond the wall (Proposed · phased · ADR + legal gated)

### Phase 2 — Paid marketplace
- **Entities:** `gathering.resale_policy`, `resale_listing`, `resale_transaction`.
- **Organizer pricing sovereignty:** `resale_policy ∈ {none, face_value,
  capped_markup(pct), open_market}`. The organizer — never a global rule — sets it.
- **Fees:** a platform fee and (if configured) an organizer commission, collected as
  **genuine transaction fees** at point of sale.
- **Money model — SELLER-DIRECT (vendor-direct analog):** the seller is treated like
  a micro-vendor. Resale proceeds route **straight to the seller's own MoMo via a
  Flutterwave split**; **ZUKA never holds, escrows, or disburses the principal.**
  This mirrors the already-cleared "vendor order money is vendor-direct" posture.
  Fees are split out at the same moment. **Gated by ADR-029 + `zuka-legal` money-routing
  review + `zuka-security`.**

### Phase 3 — Waitlist allocation
- **Entity:** `waitlist_entry`.
- **Flow:** sold-out gathering → user joins waitlist → a newly listed ticket is
  **first-offered** to the head of the queue → on decline or reservation-expiry the
  offer **advances** to the next eligible person.
- A **money-free waitlist seam** (join / leave / position) could ship earlier as a
  discovery primitive, but **auto-allocation-to-purchase** rides Phase 2 (it needs a
  listing to allocate).

### Anti-scalping — split by readiness
| Control | Nature | Readiness |
|---|---|---|
| Purchase limits, resale cooldowns, markup caps, max simultaneous listings | deterministic config | rides Phase 2 (pure rules; no scoring) |
| "Detection of suspicious reseller activity" | behavioural inference / scoring | **DRL 2+ dormant** — DRL 1 forbids scoring; **trust is a state, never a number** (Vol 11) |

The MVP `transfer_policy = none` is itself the strongest anti-scalp control
available now: no transfer, no scalp.

---

## 6. New entities (the complete new-surface list)

| Entity / field | Phase | Notes |
|---|---|---|
| `gathering.transfer_policy` | **MVP** | `{none, transfer_only}`; default `none` |
| `gathering.resale_policy` | Phase 2 | `{none, face_value, capped_markup, open_market}` |
| `resale_listing` | Phase 2 | seller-owned offer of an owned ticket |
| `resale_transaction` | Phase 2 | the settled resale (fees, seller-direct split) |
| `waitlist_entry` | Phase 3 | queue position for a sold-out gathering |

Everything else — ticket, QR token, Person, Gathering, ownership events, Smart
Bucket, Scanner Pro — is a **shared entity referenced from its owning document**,
never redefined here.

---

## 7. Rejected / superseded ideas (kept for provenance)

- **Escrow / "Settlement OS automates payouts."** ZUKA holding buyer funds and
  disbursing to the seller = payment-aggregator/escrow behaviour → collides with
  SOUL red line 4, the frozen wallet, and the Settlement Capability ruling.
  **Superseded by the seller-direct model (§5).** Recorded, not adopted.
- **A single global resale rule.** Superseded by **organizer sovereignty** — each
  gathering sets its own policy.
- **Trust-scored reseller detection at MVP.** DRL-gated to 2+; cannot ship at DRL 1.

---

## 8. Integration map (each mapped to its real V4 home — no new "OS" entities)

The original design named "Identity OS / Trust OS / Payment OS / Settlement OS."
ZUKA has no such standalone OSes; each maps to an existing home:

| Named "OS" | Real ZUKA home | Role in this concept |
|---|---|---|
| Identity | Vol 03 (Identity) + `auth.uid()` | ownership belongs to a **verified Person** |
| Trust | Vol 11 (Trust OS / Anti-Fraud) | ticket **authenticity**; DRL-gated abuse detection |
| Payment | Flutterwave + Vol 14 | **seller-direct** split, ZUKA holds nothing |
| Settlement | Settlement ruling / Vendor §9B | payment-blind; **no ZUKA-held funds** |
| Scanner Pro | `CONCEPT_Scanner_Pro_Capability_Model` | validates **only the latest** active credential (already true) |
| Smart Bucket | Vol 14 Ch 5 | holds current credential; transfer → regen + revoke (already true) |

---

## 9. Compliance notes

- **NPS Act 2020:** the entire money design hinges on **not** becoming an aggregator.
  Seller-direct split is the compliance spine; any drift toward holding principal
  re-opens the aggregator question. **This is the `zuka-legal` gate on Phase 2.**
- **DPPA 2019:** the ownership chain names Persons across multiple transfers →
  personal data. The chain MUST store `person_id` **by reference**, per
  `CONCEPT_EventStore_PII_Erasure` — **no PII embedded** in `domain_events` payloads.
  Right-to-erasure must resolve without breaking chain integrity (by-reference
  default; crypto-shred/pseudonym deferred there).

---

## 10. Readiness gates & implied ADRs

- **MVP slice (§4):** no ADR. Schema change → forward-only migration + `zuka-reviewer`.
  Founder-scheduled build session, not authorized by this doc.
- **Phase 2 paid marketplace:** **candidate ADR-029** (secondary-marketplace money
  routing: seller-direct split, fee collection, no ZUKA-held principal) + `zuka-legal`
  + `zuka-security`. Blocked until then.
- **Phase 3 waitlist auto-allocation:** rides Phase 2.
- **Reseller detection:** **DRL 2+** — dormant until data readiness earns it.

---

*Subordinate to SOUL.md and ZukaBibleV4. This concept flags and proposes; people
and ADRs decide. Tickets are transferred — never copied.*
