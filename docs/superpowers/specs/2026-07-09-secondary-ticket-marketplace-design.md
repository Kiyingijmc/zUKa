# Design record — Secondary Ticket Marketplace (concept capture)

**Date:** 2026-07-09 · **Founder-directed** (Ying) · **Method:** `superpowers:brainstorming`
**Canonical output:** `docs/concepts/CONCEPT_Secondary_Ticket_Marketplace.md` (the concept
doc is the source of truth; this file is the brainstorm trail / decision record).

## What was asked

Reconcile a pasted "platform-managed secondary ticket marketplace" design into ZUKA
without drifting from the constitution. Framing: tickets as digital assets,
ownership transfer (not QR resale), organizer-controlled resale policy, platform +
organizer fees, waitlist integration, anti-scalping, immutable ownership chain,
integration with Identity/Trust/Payment/Settlement/Scanner Pro/Smart Bucket.

## Decisions taken (each an explicit founder choice this session)

1. **Home = concept doc, not a build.** Concept-capture with an explicit MVP cut-line.
2. **MVP cut-line = Option B (the money wall).** Buildable-now slice: a
   `gathering.transfer_policy` field (`none | transfer_only`) + free owner→owner
   transfer that **reuses the existing V4 transfer engine** (Vol 14 Ch 3–5:
   `TRANSFERRING` state, QR rotation, old-credential revocation, ownership-chain
   events). Everything priced/listed/waitlisted/market/anti-scalp = dormant.
3. **Dormant money model = Option A (seller-direct).** When the paid path activates,
   proceeds route straight to the seller's own MoMo via a Flutterwave split; ZUKA
   never holds/escrows principal. Mirrors the blessed "vendor money is vendor-direct"
   posture. Gated behind **candidate ADR-029** + `zuka-legal` + `zuka-security`.

## Key reconciliation findings

- The proposal's core mechanic (asset-tickets, transfer-not-copy, QR regen,
  old-QR-dead, immutable chain) is **already ZUKA canon** (Vol 14 + ADR-015). The
  concept adds **policy + market + allocation**, not a new QR system.
- The one hard collision was **paid resale via escrow / "Settlement OS payouts"** —
  aggregator/escrow behaviour vs SOUL red line 4, frozen wallet, NPS Act, and the
  already-adjudicated Settlement Capability ruling. Resolved by reframing to
  seller-direct and holding the whole paid path dormant.
- Anti-scalping splits: deterministic caps/cooldowns = config (rides Phase 2);
  "suspicious reseller detection" = trust scoring → **DRL 2+** (DRL 1 forbids
  scoring; trust is a state, never a number).
- DPPA: ownership chain stores `person_id` **by reference** per
  `CONCEPT_EventStore_PII_Erasure` — no PII in `domain_events`.

## Rejected / superseded (kept for provenance)

- Escrow / ZUKA-held payouts → superseded by seller-direct.
- Single global resale rule → superseded by organizer sovereignty.
- Trust-scored reseller detection at MVP → DRL-gated to 2+.

## Status / next

- Concept: **Proposed.** No build authorized by this capture.
- Registered: `docs/concepts/README.md` (Commercial & economic) +
  `CONCEPT_Unspecced_Features_Register` §6.
- Future build sessions (founder-scheduled, separate): (a) MVP transfer-policy slice
  — `ticketing`, no ADR; (b) Phase 2 paid marketplace — blocked on ADR-029 + legal.

**Process note:** because we explicitly chose *not* to build (dormant/proposal
capture), the terminal deliverable is the committed concept doc — **not** an
implementation plan. `writing-plans` is intentionally not invoked.

---

## Post-hoc correction — `zuka-reality-checker`, 2026-07-09 (verdict: TRIM)

The reality-checker caught a **false premise** in Decision 2 above (and in the first
committed draft of the concept): it assumed V4's transfer engine was *already built*,
making the free-transfer slice "a small policy toggle." **Verified against `supabase/`:
it is not.** No transfer/gift RPC exists; `TRANSFERRING` is a bare CHECK value +
comment (`ticket.sql:51,58`); `TicketTransfer*` events are never emitted (catalogue-
only); QR rotation is wired only to purchase-confirm + check-in
(`20260703100000_qr_token_rotation.sql:144,217`), not transfer.

Consequences, applied to the concept doc:
- The free-transfer slice is a **full transfer subsystem built from zero** (peer of
  the unbuilt gift flow), **reclassified from "buildable-now MVP" to post-launch +
  demand-gated.** It serves none of the three proofs; anti-scalping is already free
  via the no-transfer default.
- The NPS caveat strengthened: **market *facilitation* may carry obligations even
  without holding principal** — seller-direct is necessary, not sufficient.
- "Already built" claims for transfer QR-regen and the ownership chain removed.

Decision 3 (seller-direct over escrow) and Decision 1 (concept, not build) stand.
