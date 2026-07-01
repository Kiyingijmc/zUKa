---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S008"
date:          "2026-07-01"
slug:          "discovery-tiers-geo"
parent_session: "S007"
status:        "DONE"
task_domain:   "ticketing"
touches_money: false
touches_trust_or_identity: false
drl_impact:    "DRL-0"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Record
### Session S008 · 2026-07-01 · "discovery-tiers-geo"

> Lineage: prompt written by session **S007**. Confirmed DONE by the founder
> 2026-07-01.

---

## Task

Gathering tier admin + discovery enhancements — `create_tier` RPC so organisers
can set up ticket pricing, `discovery_feed` returning tier pricing, and PostGIS
proximity sort. Scope was expanded mid-session by a founder-confirmed pre-S008
design pass (`docs/concepts/DESIGN_Discovery_Feed.md`) into a full proximity +
freshness composite ranking feed with Live Now / ranked / digital-only
sectioning and server-side radius auto-widen — all within DRL 1-2 per Vol 15
Ch11 (basic ranking, not personalization), so no DRL-0 constraint was violated.

---

## Outcome

**DONE.** All three migrations apply cleanly. 20/20 new verification
assertions pass; `s006_scanner_checkin.sql` (20/20) and
`s007_payments_flutterwave.sql` (26/26) re-run clean — no regression. All
three MVP proofs pass end-to-end through the new tier/discovery path.
zuka-reviewer: architecture PASS, 2 non-blocking flags (one turned out to be
the design's intended behaviour, not a defect). One real bug — a section
row-ordering defect plus a related PL/pgSQL ambiguity gotcha — was found and
fixed in a final founder-directed self-review pass, after zuka-backend,
zuka-reviewer, and zuka-tester had all already signed off. Re-verified clean
after the fix.

### Design decisions confirmed by the founder (pre-implementation)

Before this session's build phase, a design pass (`docs/concepts/DESIGN_Discovery_Feed.md`)
surfaced open questions and the founder answered them directly:

1. Quality/`is_verified` signal — **not added**. Accept a 2-signal
   (proximity + freshness) ranking model at MVP; revisit when verification
   becomes a real operational flow with genuine signal to compute.
2. Live Now — a **separate section**, not a score multiplier.
3. Fairness-of-exposure floor (Vol 15 Ch7) — **designed, not activated**.
   Trigger: ≥20 concurrent discoverable gatherings across ≥10 distinct
   organisers. Not met at MVP scale.
4. Digital-only gatherings (`venue_id IS NULL`) — **always included**,
   freshness-ranked only, in their own section.
5. Radius widening — **server-side auto-widen only** (5km → 10km →
   city-wide); no client "search wider" gesture at MVP.
6. `gathering.geo` column — **not added**. Proximity works exclusively
   through `venue.geo`; gatherings with no `venue_id` are digital-only.

### Migrations shipped (forward-only, in order)

| File | What it does |
|---|---|
| `20260701090000_fn_create_tier.sql` | `create_tier(p_gathering_id, p_tier_name, p_price_ugx, p_capacity)` SECURITY DEFINER RPC. auth.uid()→person binding (no caller-supplied organiser id, matching the post-S005 `publish_gathering`/`go_live` pattern). Rejects: non-organiser caller, gathering in CANCELLED/ENDED/CLOSED, negative price/capacity, and a 9th tier (8-tier cap per Vol 14 Ch2, counts ALL tiers regardless of `is_active`, row-locked against concurrent races). Emits `GatheringTierCreated` (advisory — not yet in Vol 14 Ch15's registry). `REVOKE FROM PUBLIC, anon`; `GRANT TO authenticated`. Does NOT add a `ticket_type` column or touch `initiate_ticket_purchase` — flagged forward, both explicitly out of scope. |
| `20260701090001_fn_discovery_feed_tier_pricing.sql` | `discovery_feed` extended (DROP+recreate, same `p_limit_n, p_offset_n` signature) to add `min_price_ugx BIGINT` (NULL — not 0 — when no active tiers exist). Still zero-login anon-readable (MVP Proof 2 unbroken); grants re-applied after the DROP. |
| `20260701090002_fn_discovery_feed_nearby.sql` | New `discovery_feed_nearby(p_lat, p_lng, p_limit_n DEFAULT 20)`. Three sections via a `section` output column: `live_now` (any LIVE gathering, venue or digital — "live" outranks "digital"), `ranked` (non-LIVE, venue-anchored, `score = proximity×0.55 + freshness×0.45`, radius auto-widens 5km→10km→city-wide server-side when the ranked-eligible count is under 5, `p_limit_n`-bounded), `digital_only` (non-LIVE, no venue, always included, freshness-only, never radius-filtered). `SET search_path = public, extensions` for PostGIS resolution (`postgis` lives in `extensions`, not `public` — existing functions' `SET search_path = public` alone would not resolve `ST_DWithin`/`ST_Distance`). Zero-login anon-readable. No fairness-of-exposure enforcement, no quality signal — both deliberate non-implementations per the founder's design decisions. |

### Test file

| File | What it does |
|---|---|
| `supabase/tests/s008_discovery_tiers_geo.sql` | 20-assertion ROLLBACK-wrapped suite: `create_tier` auth/ownership/state/validation/8-tier-cap/event-persistence (assertions 1-8); `discovery_feed` tier-pricing min-across-active-only + NULL-when-none + anon zero-arg regression (9-11); `discovery_feed_nearby` sectioning (LIVE+venue → live_now, LIVE+digital → live_now not digital_only, non-LIVE digital → digital_only never radius-filtered) (12-14); proximity ranking with real ST_Distance-verified distances (15); radius auto-widen proof (16); pricing wired through nearby (17); anon grant check (18); full MVP-proof-1+2+3 chain non-regression through `create_tier → publish_gathering → go_live → initiate_ticket_purchase → confirm_ticket_payment → create_scanner_session → check_in_ticket` (19); anon zero-login geo call (20). |

### Verification — 20/20 PASS (new suite), 20/20 + 26/26 PASS (S006/S007 re-run, non-regression)

All of: organiser-only auth binding, non-organiser/anon rejection, grant matrix
(anon=false/authenticated=true on `create_tier`; anon=true on both discovery
functions), dead-gathering-state rejection (CANCELLED/ENDED/CLOSED — hardened
beyond the task brief's minimum), negative-value validation, race-safe 8-tier
cap, `GatheringTierCreated` event actually persisted and queried back (not
just assumed from a lack of exception), `min_price_ugx` correctly excluding
inactive tiers and returning NULL (not 0) when no active tiers exist,
zero-login `discovery_feed()` call unbroken, correct section assignment
(LIVE always wins over both `ranked` and `digital_only`), real-distance-verified
proximity ordering, radius auto-widen firing and surfacing a 5-10km result,
`min_price_ugx` wired through `discovery_feed_nearby`, anon EXECUTE confirmed
on the new geo function, and the complete Proof-1+2+3 chain running through
`create_tier` at the front without touching `initiate_ticket_purchase` or
`confirm_ticket_payment` internals.

---

## Reviews

| Gate | Verdict |
|---|---|
| zuka-reviewer | Architecture PASS — 2 flags, both non-blocking |
| zuka-tester | 20/20 new suite; 20/20 + 26/26 prior-suite non-regression; 1 test-authoring mistake self-caught (invalid UUID fixtures) and fixed before claiming a pass |
| Founder (final self-review pass, post-signoff) | 1 real defect found and fixed |

### Findings and fixes

**[Reviewer FLAG 1 — non-blocking, resolved as "working as designed"]**
`discovery_feed_nearby`'s radius-widen threshold (count < 5) and the `ranked`
section's `LIMIT p_limit_n` (default 20) are unrelated magic numbers, flagged
as a ranking-quality nit. On inspection this is exactly the founder-approved
design's own specification (`docs/concepts/DESIGN_Discovery_Feed.md` §1: "if
the result set falls below a floor of 5 results, the query widens") — not a
deviation. No change made; documented here so the "flag" isn't mistaken for
unresolved.

**[Reviewer FLAG 2 — advisory, matches established precedent]**
`GatheringTierCreated` is not yet in Vol 14 Ch15's Master Event Registry —
same non-blocking class as `TrustProfileSeeded`/S005, `ScannerSessionCreated`/S006,
`PaymentIntentFailed`/S007, all of which also shipped ahead of the registry.
Registry debt is now four events deep; worth a consolidating pass at some
point, not a blocker for any one session.

**[Real defect — found after zuka-backend/zuka-reviewer/zuka-tester all signed
off, in a final founder-directed self-review, fixed and re-verified]**
`discovery_feed_nearby`'s closing `ORDER BY section, score DESC NULLS LAST,
starts_at ASC` sorted the combined three-section result **alphabetically by
section name** (`digital_only`, `live_now`, `ranked`) rather than by any
meaningful priority — contradicting the design's intent that Live Now sit
"above the ranked list." Not a data-correctness bug (a client filtering by
`section` is unaffected, and all 20 test assertions — which check section
*values* per row, not overall row order — had already passed), but a real
row-ordering defect a naive client could be misled by. Fixed with an explicit
`CASE section WHEN 'live_now' THEN 0 WHEN 'ranked' THEN 1 WHEN 'digital_only'
THEN 2 END` priority ordering.

The fix itself immediately hit a second, more interesting defect: wrapping the
bare `section` reference in a `CASE` expression broke with `ERROR: column
reference "section" is ambiguous` — even though the original bare `ORDER BY
section` had compiled and passed all 20 tests earlier in the same session.
Root cause: in a `LANGUAGE plpgsql` function with `RETURNS TABLE (...
section TEXT ...)`, each output column name is also an implicit OUT-parameter
variable in the function's scope; a bare reference inside an expression
becomes ambiguous between the two, while a plain `ORDER BY <col>` apparently
resolves via different lookup rules. Fixed by wrapping the three-way
`UNION ALL` in an outer `feed` subquery and qualifying every reference in the
final `ORDER BY` as `feed.section`, `feed.score`, `feed.starts_at`. Re-applied
and re-ran both the new suite (20/20) and the S006/S007 regression suites
(20/20, 26/26) clean after the fix. Saved to memory
(`project_plpgsql_returns_table_ambiguous_column`), cross-linked to the
existing `current_user`-in-SECURITY-DEFINER and domain-event-rollback memory
entries as the same family of "compiles/passes-naive-test but wrong under a
specific execution path" defect.

---

## Advisory notes (non-blocking)

1. `GatheringTierCreated` used in code (S008) but not yet in Vol 14 Ch15's
   Master Event Registry — same non-blocking class as three prior sessions'
   additions. Registry is now four events behind; a consolidating pass is
   worth scheduling.
2. The `ticket_type` crosswalk gap flagged in S007 (`gathering_tier.tier_name`
   heuristically mapped to `ticket_type` in `initiate_ticket_purchase`)
   remains open. `create_tier` was the natural place to close it but doing so
   would have required touching `initiate_ticket_purchase`, which is
   explicitly out of scope this session — deliberately left for a future
   session, not forgotten.
3. **Performance/latency budget not load-tested.** `discovery_feed` carries a
   written constraint (CLAUDE.md Africa-first, ADR-021-adjacent: feed must
   render ≤3s on 3G) that this session treated as a correctness requirement,
   not just a target — but neither the original `discovery_feed` nor the new
   `discovery_feed_nearby` has been run under `EXPLAIN ANALYZE` against a
   realistic data volume (≥1000 gatherings). All verification in this session
   used small, hand-seeded fixtures inside a rolled-back transaction. A
   dedicated performance pass (S009 or a later, dedicated performance
   session — founder's call) should run `EXPLAIN ANALYZE` against realistic
   volume before any of this path carries production traffic, with particular
   attention to the `ranked` section's radius-widen re-query (up to 3 count
   queries per call at present) and the GIST index on `venue.geo` actually
   being used as expected at that volume.

---

## Discovered work for S009 / beyond

- **S009 (this session's successor):** `pg_cron` expiry sweep for abandoned
  `PAYMENT_PENDING` tickets — release the reserved `gathering_tier` slot,
  emit a `PaymentIntentExpired` event. Flagged as overdue in both S007 and
  S008 (deferred twice now).
- **Watch-out for S009 (not necessarily its primary task — founder's call):**
  `discovery_feed`/`discovery_feed_nearby` latency against realistic data
  volume (≥1000 gatherings) is unverified. The ≤3s-on-3G budget is a
  correctness requirement, not a target. Run `EXPLAIN ANALYZE` against
  realistic volume before production traffic — either folded into S009 or
  a dedicated performance session.
- **Future:** Rate-limiting / velocity controls on `initiate_ticket_purchase`
  and the `initiate-flutterwave-payment` Edge Function (S007 watch-out,
  still deferred).
- **Future:** Verify Flutterwave webhook field names against a real sandbox
  event before production traffic (S007 watch-out; needs sandbox account).
- **Future:** ADR-021 formal registration — founder's own pending action
  item (draft in the S007 archive), not something to chase or block on.
- **Future:** `ticket_type` crosswalk column on `gathering_tier` (S007 gap,
  reflagged this session — natural home is a session that's allowed to touch
  `initiate_ticket_purchase`).
- **Future:** Vol 14 Ch15 Master Event Registry is now four events behind
  (`TrustProfileSeeded`, `ScannerSessionCreated`, `PaymentIntentFailed`,
  `GatheringTierCreated`) — a consolidating documentation pass, not urgent.

---

*One session, one task. Honest gates. The city just came alive.*
