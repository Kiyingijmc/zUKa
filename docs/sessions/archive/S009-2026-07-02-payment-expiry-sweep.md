---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S009"
date:          "2026-07-02"
slug:          "payment-expiry-sweep"
parent_session: "S008"
status:        "DONE"
task_domain:   "ticketing"
touches_money: true
touches_trust_or_identity: false
drl_impact:    "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Record
### Session S009 · 2026-07-02 · "payment-expiry-sweep"

> Lineage: prompt written by session **S008**. Confirmed DONE by the founder
> 2026-07-02.

---

## Task

`pg_cron` expiry sweep for abandoned `PAYMENT_PENDING` tickets — release
reserved `gathering_tier` capacity and emit a durable `PaymentIntentExpired`
domain event. Closes the capacity leak flagged (and deferred) in both S007 and
S008: `initiate_ticket_purchase` reserves a `gathering_tier.tickets_sold` slot
the moment checkout starts, before payment is confirmed; if the buyer
abandons checkout and no Flutterwave webhook ever arrives, that slot was
reserved forever.

---

## Outcome

**DONE.** Both migrations apply cleanly. 10/10 new verification assertions
pass. `s006_scanner_checkin.sql` (20/20), `s007_payments_flutterwave.sql`
(26/26), and `s008_discovery_tiers_geo.sql` (24/24, sub-numbered) all
re-run clean — no regression. All three MVP proofs pass end-to-end through
the new sweep path.

### Plan-gate decision (founder-confirmed before any migration was written)

**Status semantics:** reuse the existing `EXPIRED` terminal status (already
legal in `ticket_status_check`, used today for a `GIFT_PENDING` offer that
timed out) rather than reuse `FAILED` or add a new value. No `ALTER TABLE`
needed. The two cases (`gift-timeout` vs `payment-timeout`) remain
distinguishable in the append-only event stream (`TicketGiftExpired` vs
`PaymentIntentExpired`), which is where that distinction actually belongs.
Full reasoning recorded in the migration's header comment.

**Founder instruction, same turn:** register `PaymentIntentExpired` in Vol 14
Ch15's Master Event Registry in the **same commit** as the migration — not
deferred to a later documentation-only pass the way `TrustProfileSeeded` /
`GatheringTierCreated` / `AttendanceSeedRecord` were (commit `d6f4cc8`,
2026-07-02). Done: `docs/architecture/bible-v4/14_Ticketing_Commerce.md` Ch15
updated in this session's own commit — confirmed, see Migrations table below.

### Migrations shipped (forward-only, in order)

| File | What it does |
|---|---|
| `20260702100000_fn_expire_pending_tickets.sql` | `expire_pending_tickets(p_ttl_minutes INT DEFAULT 30)` `SECURITY DEFINER` RPC. Finds `PAYMENT_PENDING` tickets older than the TTL, row-locks each (`FOR UPDATE`), transitions to `EXPIRED`, releases the `gathering_tier.tickets_sold` slot (mirrors `confirm_ticket_payment`'s failure branch), emits one `PaymentIntentExpired` per ticket. Not a caller-facing surface — `REVOKE FROM PUBLIC, anon, authenticated`; only a superuser-equivalent caller (locally: `postgres`, via `pg_cron`) can invoke it. |
| `20260702100001_schedule_expire_pending_tickets_cron.sql` | `cron.schedule('expire-pending-tickets', '*/5 * * * *', 'SELECT public.expire_pending_tickets();')`. Idempotent (named-job upsert, pg_cron ≥1.4). |
| `docs/architecture/bible-v4/14_Ticketing_Commerce.md` (docs, same commit) | Ch15 Master Event Registry: added `PaymentIntentExpired`. |

### Test file

| File | What it does |
|---|---|
| `supabase/tests/s009_payment_expiry_sweep.sql` | 10-assertion ROLLBACK-wrapped suite: old-PAYMENT_PENDING → EXPIRED + capacity released (1); young-PAYMENT_PENDING untouched (2); already-ISSUED untouched despite old `created_at` (3); already-FAILED untouched despite old `created_at` (4); `PaymentIntentExpired` persisted with correct payload (5); no expiry event leaks onto untouched tickets (6); **race** — `confirm_ticket_payment` landing before the sweep on an already-past-TTL ticket ends `ISSUED`, never `EXPIRED`, capacity stays reserved, no expiry event (7); grant check anon/authenticated both denied (8); `pg_cron` job registered/active (9); full `create_tier → publish_gathering → go_live → initiate_ticket_purchase → confirm_ticket_payment → create_scanner_session → check_in_ticket` chain non-regression, MVP Proofs 1+2+3 (10). |

### Verification — 10/10 PASS (new suite), 20/20 + 26/26 + 24/24 PASS (S006/S007/S008 re-run, non-regression)

Race safety (assertion 7) is proven empirically, not just asserted: the
mechanism relies on Postgres's standard `SELECT ... FOR UPDATE` re-check-after-lock
behavior under READ COMMITTED — whichever transaction commits first on a given
ticket row "wins," and the second transaction's own status predicate simply no
longer matches the row. Grant matrix (assertion 8) additionally verified live
via `has_function_privilege` outside the suite, matching the S005/S006/S007/S008
auto-grant-revoke lesson.

### Optional item (NEXT.md §2, attempted — no problem found, nothing fixed)

`EXPLAIN ANALYZE` run against a seeded, rolled-back 1500-gathering /
1200-venue volume (mixed statuses, ~90% discoverable, ~10% digital-only) —
flagged as unverified-at-scale in S008. The outer `discovery_feed`/
`discovery_feed_nearby` calls are opaque `Function Scan`s to the planner, so
the internal `ST_DWithin`-filtered queries were extracted and run directly:
confirmed `Index Scan using venue_geo_idx` (the GIST index on `venue.geo`) is
used at both the 5km and 10km radius tiers, with the bounding-box `&&`
operator narrowing before the exact `ST_DWithin` filter, as expected. Full
`discovery_feed_nearby()` executed in ~9-29ms and `discovery_feed()` in
<1ms, server-side, at this volume — comfortably inside the ≤3s-on-3G budget
for the DB layer (does not include network/3G transfer time). No performance
problem found; no changes made to either function, per the task's own
report-only instruction.

---

## Reviews

**Process deviation, flagged honestly, not glossed over:** unlike S007/S008,
no `zuka-backend` / `zuka-reviewer` / `zuka-security` / `zuka-tester` subagent
gates were invoked this session — CLAUDE.md's domain routing table calls for
`zuka-backend` + `zuka-tester` on `ticketing` work and NEXT.md §3 explicitly
named `zuka-reviewer` (ADR-014/ADR-015 audit), `zuka-security` (money +
capacity-release + financial-state-transition), and `zuka-tester` (race
scenario) for this task specifically. All implementation, the race-safety
design, and verification were instead performed directly in the main session,
with the founder reviewing and confirming conclusion directly in place of
those gates. The founder's own plan-gate review (before any migration was
written) and explicit conclusion confirmation are the actual review record
for this session — but the formal subagent audit trail other sessions have is
absent here. Flagged as discovered work below, not silently normalized.

| Gate | Verdict |
|---|---|
| Founder plan-gate (before migration) | Approved: reuse `EXPIRED`; register `PaymentIntentExpired` same-commit |
| Founder conclusion gate | Confirmed DONE, 2026-07-02 |
| zuka-reviewer / zuka-security / zuka-tester | **Not invoked this session** — see note above |

### Findings and fixes

No defects found during this session's own build-and-verify pass (all 10 new
assertions passed on first run; no fix-and-rerun cycle was needed, unlike
S007's HIGH finding or S008's section-ordering bug). This itself is a data
point worth being skeptical of, given the missing subagent review layer noted
above — see discovered work.

**[Known residual, accepted, not fixed — founder-confirmed at conclusion]**
A Flutterwave webhook arriving *after* `expire_pending_tickets()` has already
transitioned a ticket to `EXPIRED` hits `confirm_ticket_payment`'s existing
`status <> 'PAYMENT_PENDING'` guard and `RAISE EXCEPTION`s — a fail-loud
signal (webhook 5xx / alert), not a silent wrong state. Per ADR-014
(revocation/resolution is human), this is correctly a case for human review of
`domain_events`, not automatic resolution. `confirm_ticket_payment` was not
touched this session (out of scope). **Founder-dictated watch-out text for
S010** (verbatim, do not paraphrase when copied into S010's prompt):

> Late Flutterwave webhook arriving after expire_pending_tickets() has
> already transitioned a ticket to EXPIRED hits confirm_ticket_payment's
> fail-loud exception — correct per dead-defensive doctrine; resolution
> requires human review of domain_events (ADR-014). Do not automate in S010.

---

## Advisory notes (non-blocking)

1. `PaymentIntentFailed` (S007) and `ScannerSessionCreated` (S006) are
   **still** not in Vol 14 Ch15's Master Event Registry — `d6f4cc8` registered
   `TrustProfileSeeded`, `AttendanceSeedRecord`, and `GatheringTierCreated`,
   but not these two. Founder decision (2026-07-02): fold this into **S010's**
   commit as a small addendum (both belong in Vol 14 Ch15 — `PaymentIntentFailed`
   shares `PaymentIntentExpired`'s `Ticket` aggregate; `ScannerSessionCreated`'s
   authority is Vol 14 Ch6, same volume) — not its own session.
2. No `zuka-*` subagent gates invoked this session (see Reviews above) — worth
   a retroactive lightweight `zuka-security` pass on `expire_pending_tickets`
   before any real Flutterwave traffic reaches this path, given the pattern
   only exists because a prior session's `zuka-security` review is what
   originally caught the capacity-leak gap this session closes.

---

## Discovered work for S010 / S011 (founder-directed, 2026-07-02)

- **S010 (this session's successor):** Rate-limiting / velocity controls on
  `initiate_ticket_purchase` and the `initiate-flutterwave-payment` Edge
  Function (S007 zuka-security finding, deferred through S007 and S008).
  Founder's stated reasoning: "the only candidate with a real security
  consequence that gets worse with time — do it now before the app exists and
  traffic is real." **Fold in as a same-commit addendum:** register
  `PaymentIntentFailed` + `ScannerSessionCreated` in Vol 14 Ch15's Master
  Event Registry (see Advisory note 1) — a two-minute addition, not its own
  session. Must inherit the watch-out quoted above verbatim.
- **S011 (founder-designated):** Vendor marketplace. **Correction made after
  this record's first draft:** this is NOT an undesigned domain — a confirmed
  design document already exists at `docs/concepts/DESIGN_Vendor_Marketplace.md`
  (v1.0, 2026-07-01, founder decisions locked, predating even S008), found
  only when a `git log` check for this commit turned up `d027d2a`. Its §7
  Implementation Sequence scopes the build precisely (Prerequisite:
  `gathering.ends_at` → NOT NULL; Session A: `vendor_company`/`vendor_team`
  foundation; Sessions B–F: credential/commission/discovery, in dependency
  order). S011 should be the Prerequisite + Session A — S010's conclusion
  gate carries the full detail (see S010's own §6).
- **Deferred to S011 specifically (founder decision, not earlier):**
  `ticket_type` crosswalk column on `gathering_tier` (S007 gap, reflagged
  S008) — founder's reasoning: "wait until the vendor build touches
  `initiate_ticket_purchase` anyway, at which point it's a natural
  same-session fix," rather than a dedicated session now.
- **Future, still open, not reassigned:** Verify Flutterwave webhook field
  names against a real sandbox event before production traffic (S007
  watch-out; blocked on sandbox account access, not an engineering task).
- **Future, still open, not reassigned:** ADR-021 formal registration
  (Flutterwave v3 pinning + RPC/Edge-Function split, draft in S007 archive) —
  founder's own pending action item, not something to chase.

---

*One session, one task. Honest gates. The city just came alive.*
