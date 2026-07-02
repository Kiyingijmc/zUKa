---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S010"
date:          "2026-07-02"
slug:          "rate-limiting-purchase-initiation"
parent_session: "S009"
status:        "DONE"
task_domain:   "ticketing"
touches_money: true
touches_trust_or_identity: false
drl_impact:    "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Record
### Session S010 · 2026-07-02 · "rate-limiting-purchase-initiation"

> Lineage: prompt written by session **S009**. Confirmed DONE by the founder
> 2026-07-02.

---

## Task

Velocity/rate-limiting controls on `initiate_ticket_purchase` (and a decision
on the `initiate-flutterwave-payment` Edge Function) — closes the
`zuka-security` MEDIUM finding from S007, deferred through S007 and S008:
a single authenticated Person could flood purchase-initiation against a
popular tier, exhausting `gathering_tier.tickets_sold` capacity against real
buyers (a reservation-flood denial-of-inventory attack). Plus a same-commit
Vol 14 Ch15 registry fold-in (`PaymentIntentFailed`, `ScannerSessionCreated`).

---

## Outcome

**DONE.** Both migrations apply cleanly. 11/11 new verification assertions
pass (hard-fail, not NOTICE-only — see zuka-tester finding below).
`s006_scanner_checkin.sql` (20/20), `s007_payments_flutterwave.sql` (26/26),
`s008_discovery_tiers_geo.sql` (24/24), and `s009_payment_expiry_sweep.sql`
(14/14, patched — see below) all re-run clean — no regression. 95 assertions
total across all five suites.

### Plan-gate decision (founder-confirmed before any migration was written)

**Key/window/threshold:** `person_id` (resolved from `auth.uid()`, matching
every other RPC's existing auth pattern) · 10-minute rolling window · 5
`PaymentIntentCreated` events/window. Founder deferred the exact
threshold/window choice (between 3/5min and 5/10min) to this session's
judgment on Kampala group-buying behaviour: this RPC creates one ticket per
call, and a Kampala nightlife/entertainment group is commonly 4-8 people, so
5/10min was chosen to avoid false-positive-blocking a legitimate group
purchase while still capping a flood attacker at 30 attempts/hour from one
account. Full reasoning recorded in the migration's header comment.

**Mechanism:** windowed `COUNT` over `domain_events` (indexed on
`recorded_by, event_type, occurred_at`) rather than a dedicated counter
table — the Infrastructure Guide §3 names both as Supabase-native options;
`initiate_ticket_purchase` already writes `recorded_by = person_id` on every
`PaymentIntentCreated`, so indexing the existing append-only log avoids a
second, separately-maintained source of truth. Checked before any
gathering/tier lookup or capacity reservation, in the same transaction —
atomic, no partial state on rejection.

**Rejection:** custom SQLSTATE `ZK429`, distinguishable from this function's
other exceptions (`insufficient_privilege`, `no_data_found`,
`check_violation`).

**Edge Function decision:** `initiate-flutterwave-payment` is NOT separately
rate-limited — it requires an existing `ticket_id` the caller already owns in
`PAYMENT_PENDING`, which can only exist because `initiate_ticket_purchase`
already created it, so gating that RPC already bounds the Edge Function's
targets. Reasoning documented in the migration header; confirmed sound by
`zuka-security`.

**Founder instruction, same turn:** register `PaymentIntentFailed` (S007) and
`ScannerSessionCreated` (S006) in Vol 14 Ch15's Master Event Registry in the
**same commit** as the migration — done,
`docs/architecture/bible-v4/14_Ticketing_Commerce.md` Ch15 updated in this
session's own commit, read-back verified via grep.

### Migrations shipped (forward-only, in order)

| File | What it does |
|---|---|
| `20260702110000_domain_events_velocity_idx.sql` | New composite index `domain_events (recorded_by, event_type, occurred_at)` — no other schema change. Makes the windowed velocity COUNT a cheap index range scan instead of an occurred_at-only range scan filtered post-hoc. |
| `20260702110001_fn_initiate_ticket_purchase_rate_limit.sql` | `CREATE OR REPLACE` of `initiate_ticket_purchase` (same signature as S007). Adds the velocity check immediately after resolving `person_id`, before any gathering/tier lookup. Includes a `pg_advisory_xact_lock(hashtext(v_person_id::text))` taken immediately before the COUNT — added mid-session after `zuka-security` found the bare COUNT was TOCTOU under concurrency (see Findings below). `REVOKE`/`GRANT` footer re-stated (S005/S006 auto-grant trap). |
| `docs/architecture/bible-v4/14_Ticketing_Commerce.md` (docs, same commit) | Ch15 Master Event Registry: added `PaymentIntentFailed`, `ScannerSessionCreated`. |

### Test files

| File | What it does |
|---|---|
| `supabase/tests/s010_rate_limiting.sql` | 11-assertion ROLLBACK-wrapped suite, all hard-fail via `RAISE EXCEPTION` (not NOTICE-only — see zuka-tester finding). Under-threshold succeeds [1]; over-threshold rejected with distinct `ZK429`, no partial state [2]; per-Person independence [3]; window reset proven by backdating `domain_events.occurred_at` via a temporary, test-only `ALTER TABLE ... DISABLE/ENABLE TRIGGER domain_events_no_update` inside the rolled-back transaction (append-only trigger, S002) [4]; grant regression [5]; `event_type` filter proven load-bearing via a Person with 5 non-matching in-window events who is still able to purchase [7]; full chain non-regression, MVP Proofs 1+2+3, for a fresh caller [8a-8e]. |
| `supabase/tests/s009_payment_expiry_sweep.sql` (patched) | Added a dedicated e2e-buyer fixture for its non-regression section — the suite's original buyer legitimately exhausts its own new S010 rate-limit budget in that same suite's own setup (5 `initiate_ticket_purchase` calls), so its pre-existing 6th call in the non-regression section would now be (correctly) rejected. Same pattern S007 used patching S006's suite for its own schema change. |

### Verification — 11/11 PASS (new suite), 20/20 + 26/26 + 24/24 + 14/14 PASS (S006/S007/S008/S009 re-run, non-regression, 95 assertions total)

---

## Reviews

**Process note:** unlike S009 (which shipped without any `zuka-*` gate,
flagged honestly in its own record), this session explicitly re-applied the
lesson — all three named subagents were invoked and returned real findings,
not a rubber stamp.

| Gate | Verdict |
|---|---|
| Founder plan-gate (before migration) | Approved: person_id/10min/5-calls, windowed-SQL-over-domain_events mechanism, ZK429 rejection code, Edge Function not separately gated |
| `zuka-security` | PASS-WITH-FIXES — 1 MEDIUM (TOCTOU concurrency race) found and fixed; 1 LOW (budget counts paid+expired intents, not just live ones) accepted, not fixed — see below |
| `zuka-reviewer` | PASS — 2 advisories (promote to a materialized projection if the raw-log-scan pattern proliferates; prefer INSERT-based backdating over trigger-disable in future tests), 0 blocking |
| `zuka-tester` | Defects found and fixed — see below |
| Founder conclusion gate | Confirmed DONE, 2026-07-02 |

### Findings and fixes

**[MEDIUM — fixed, zuka-security]** The velocity check's `COUNT` was TOCTOU
under concurrency: READ COMMITTED means N simultaneous calls from the same
Person could all read `count < 5` before any of them commits its own
`PaymentIntentCreated`, letting a burst clear past the threshold in one
volley — defeatable exactly as a real flood attacker would try, even though
sequential abuse was correctly capped. **Fix:** `pg_advisory_xact_lock`
keyed on the Person's UUID (`hashtext(v_person_id::text)`), taken immediately
before the COUNT — serializes concurrent calls from the *same* Person only
(auto-released at transaction end), adds no cross-Person contention. Verified
via full re-run of all 5 suites after the fix (no regression).

**[HIGH — fixed, zuka-tester]** The suite's assertions were `RAISE NOTICE
'[PASS]'/'[FAIL]'` only — with `ON_ERROR_STOP on`, a logical `[FAIL]` still
exited 0; "green" depended on a human reading NOTICE output, not a real
enforcement mechanism. **Fix:** every `ELSE` branch converted to `RAISE
EXCEPTION`, so a broken invariant now aborts the script with a genuine
non-zero exit. This gap is real but pre-existing and codebase-wide — every
prior suite (S006-S009) uses the identical NOTICE-only convention; only this
session's own new file (`s010_rate_limiting.sql`) was hardened. Retrofitting
S006-S009 to hard-fail is flagged as future work, not done here (would be an
unrelated scope expansion).

**[LOW — fixed, zuka-tester]** No fixture in the original suite exercised a
Person with *non*-matching (`event_type <> 'PaymentIntentCreated'`) events in
the window, so the function's `event_type` filter was untested — if it were
ever silently dropped or widened, the suite would stay green. **Fix:** new
assertion [7] seeds 5 `PaymentIntentExpired` events for a fresh Person, then
proves that Person can still purchase (not rate-limited by unrelated event
types).

**[MEDIUM — accepted, not fixed, zuka-security]** The velocity budget counts
*all* `PaymentIntentCreated` events in the window, including ones that later
expired via S009's sweep or failed — not just currently-`PAYMENT_PENDING`
ones. A legitimate group-buyer whose earlier attempts expired/failed is
throttled the same as a flood attacker. **Accepted as correct anti-flood
behaviour, not a bug:** repeatedly *attempting* reservations (even ones that
later lapse) is exactly the activity a velocity limit should count — scoping
the window to only currently-pending intents would let an attacker retry
indefinitely as long as each attempt eventually expires. `zuka-reviewer`
independently confirmed this composition with S009 is correct, not a
double-count bug.

**[MEDIUM — deferred, not built this session, flagged by zuka-tester]** The
advisory-lock concurrency fix is exercised ~11 times in the suite but never
truly *contended* — the whole suite is one serial transaction, so the fix's
actual property (serializing concurrent same-Person calls) is inferred, not
proven. Real coverage needs two genuinely simultaneous sessions (dblink /
pg_background), which is non-trivial test infrastructure. Flagged as future
work, not built here (scope discipline).

---

## Advisory notes (non-blocking)

1. `zuka-reviewer`: if the "windowed SQL over `domain_events`" pattern
   proliferates to other hot-path checks, promote to a dedicated materialized
   projection rather than repeating raw-log scans on the same table.
2. `zuka-reviewer`: prefer `INSERT`-based backdating (append-only permits
   `INSERT`) over `UPDATE`-then-disable-trigger in future tests that need to
   simulate event age — avoids normalizing trigger-disable as a test pattern,
   even though it's test-only and rolled back here.
3. `zuka-security`: track the untested advisory-lock concurrency property
   (see MEDIUM-deferred above) before any real Flutterwave traffic reaches
   this path at meaningful concurrency.

---

## Discovered work for S011 / beyond

- **S011 (founder-designated 2026-07-02):** Vendor marketplace, Route A,
  starting from the confirmed design's §7 Implementation Sequence
  (`docs/concepts/DESIGN_Vendor_Marketplace.md`). See S011's own prompt for
  exact scope — Prerequisite (`gathering.ends_at` → NOT NULL + grace-window
  field) + Session A (`vendor_company`/`vendor_team`/`vendor_team_member`
  foundation).
- **Future:** hard-fail retrofit for S006-S009's test suites (currently
  NOTICE-only, like S010's was before this session's zuka-tester fix) — a
  codebase-wide convention change, not scoped to any one session.
- **Future:** two-session concurrency test harness to actually exercise the
  `pg_advisory_xact_lock` contention path (dblink/pg_background or
  equivalent) — currently only inferred correct by static review.
- **Future, still open, not reassigned:** Verify Flutterwave webhook field
  names against a real sandbox event before production traffic (S007
  watch-out; blocked on sandbox account access).
- **Future, still open, not reassigned:** ADR-021 formal registration
  (Flutterwave v3 pinning + RPC/Edge-Function split, draft in S007 archive).
- **Note:** the `ticket_type` crosswalk column on `gathering_tier` (S007 gap,
  reflagged S008, founder-deferred to "the vendor build") belongs to Session
  D of the vendor marketplace sequence (`register_vendor_credential()` wraps
  `initiate_ticket_purchase()`), not S011 itself — S011 is Prerequisite +
  Session A only, which doesn't touch `initiate_ticket_purchase`. Do not pull
  it into S011.

---

*One session, one task. Honest gates. The city just came alive.*
