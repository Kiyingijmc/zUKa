# Design — Organiser Vendor Door + Slot-Allocation Foundation (Sub-project D)

- **Date:** 2026-07-21
- **Status:** DRAFT design (design-space). NOT ratified into ZukaBibleV4.
- **Track:** Flutter (organiser `/host`) + a thin backend seam. Vendor domain.
- **Part of:** the vendor UI map — `docs/superpowers/specs/2026-07-21-vendor-onboarding-multi-template-account-design.md` §3
  and memory `project_vendor_ui_five_subprojects`. This is sub-project **D**.

---

## 1. Why this exists

An organiser today **cannot touch vendors from the app**: `create_vendor_tier` is reachable
only by direct RPC, and the organiser tier editor **deliberately excludes** vendor tiers
(`lib/features/organiser/organiser_repository.dart:236` — "vendor tiers are not amendable here,
S059"). So there is no way for an organiser to open vendor slots, hand vendors a way in, or see
who's vending. D builds that door. It also lays the **foundation** for the founder's slot-split
model (organiser gets a capped share; the majority is a Zuka-system pool filled by a future
matching engine).

## 2. Grounding — what exists (and what doesn't)

From `supabase/migrations/20260709100000_fn_create_vendor_tier.sql`,
`20260630180000_gathering_tier.sql`, `20260709120000_fn_vendor_tier_read_surface_isolation.sql`,
`20260706100000_vendor_organiser_setup.sql`, `20260630130002_gathering.sql`:

- **A "vendor slot" is just tier capacity.** A vendor tier is a `gathering_tier` row with
  `vendor_category_id` set; `capacity` (NULL = unlimited) is the slot count, `tickets_sold` the
  consumed count. Issuing a vendor credential reserves a slot via the **shared** purchase engine
  (`_issue_pending_ticket`: `FOR UPDATE` lock → `tickets_sold >= capacity` sold-out guard →
  `tickets_sold + 1`) — identical to an attendee ticket.
- **`create_vendor_tier(p_gathering_id, p_vendor_category_id, p_tier_name, p_capacity) → UUID`** —
  organiser-only, platform-priced (fee from `vendor_credential_fee`), shares the 8-tier-per-gathering
  cap. Emits `GatheringTierCreated`.
- **`register_vendor_credential(p_gathering_id, p_tier_id, p_vendor_team_id, p_terms_template_id)`** —
  the *vendor's* register path; requires team membership + terms acceptance + `fee_cleared`; one
  active credential per team per gathering. **It does not require an organiser invitation** — an
  open vendor tier IS the open door.
- **Ownership** = `gathering.organiser_id` (FK → person). Guard pattern:
  `person.auth_user_id = auth.uid()` → compare to `gathering.organiser_id`.
- **Does NOT exist (greenfield):** any slot split / quota / reservation / `slot_source` /
  vendor invitation / vendor recommendation / matching or notification layer; and **any
  organiser-facing vendor UI**. The closest existing thing is read-only `slots_remaining =
  capacity - tickets_sold` (`list_open_vendor_tiers`, `tier_is_open`).

## 3. Locked decisions

1. **Slot-pool split** — a gathering's vendor slots (per category) split into an **organiser pool**
   (a capped %) and a **Zuka-system pool** (the majority %).
2. **Platform-fixed global %** — Zuka sets one org-vs-system split globally (not per-gathering,
   not per-category).
3. **The matching engine is DORMANT** — filling the system pool by notifying "capable service
   providers" is **not MVP** and is **DRL-gated** (ranking "capable" vendors needs vendor
   history/trust data; DRL-1 forbids the intelligence). Designed-ahead only; **not built**.
4. **Organiser admission = shareable link, open registration** — the organiser opens vendor slots
   (a category + capacity) and shares a link; anyone with it registers via the existing
   `register_vendor_credential` and pays the platform fee; the organiser can remove a vendor.
5. **MVP: organiser fills all; split recorded, cap NOT enforced** — the split is captured as data,
   but the organiser is **not** capped at their % yet (so the event isn't mostly-empty while the
   system pool has no filler). The cap + matching switch on together later, behind a flag.

## 4. Three layers, three fates

| Layer | MVP fate |
|---|---|
| **D-door** — organiser vendor management in `/host` | **BUILD** (the real MVP surface) |
| **D-seam** — the slot-split data foundation (unenforced) | **BUILD thin** (founder-chosen; see §6 reality-check) |
| **D-dormant** — the matching/notification engine | **DESIGN-AHEAD ONLY, do not build** (DRL-gated) |

## 5. The organiser door (Flutter `/host`, the MVP build)

A new **Vendors** section in the organiser mode (not the attendee/ticket tier editor, which
excludes vendors by design):

1. **Open vendor slots** — pick a **category** (from `vendor_category`) + a **capacity**, create
   the vendor tier via `create_vendor_tier` (currently unwired in the app). Price is shown but
   platform-fixed (organiser doesn't set it). Respects the 8-tier cap.
2. **Share the door** — generate + share a **vendor-registration deep link** (e.g.
   `zuka://g/<id>/vendor-register?tier=<tid>`) pointing at the vendor's register flow (sub-project
   A's Flow 2). No new backend token needed — an open tier is already registerable; the link is
   just a pointer. (Mirrors the scanner operator-door "shared link" pattern.)
3. **Registered vendors** — list who has registered against this gathering's vendor tiers (company
   name, category, presence status), with a **Remove** action. Slot counts shown
   (`capacity` / filled=`tickets_sold` / remaining).

## 6. The slot-split seam (thin, unenforced) — with a reality-check

**Founder decision (§3.5):** record the split now, don't enforce it. The minimal seam:
- **`organiser_share_pct`** — a single platform config value (global). Organiser cap would be
  `floor(capacity × pct)`; system pool the remainder. **Read but not enforced** at MVP.
- **`slot_source`** stamp on an issued vendor credential (`organiser` | `system`), defaulting to
  `organiser` at MVP (every credential is organiser-link-filled until matching ships).

> **Reality-check (surfaced, not overriding the decision):** both of these are **zero-cost
> later-adds** — a config value and a forward-migration column — and they carry **no information
> until the system pool actually has a filler** (at MVP every slot is `organiser`, so the stamp is
> constant and the % does nothing). By the dormant-capability discipline (CLAUDE §1) and the
> "don't reserve a zero-cost seam early" lesson (F026), the leanest honest foundation is to
> **document** the split model (this spec) and introduce `slot_source` + `organiser_share_pct`
> **with** the matching engine. The founder chose to lock the seam early anyway; that's accepted
> and recorded here so the tradeoff is explicit. If minimizing build, D can ship the door alone
> and treat §6 as design-only.

## 7. The dormant matching engine (design-ahead only — DO NOT BUILD)

Documented so the seam is unambiguous; **not** in any MVP build:
- When active, it fills **system-pool** slots by notifying **capable** vendors of an open
  gathering (category match + a trust/history-based "capable" ranking — **DRL-gated**, trust-OS
  adjacent). On accept, a credential issues with `slot_source='system'`, and the organiser cap
  turns on.
- This is a **trust-adjacent recommendation system** — it must go through its own ADR + the
  three-axis readiness check (DRL/CRL) + zuka-security before any build. Raw trust dimensions stay
  RLS-invariant (never client-readable).

## 8. Backend additions D needs

- **`slot_source`** column on the vendor credential (or `vendor_presence`), default `organiser` —
  §6 seam. Forward-only.
- **`organiser_share_pct`** platform config value — §6 seam, unenforced.
- **An organiser "remove vendor" RPC** — grounding found **no** organiser-side deactivate-credential
  path (the concept doc says the organiser can remove a vendor; the backend lacks it). Owner-gated
  (`gathering.organiser_id`). zuka-backend to design; flagged as a real gap.
- Everything else (create tier, register, capacity) already exists.

## 9. States & edge cases

- **Not the organiser** → no vendor-management access (owner-gated, as `create_vendor_tier` already
  enforces).
- **Category has no platform fee** → `create_vendor_tier` hard-rejects; the door must surface this
  as "this category isn't priced yet," not a raw error.
- **Slots full** (`tickets_sold >= capacity`) → the shared sold-out guard rejects new registrations;
  the door shows 0 remaining.
- **Remove a vendor mid-event** → needs the new remove RPC; define what happens to a LIVE presence
  (deactivate → CLOSED). zuka-backend detail.
- **Unlimited capacity** (NULL) → allowed today; the door should decide whether to allow it for
  vendor tiers (recommend a real cap so the split has meaning later).

## 10. Governance flags

- **Dormant-capability discipline (CLAUDE §1):** the matching engine is NOT built; only the door +
  the thin seam. Do not let §7 leak into an MVP build.
- **Matching is trust-adjacent + DRL-gated:** its own ADR + readiness check + security before build.
- **Money:** the credential fee is unchanged (platform-fixed, ADR-026); D adds no money surface.
- **Ownership is an authorization invariant:** every organiser vendor action is
  `gathering.organiser_id`-gated server-side.

## 11. Build slices

- **D1 — Organiser vendor door.** The `/host` Vendors section: open slots (`create_vendor_tier`),
  share link, registered-vendor list + remove (needs the new remove RPC). The real MVP surface.
- **D2 — Slot-split seam (optional/thin).** `slot_source` column + `organiser_share_pct` config,
  unenforced — only if locking the seam early is confirmed over the §6 reality-check.

## 12. Out of scope

- The matching / notification engine (§7 — design-ahead only).
- Enforcing the organiser cap (flag-off until matching ships).
- Sub-projects A, B, C, E. The vendor's own register flow is **A** (Flow 2); D only points a link at it.

## 13. Next steps

1. Founder reviews this spec — especially the §6 reality-check (build the seam now, or document-only?).
2. On approval → backlog rows: the organiser remove-vendor RPC (S, zuka-backend) + D1 door (F);
   D2 seam only if confirmed.
3. High-fidelity visual pass via `zuka-designer` (the `/host` Vendors section).
