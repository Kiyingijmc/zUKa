---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S026"
date:          "2026-07-10"
slug:          "vendor-tier-read-surface-isolation"
parent_session: "S024"             # crosswalk-write-path (DONE, cba53ba). This session
                                   # closes the HIGH its review (RS024-F1) surfaced.
status:        "DONE"              # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ticketing"        # read-surface isolation on the shared gathering_tier —
                                   # keep vendor tiers off the attendee purchase + zero-
                                   # login discovery + direct-table read surfaces.
touches_money: true               # touches the ticket PURCHASE path (initiate_ticket_
                                   # purchase). No funds move; it BLOCKS a vendor slot from
                                   # being bought as a ticket (mis-collection). Money-care.
touches_trust_or_identity: false
drl_impact:    "none"             # read-shaping + a call-graph refactor; no intelligence.
touches_dormant_capability: "none"
review_of:     "RS024"            # this build DISCHARGES RS024-F1 (HIGH) + RS024-F2 (MED)
supersedes_backlog: "CANDIDATE S026 · vendor-tier read-surface isolation"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Session S026 · 2026-07-10 · "vendor-tier-read-surface-isolation"

> A **founder-directed fix session**, not a NEXT.md-chain session. Origin: the RS024
> review of S024 (crosswalk-write-path) returned **CONCERNS** with a HIGH finding —
> **RS024-F1**: S024 made vendor tiers a live row in the SHARED `gathering_tier`
> table, but **no attendee-facing reader excluded them**, so a vendor tier leaked
> onto sacred paths. Founder ruling (2026-07-10): **"Fix now, before S025"** +
> **"Extract internal engine"** (the purchase-path approach). The S025 order-fulfilment
> prompt in `NEXT.md` is unchanged and remains the next chain link.

---

## The finding (RS024-F1, HIGH — CONFIRMED reproducible)

`gathering_tier` carries a `vendor_category_id` discriminator (S020 crosswalk), set
by `create_vendor_tier()` (S024). But that discriminator was **read nowhere** except
a partial index — no WHERE clause on any attendee-facing reader. So a vendor tier
(a credential fee, not a ticket) leaked onto **three** attendee surfaces:

1. **3-tap purchase** — `initiate_ticket_purchase` sold a vendor tier as a plain
   ticket, bypassing `register_vendor_credential`'s vendor onboarding gate, consuming
   the vendor tier's capacity, and mis-collecting the credential fee as attendee
   ticket money. *(Empirically reproduced before the fix: an attendee bought a vendor
   tier end-to-end.)* — sacred proof #3 (3-tap ticket).
2. **zero-login discovery** — `discovery_feed` / `discovery_feed_nearby` surfaced a
   vendor credential fee as a gathering's MIN "from" price to anon. — sacred proof #2
   (zero-login discovery), SOUL red line 5.
3. **direct-table read** — `gathering_tier` is directly SELECT-able via PostgREST/
   pg_graphql (the checkout tier-picker lists tiers), and the RLS SELECT policies'
   public branch had no vendor discriminator, so anon / non-organiser authenticated
   clients **enumerated the vendor tier as a buyable option** with its fee shown as a
   price. *(Empirically reproduced: anon direct-select returned the vendor row.)*

Surface (3) was **NOT** in the first draft of this session — it was flagged
independently by **all three** of `zuka-security` (HIGH), `zuka-reviewer` (FLAG), and
`zuka-tester` (DEFECT 1) during the gate pass, and by my own `gathering_tier` reader
sweep, and added as §6. That convergence is why the "RS024-F1 closed" claim is now
scoped to all three surfaces, not two.

The leak was **inert in production** (empty `vendor_credential_fee` → `create_vendor_tier`
fails loud → no vendor tier can persist yet), so the fix lands in the safe window
**before** the launch-checklist seeds fees. That window is the whole point of fixing now.

## Founder ruling (2026-07-10)

- **"Fix now, before S025."** — the HIGH touches two sacred proofs and S025 will build
  on vendor tiers being a cleanly isolated row class; fix the seam first.
- **"Extract internal engine."** — the purchase-path approach. A naive "reject vendor
  tiers inside `initiate_ticket_purchase`" breaks `register_vendor_credential` (which
  wraps that RPC to charge the vendor), and a bypass PARAMETER is attacker-settable
  (authenticated holds EXECUTE). So: extract the purchase body into a client-REVOKE'd
  engine, gate the public RPC to reject vendor tiers, and repoint register to the engine.

## What shipped (migration `20260709120000_fn_vendor_tier_read_surface_isolation.sql`)

Six objects, forward-only, all `CREATE OR REPLACE` / additive; bodies byte-faithful to
their pre-S026 sources except the documented deltas (diffed by zuka-reviewer):

1. **`_issue_pending_ticket(uuid,uuid)`** — the purchase ENGINE, body byte-faithful to
   `20260702110001` (velocity advisory-lock + COUNT, gathering-status gate, tier
   `FOR UPDATE`, capacity, PAYMENT_PENDING ticket, `PaymentIntentCreated`). **REVOKE'd
   from PUBLIC/anon/authenticated** — only owner-context definer callers reach it. NO
   vendor guard (register legitimately charges vendor tiers here). Defense-in-depth
   invariant documented: any future attendee-context caller MUST route through the
   wrapper, never the engine.
2. **`initiate_ticket_purchase(uuid,uuid)`** — thin SECURITY DEFINER wrapper: rejects a
   vendor tier (`vendor_category_id IS NOT NULL` → `check_violation`), else delegates to
   the engine. Signature + RETURNS TABLE unchanged (CREATE OR REPLACE legal); attendee
   purchases behave identically. GRANT authenticated.
3. **`register_vendor_credential(...)`** — repointed its one wrapped call from
   `initiate_ticket_purchase` to `_issue_pending_ticket` (it runs as owner, past the
   attendee guard; the vendor gate is register's own). Otherwise byte-faithful to S023.
4. **`discovery_feed` / `discovery_feed_nearby`** — added `AND t.vendor_category_id IS
   NULL` to all **4** MIN(price_ugx) subqueries (1 + 3 across ranked/live_now/digital_only).
5. **`gathering_tier` SELECT RLS** (§6) — DROP+CREATE both policies, adding
   `vendor_category_id IS NULL` to the PUBLIC (active+discoverable) branch of each; the
   authenticated policy's **organiser branch is unchanged** (an organiser still sees and
   manages their own vendor tiers). **Correction (RS026-F2/N1, 2026-07-10):** an earlier
   draft claimed vendors discover open vendor tiers via the S019 vendor-console RPCs —
   that is **false** (`vendor_feed` reads `vendor_presence`, not `gathering_tier`; no RPC
   returns open vendor tiers). Today a vendor gets `tier_id` out-of-band; an "open vendor
   tiers" read RPC is a vendor-console prerequisite (backlogged). §6 is still correct —
   it hides vendor tiers from non-organiser attendees; it just closes a path that had no
   in-app vendor substitute.

Why the guard is un-bypassable: the engine is un-callable by any client role (verified
by effective ACL, not REVOKE text — Supabase auto-grant trap), and the public RPC
always rejects vendor tiers with no attacker-controlled argument.

## Gate verdicts (all four mandated gates + independent convergence on §6)

- **zuka-security — PASS-WITH-FIXES.** Guard un-bypassable (engine ACL = postgres/
  service_role only; anon/authenticated denied via `has_function_privilege`); trap #2
  (auth.uid across nested definer) PASS; trap #3 (no RAISE after event INSERT) PASS;
  TOCTOU on the wrapper's unlocked `vendor_category_id` read PASS (immutable — verified
  no `UPDATE ... SET vendor_category_id` exists; only `set_updated_at` trigger; engine
  re-locks under FOR UPDATE); money posture PASS-strengthened (vendor money stays
  vendor-direct; ZUKA out of aggregator status). **[HIGH]** = surface (3) direct-table
  read → **fixed in §6**. **[MED]** = engine has no vendor guard, so service_role could
  bypass → documented invariant (design-inherent: register charges vendor tiers through
  the engine; a guard there would break it). 2 LOW (naming; header claim) → addressed.
- **zuka-reviewer — PASS (with §6 residual, now closed).** All ADR/constitutional
  conformance PASS; byte-faithfulness diffed against all three pre-S026 sources; RS024-F1
  closed on the named surfaces + RS024-F2 (isolation assertions with teeth) closed.
  Independently flagged surface (3) → §6.
- **zuka-tester — DEFECTS FOUND → all fixed.** DEFECT 1 (HIGH, = surface 3) → §6 +
  assertions [8]/[9]. DEFECT 2 (MED) nearby [5] exercised only 1 of 3 min-price branches
  → added LIVE + digital gatherings, [5] now asserts all 3 sections. DEFECT 3 (LOW) [3]
  didn't pin the vendor path's event/capacity → added `PaymentIntentCreated`=1 +
  `tickets_sold`=1 checks. Confirmed [2]/[6] genuinely bite and the concurrency teeth
  repoint is sound.
- **zuka-reality-checker — SHIP.** No sacred-proof regression (wrapper adds one indexed
  PK lookup + a same-backend call; discovery adds one predicate on a ≤8-row correlated
  subquery). Correctly scoped MVP bug fix, no dormant-marketplace over-build (the
  `tier_kind` column / split views stay parked). "Fix now" is the right call — the safe
  pre-seed window.

## Verification

- **s021 (new suite) — 9/9 hard-fail assertions:** [1] 3-tap unregressed, [2] vendor
  tier rejected on the attendee path + no ticket/capacity/event leaked, [3] register
  unregressed via the engine (incl. one PaymentIntentCreated + capacity reserved),
  [4] discovery_feed excludes vendor from MIN, [5] discovery_feed_nearby excludes across
  **all 3 sections**, [6] engine internal-only (`has_function_privilege` anon=f/auth=f),
  [7] wrapper ACL intact, [8] anon direct-select hides vendor tier, [9] organiser
  direct-select still sees own vendor tier (no over-correction). Fixture prices the
  vendor fee (500) **below** the attendee price (5000) so any leak is visible.
- **Teeth proven** (throwaway, rolled back, then removed): reverting the wrapper guard
  made the vendor tier purchasable again; reverting the discovery filter dropped
  min_price to 500 — [2] and [4] genuinely bite.
- **Full sweep GREEN:** s004–s022 (20 SQL suites) + s018 concurrency **6/6** proofs.
- **Concurrency harness updated (not a regression):** S026 moved the velocity advisory
  lock from `initiate_ticket_purchase` into `_issue_pending_ticket`. The velocity proof's
  teeth (`s018_01_s010_velocity.sh`) was repointed to build its lock-stripped twin from
  the engine (where the lock now lives). Real proofs [1a]/[1b] still drive the public
  wrapper (which serialises through the engine's lock). 3/3.
- **Two test back-ports** (legitimate consequence of §6 tightening RLS): `s017` [5] and
  `s020` [3] measured `gathering_tier` state through a non-organiser's RLS view; since §6
  hides vendor tiers from non-organisers, those reads returned NULL. Both now read the
  ground-truth state as superuser (RLS-exempt) so the teeth survive; the denial/attempt
  still runs as the real authenticated non-organiser. s017 20/20, s020 13/13.

## §4 · Definition of Done — FILLED
- [x] **RS024-F1 closed on ALL THREE surfaces** — purchase (§2 wrapper), discovery
      (§4/§5 filters), direct-table read (§6 RLS). RS024-F2 closed (s021 isolation
      assertions with teeth).
- [x] **Engine extracted + un-bypassable** — `_issue_pending_ticket` REVOKE'd from all
      client roles (effective ACL verified); wrapper rejects vendor tiers; register
      repointed; no attacker-settable bypass.
- [x] **Both sacred proofs intact** — 3-tap unregressed (s021 [1]); zero-login discovery
      not regressed (extra predicate only; vendor-only gathering now returns NULL min,
      a pre-handled case).
- [x] **Tests green with teeth** — s021 9/9; teeth shown for [2]/[4]; full sweep s004–s022
      + concurrency 6/6.
- [x] **No out-of-scope creep** — no ordering/S025 code; no new event type; no new table;
      no money movement; `tier_kind` column / split views stay parked.
- [x] Forward-only, atomic commit (no AI trailer). No locked-stack drift. No secrets.

## §4a · Standing DoD — FILLED
- [x] **Gates ran** — zuka-security PASS-WITH-FIXES, zuka-reviewer PASS, zuka-tester
      DEFECTS→all fixed, zuka-reality-checker SHIP. All findings addressed in-session and
      re-verified green.
- [x] **Tests enforce, not narrate** — every s021 assertion `RAISE EXCEPTION`; teeth proven.
- [x] **Privileged functions locked** — engine REVOKE'd from PUBLIC/anon/authenticated
      (verified anon=f/auth=f); wrapper REVOKE anon / GRANT authenticated; `auth.uid()`
      not `current_user`; nested-definer JWT resolution verified (trap #2).
- [x] **Anon surface HARDENED, not loosened** — discovery + direct-table reads now
      exclude vendor tiers; zero-login discovery still anon-readable for attendee tiers.
- [x] **Money posture confirmed** — blocks a vendor slot being bought as a ticket
      (mis-collection); vendor money stays vendor-direct; ZUKA out of aggregator status.
      (The F-③ zuka-legal money-routing review of the credential-fee COLLECTION path
      remains the standing owed item, S025-adjacent — unchanged by this session.)
- [x] **No raw PII in the immutable store** — no event-model change; the engine's
      `PaymentIntentCreated` is byte-faithful to the pre-S026 body.

## Backlog offcuts (→ _INDEX)
- **[MED, defense-in-depth]** engine has no vendor guard by design (register charges
  vendor tiers through it); a future service_role/Edge-Function caller meaning an
  ATTENDEE purchase must route through the wrapper. Documented invariant in the engine
  header; enforce in review of any new caller.
- **[deferred, RS024 innovation register]** `tier_kind` generated column
  (`attendee|vendor`) + `v_attendee_tier`/`v_vendor_tier` split views — the structural
  refactor that would make the discriminator explicit/indexable. Marketplace-phase
  (S025+); NOT built here (per-query predicate chosen — minimal, correct).
- **[LAUNCH-CHECKLIST, HARDENED]** the "seed real `vendor_credential_fee` before an
  organiser creates a vendor tier" item now has S026 as its enabling gate: seeding is
  safe **because** vendor tiers are read-isolated. (S026 shipped — the precondition is
  satisfied; no fee had been seeded before it.)
- **[LOW, naming]** suite/GUC keys use `s021` while the session is S026 (s020 taken by
  S024) — per the repo's one-suite-file-per-session next-free-number convention (R017-F1).

## §7 · HAND-OFF SUMMARY
```
SESSION S026 — DONE
Did:        vendor-tier read-surface isolation — extracted _issue_pending_ticket engine
            (client-REVOKE'd), gated initiate_ticket_purchase to reject vendor tiers,
            repointed register, filtered discovery MIN-price, and tightened gathering_tier
            SELECT RLS. Vendor tiers no longer leak onto ANY attendee surface.
Changed:    supabase/migrations/20260709120000_fn_vendor_tier_read_surface_isolation.sql;
            supabase/tests/s021_vendor_tier_read_surface_isolation.sql (9 assertions);
            supabase/tests/s018_concurrency/s018_01_s010_velocity.sh (teeth repointed);
            supabase/tests/s017_vendor_organiser_setup.sql (superuser count back-port);
            supabase/tests/s020_crosswalk_write_path.sql ([3] superuser count back-port)
Commit:     <sha> (code) + docs-finalize
Discharges: RS024-F1 (HIGH, all 3 surfaces) + RS024-F2 (MED)
Next:       SESSION S025 — "order-fulfilment" (unchanged)  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated · RS026 owed (this session's own review)
Watch-outs: engine is client-REVOKE'd + un-bypassable; attendee-context callers MUST use
            the wrapper (MED invariant); §6 RLS hides vendor tiers from anon + non-organiser
            attendees but NOT organisers; two test back-ports read counts as superuser now;
            no money moved; F-③ zuka-legal collection-path review still standing (S025-adjacent).
```

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
