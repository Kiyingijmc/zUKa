---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R019"
date:           "2026-07-05"
slug:           "review-of-S019"
parent_session: "S019"
status:         "DONE"
task_domain:    "meta_review"
review_target:  "S019"
target_state:   "EXECUTED_FINALIZED"     # committed 7fa1d39 (code) + 92e2a40 (docs), _INDEX row present
resume_of:      "none"
verdict:        "PASS"
# ─────────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · R019
### Review **R019** · 2026-07-05 · target = **S019** (`vendor-credential-activation`)

## Ground truth
- **Review-debt gate: CLEAR.** R001–R018 reviewed S001–S018 in order; **S019 is the
  head of the queue.** No gap skipped.
- **Target state: EXECUTED + FINALIZED.** Committed `7fa1d39` (code — Bible registry
  edit + `20260705110000_vendor_credential_presence.sql` + `20260705110001_fn_check_in_ticket_vendor_branch.sql`
  + `s016_vendor_credential_activation.sql`, **atomic**, verified via `git show --stat`)
  and `92e2a40` (finalize docs). `status: DONE`, `_INDEX` row present. The R018
  same-commit-registry requirement was met.
- **Shipped scope == claimed scope.** Design §7 SESSION B, Route A only. Out-of-scope
  set (`register_vendor_credential`, `vendor_feed`, `discovery_feed`, `reputation`,
  menus/categories, Route B) untouched (`zuka-reality-checker` git diff). The
  credential→team resolution followed the founder ruling (`ticket.vendor_team_id`).

---

## Executive verdict — **PASS** · constitutional-conformance **PASS**

S019 is a clean, disciplined extension of the Crown-Jewel scan path. The one CRITICAL
risk the prompt flagged — regressing the **S013-F0** PIN throttle — did not happen: the
throttle block is byte-identical to S013 (same `_pin_throttle_assert(v_gathering_id, 10,
interval '10 minutes')`, same crypt-first placement), independently confirmed by two
gates, a dedicated test (`s016 [4]`), and this review's own diff. The founder's
credential→team ruling was implemented exactly (`ticket.vendor_team_id` read off the
existing `FOR UPDATE` row; `fee_cleared` read as a plain unlocked SELECT per the R018
deadlock note; a defensive unlinked-team path that never denies the Person entry). The
session also surfaced and correctly handled a real Postgres constraint the prompt got
wrong (a changed `RETURNS TABLE` needs `DROP FUNCTION`+`CREATE`, not `OR REPLACE`) **and
re-applied the grant footer identically** — so the `DROP` did not silently hand `anon`
the auto-EXECUTE default on `check_in_ticket`. `s016` has real teeth (14 `RAISE
EXCEPTION`, 0 `[FAIL]`-sink NOTICEs, 0 `WHEN OTHERS`), and coverage is thorough. No
CRITICAL or HIGH findings.

**The single most important next thing:** resolve the **blocked→reactivation gap**
(R019-F1) — it is a live tension with Ch 3G's "instant unlock" promise and must be owned
by Session D or F before the vendor lock is exercised in anger. It is already S020's
plan-gate item #2; keep it there.

---

## Findings register (most-severe first)

### R019-F1 · MED · lens J/B (design tension, forward) · CONFIRMED
A vendor **blocked** at the gate (fee not cleared) has **no path back to LIVE**.
Activation happens only inside `check_in_ticket()` at scan time
(`20260705110001…:218`), but a blocked vendor is already `CHECKED_IN`
(`…:159`) — so a re-scan is refused (`…:116` "already been checked in"). If they then
settle, `fee_cleared` flips true but nothing re-activates their `vendor_presence`.
- **Failure scenario:** vendor arrives owing a fee → scanned → `VendorPresenceBlocked`,
  checked in. Vendor pays/settles mid-event → `fee_cleared = true` → **listing still
  never goes live**, silently violating Ch 3G "INSTANT UNLOCK, no appeal queue."
- **Fix (Session D or F, not B):** `settle_commission_debt()` re-activates any blocked
  `vendor_presence` for that company in the same tx (D), **or** a `vendor_status_toggle()`
  re-activate path (F). Not a B defect — B built activation-at-scan per Design §2.
- **Status:** already carried to **S020 plan-gate item #2**, sharpened. Keep it.
- **needs-ADR?** No.

### R019-F2 · LOW · lens G (prompt/template correction) · CONFIRMED
The S019 prompt instructed *"`CREATE OR REPLACE`, reproducing the body verbatim."* But
extending a `RETURNS TABLE` column list is rejected by Postgres under `OR REPLACE`
(42P13, verified live PG 17.6) — it requires `DROP FUNCTION`+`CREATE`, and **`DROP`
resets grants to the Supabase auto-EXECUTE default**. The session caught this, used
`DROP`+`CREATE` (`…:67-69`), and re-applied the REVOKE/GRANT footer identically
(`…:331-332`).
- **Fix:** fold into `_TEMPLATE.md` and any future function-extending prompt: *"changing
  a function's `RETURNS TABLE`/signature needs `DROP FUNCTION`+`CREATE`; `DROP` drops the
  grants — re-apply the exact `REVOKE … FROM PUBLIC` + `GRANT` footer, and add a test
  that the post-`DROP` grant posture is unchanged."*
- **needs-ADR?** No — prompt/template hardening.

### R019-F3 · LOW · lens E (scope) · CONFIRMED
The session edited `_INDEX.md` beyond its own build row — it added R018's review row and
corrected two stale "R018 owed" mentions that a prior session never reflected. Mildly
outside the "no out-of-scope files" DoD, but **benign and correct** (it fixed real audit-
ledger drift), and it was disclosed in the hand-off, not silent. Note only; no action.

### R019-F4 · ADVISORY (carry) · lens B/legal · CONFIRMED
The **accrual-vs-prepay money-model** question — *does `register_vendor_credential()`
ever write a `commission_debt_ledger` accrual, or is Route A fully prepaid?* — is
genuinely unresolved in the design doc. B correctly did **not** absorb it (its test flips
`fee_cleared` via a direct ledger insert, deciding nothing). It is now **S020 plan-gate
item #1**. This must be settled before any Session D money code, and it interacts with
R018-F1 (the settle PSP-amount assert). Carry.

### Minor note (not numbered)
The block path reads `fee_cleared` and the display `outstanding_ugx` in two separate
**unlocked** statements (`…:223` then `…:288`), so a concurrent settlement could yield a
"locked, you owe X" message whose amount is momentarily stale. Cosmetic only — the Person
is checked in regardless, and R019-F1 (reactivation) dominates. Not worth a code change.

---

## Prompt-hardening (lens G)
One template edit (R019-F2), applicable to any session that extends an existing
function's output shape:

```diff
- reproduce the current body verbatim via `CREATE OR REPLACE`.
+ reproduce the current body verbatim. NOTE: if you change the RETURNS TABLE / signature,
+ `CREATE OR REPLACE` is rejected (42P13) — use `DROP FUNCTION`+`CREATE`. `DROP` resets
+ grants to Supabase defaults, so re-apply the exact `REVOKE … FROM PUBLIC` + `GRANT`
+ footer AND add a test asserting the post-DROP grant posture is unchanged.
```
Everything else in the S019 prompt held up: mandatory plan-gate (correctly invoked for a
non-money but security-critical scan-path change), the S013-F0 watch-out (which is exactly
what saved the throttle), the R018 deadlock-note carry, and the explicit OUT-of-scope set.

## Tooling / agent / framework optimization (lens H)
All 6 named gates ran. `zuka-security` earned its keep — it found the **missing table-level
`REVOKE` on `vendor_presence`** (the Supabase auto-grant trap) and it was fixed in-session
(`20260705110000…:162`). `zuka-tester` ran an independent from-scratch mutation test of the
teeth (the "proven twice" claim), a genuinely good verification practice. Framework fit:
RACE for the build, PACT for the throttle/fee-lock reasoning — appropriate.

**Standing optimization (unchanged, ranked #1):** the **dblink/pg_background two-session
concurrency harness** (R018-F2/R010-F2) is *still* unbuilt. S019 dodged it (it takes no new
lock — `fee_cleared` is an unlocked read), so it didn't add debt — but Session D **will**
write money-path locks, and it should not ship its race-safety on static review alone a
fifth time. Recommend the harness lands as/with Session D.

## Innovation register (lens J)
- **Harden-now:** R019-F1 (reactivation) and R019-F4 (accrual model) — both are closing
  real gaps, both correctly routed to S020's plan-gate, DRL-safe.
- **Innovate-when-ready:** nothing dormant was over-built. The `vendor_presence` status
  machine (DORMANT|ACTIVATING|LIVE|PAUSED|CLOSED) is present but only LIVE is written this
  session — the rest are Session F's toggle surface, correctly inert now.
- **Good pattern to carry:** computing the outstanding balance for the lock message from
  the *same* ledger aggregate S018's trigger uses (single source of truth for "what's
  owed"), only on the rare locked path — no latency tax on the common case.

## Durable docs authored — **none** (justified)
S019 is a scoped build; the reactivation gap (F1) and accrual question (F4) are already
captured as S020 plan-gate items and in the vendor design's open questions — no orphaned
reusable concept to persist. Doc-spawning would be low-value (guardrail §5).

## ADRs this implies — **none new**
F1/F4 are Session D/F build decisions; the Bible registry append is covered by existing
convention + S010/S018 precedent.

## Coverage statement — all lenses run
A (constitutional: ADR-015 events append-only / `vendor_presence` correctly mutable ·
ADR-021 no-cache preserved · ADR-022 helper reused · money-posture intact · DPPA
by-reference · DRL none) ✓ · B (correctness: block-path order, no-raise, 3 outcomes) ✓ ·
C (security: throttle byte-preserved, grant hygiene incl. the DROP+CREATE re-grant,
`vendor_presence` REVOKE + RLS) ✓ · D (Supabase-native, forward-only, DROP+CREATE) ✓ ·
E (scope, F3) ✓ · F (teeth + `s016` 7-case coverage) ✓ · G (prompt, F2) ✓ · H (tooling) ✓ ·
I (Africa-first: no added check-in latency — vendor branch skipped for attendees; outstanding
SUM only on the rare locked path; 3 MVP proofs intact) ✓ · J (F1, forward) ✓. Two-pass
adversarial applied to the scan path ("can a DROP+CREATE hand anon the door / can a blocked
vendor ever silently stay blocked" → F2 verified clean, F1 raised).

## Review-debt reconciliation
S019 was the oldest un-reviewed session — no waiver needed. **Debt is now CLEAR through
S019.** Next review owed: **R020**, when S020 (Vendor Session D — organiser vendor setup)
lands. **Carried open items** for R020/S020 to consume: R018-F1 (settle PSP-amount assert),
R018-F2 (concurrency harness — now due with D's money locks), R019-F1 (reactivation),
R019-F4 (accrual-vs-prepay).

---

## Hand-off

```
REVIEW R019 — DONE  (target S019 — vendor-credential-activation)
Verdict:    PASS · Crown-Jewel scan path extended cleanly; S013-F0 throttle byte-preserved
            (verified by diff + 2 gates + test); founder credential→team ruling implemented exactly
Findings:   0 CRIT / 0 HIGH / 1 MED / 2 LOW / 1 ADVISORY → docs/session-reviews/S019_review.md
            F1 blocked->reactivation gap vs Ch3G "instant unlock" (Session D/F — already S020 plan-gate #2)
            F2 DROP+CREATE for RETURNS-TABLE change reset grants — handled correctly; template-harden
Prompt:     hardened (RETURNS-TABLE change → DROP+CREATE + re-grant + grant-posture test)
Tooling:    dblink/pg_background concurrency harness still owed — land it with Session D's money locks
Authored:   none (gaps already captured as S020 plan-gate items)
Finalize:   CLEAN — committed atomically (7fa1d39 code + 92e2a40 docs), _INDEX row present
Next build: S020 — Vendor Session D (organiser vendor setup; resolves F4 accrual model + should close R018-F1)
Debt:       none un-reviewed; caught up through S019
Resume:     none
```
