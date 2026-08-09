---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S093"
date:          "2026-08-09"
slug:          "exposure-capped-direct-settlement"
parent_session: "none"
status:        "DONE"
task_domain:   "payment_rails"
spec_state:    "approved"
unblocks:      "organiser-payout-speed-express-standard"            # advisory cross-track dep (ADR-031)
touches_money: true                 # true → extra plan-gate required
touches_trust_or_identity: false    # true → extra plan-gate required
drl_impact:    "none"               # none | DRL-1 | DRL-2 … (Bible Vol 05)
touches_dormant_capability: "none"  # none | <Appendix J capability name> — see ADR-027 §2
# needs:       ""                    # optional — advisory cross-track dep (slug|id) this
#                                    #   session waits on. ADVISORY only (ADR-031), never a
#                                    #   hard block. `zuka session new … --needs <slug>` fills it.
# unblocks:    ""                    # optional — what this session frees up (slug|id).
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Session Record
### Session S093 · 2026-08-09 · "exposure-capped-direct-settlement"

> This session ran as a 6-task SDD plan (`docs/superpowers/plans/2026-08-08-exposure-capped-direct-settlement.md`),
> not the single-prompt orchestrator chain — the full ledger of every task, review
> round, and deferred item lives at
> `.superpowers/sdd/2026-08-08-exposure-capped-direct-settlement/progress.md` and is
> the authoritative record; this file is the durable summary for the audit index.
> Task 6 (this task) is verification + bookkeeping only — no code.

---

## 1 · What this session is

Spec: `docs/superpowers/specs/2026-08-08-exposure-capped-direct-settlement-design.md`
(ADR-026 Alt-A companion). Builds the **exposure-cap enforcement framework** that
bounds ZUKA's posture-X worst-case fronting liability (per-organiser cap ladder +
per-gathering registration + platform-wide hard/soft ceilings) *before* any paid
ticket money moves. It is enforcement infrastructure landing **ahead of** counsel
clearance and ahead of the refund engine's R1 activation — `paidTicketingEnabled`
stays `const false` throughout. This build collects nothing, holds nothing, and
pays nothing.

**Branch:** `session/S093`, base `b58ad6f`. Worktree:
`/home/kiyingijmc/zuka/.claude/worktrees/S093`.

**Commits (all six tasks):**
- `a8186d6` — T1: `platform_money_config` single-row config + change event
- `b41e088` + `13dc3d8` — T2: cap-ladder helpers, exposure registration, chokepoint
  `_apply_paid_exposure_delta` (+ fix round 1)
- `5fb0bbb` — T2 fix round 2: [B13a–d] negative-case tests for RULING 2
- `674fa18` + `b54b812` — T3: gate `create_tier`/`amend_tier`/`go_live`; register
  exposure at go-live (+ fix round 1)
- `2ec977a` + `2ef71d8` — T4: `initiate_ticket_purchase` gross backstop under the
  level-3 gathering lock + three new race proofs (s018_17/18/19); fix round 1
  cleared the s062 regression this task caused
- `15f1210` — T5: hourly soft-line sweep appends `PlatformExposureSoftLineCrossed`

Migrations added: `20260808120000`, `20260808120001`, `20260808120500`,
`20260809100000`, `20260809110000`, `20260809120000`, `20260809130000`,
`20260809140000`.

Every task (1–5) closed its own review round at **quality APPROVED, 0 Critical**
before the next task opened. Full review history, every Important/Minor finding,
and every fix commit are in `progress.md` §Task 1–5 — not restated here in full;
only what is load-bearing for this session's disposition is repeated below.

---

## 2 · The two founder rulings that shaped the build

Raised at Task 2 review 1 (2 Critical findings), decided by the founder on
2026-08-09, and load-bearing for every task after:

1. **`paid_tier_requires_capacity`** — a paid tier (any `price_ugx > 0`) MUST
   declare a finite `capacity` while an exposure cap applies. A `NULL` capacity
   on a paid tier now `RAISE`s `paid_tier_requires_capacity` at `create_tier`/
   `amend_tier`. Free tiers keep unlimited capacity. *(Closes Critical C1: an
   unlimited-capacity paid tier was invisible to the exposure sum —
   `price_ugx * NULL capacity = NULL`, and `SUM()` silently discards `NULL`.)*
2. **Clean-paid = `ISSUED`/`CHECKED_IN` only.** `PAYMENT_PENDING`,
   `REFUND_QUEUED`, and `REFUNDED` were removed from the clean-paid status list
   that lets an organiser's cap ladder step up. *(Closes the plan-mandated list
   letting an abandoned checkout or a fully-refunded gathering ratchet the cap
   upward.)* Proven with a genuine negative-case fixture set ([B13a–d], Task 2
   fix round 2) — teeth confirmed by reverting the status list in a rolled-back
   transaction and watching the suite fail.

---

## 3 · Honest gate table (Task 6 disposition)

**Environment note, unchanged since Task 2:** local Docker/Postgres is dead on
this host — four independent attempts across this branch (see `progress.md`
"ENVIRONMENT HALT" entries) never got a container running; root cause is host
CPU starvation (load avg 67–83 from six concurrent Claude sessions + compilers),
not a Docker/WSL defect. Every gate below that says "staging" ran against
hosted `zuka-staging` (`iixtyhipzmusuguwgraw`) over the pooler — the only
reachable Postgres this entire branch had.

| Gate | Ran? | Where | What it proves |
|---|---|---|---|
| `s093_exposure_caps.sql` (§A–§F, this session) | **YES** — re-run 2026-08-09 | staging, via psql/pooler | **59 `[PASS]`, 0 `[FAIL]`**, clean `ROLLBACK`. Section breakdown: A=3, B=20, C=17, D=7, E=7, F=5. Full transcript below. |
| `s062_settlement_vendor_ticket_exclusion.sql` | **YES** — re-run 2026-08-09 | staging | Green (7 `[PASS]` blocks, 0 fail), clean `ROLLBACK`. Confirms the Task 4 regression (this branch's own `_gathering_paid_potential_ugx`/settlement-shaped `initiate_ticket_purchase` tripping the ADR-026 §5 trip-wire) stays fixed. |
| `s018_17_gathering_cap_race.sh` / `s018_18_tier_cap_race.sh` / `s018_19_platform_ceiling_race.sh` (NEW, this session) | **YES**, at Task 4 build time | staging, with cleanup traps | 10 `[PASS]` across the three; staging swept clean (0 leftover rows / 8 tables) per Task 4 review. `s018_19` independently judged the strongest: asserts `waitkinds == "advisory"` exactly, measures headroom, proves a 2x UGX breach. Not re-run in Task 6 (no code changed since; re-running a race harness against shared staging for a no-op re-check was judged not worth the shared-ceiling risk named in this task's own guardrails). |
| The other **17** `s018_concurrency/*.sh` proofs (`s018_01`–`s018_16`, `s090`) + `harness.sh`'s **LOCAL** code path | **NO — UNMET.** | — | Environmentally blocked, not a code failure: these commit real fixtures and append append-only `domain_events` rows that **cannot be cleaned from shared staging** (unlike the three new S093 harnesses, which ship cleanup traps precisely because they were written knowing staging was the only reachable target). **This must close on local Docker before merge to main.** No claim is made that these still pass — they were last known green pre-branch; this branch did not re-verify them. |
| Clean-apply grant oracle | **PARTIAL.** | staging | A genuine ordered clean apply of the 21 migrations pending at the time (ledger 140→161) passed with **no ordering/privilege drift** — but that run happened mid-branch and covered only Tasks 1–2's three migrations (`20260808120000`, `120001`, `120500`). Tasks 3–5's five migrations (`20260809100000`, `110000`, `120000`, `130000`, `140000`) were each applied **incrementally** to staging as they were built, never as part of a single ordered clean apply. **CI `db reset` (or an equivalent full clean apply) is still owed** for the complete 8-migration set before merge. Do not read the Task 1–2 clean-apply result as covering the whole branch. |
| Flutter gates (`flutter analyze` / `flutter test`) | **N/A.** | — | This branch touches no Dart — no client surface, `paidTicketingEnabled` untouched. |

### s093 suite — captured transcript (section tallies, staging, 2026-08-09)

```
$ psql <staging pooler> -v ON_ERROR_STOP=1 -f supabase/tests/s093_exposure_caps.sql
[PASS][A1] .. [A3]                    (3)  — platform_money_config + change event
[PASS][B1] .. [B13d]                  (20) — cap-ladder helpers, exposure registration,
                                              chokepoint, RULING 1+2 incl. negative cases
[PASS][C0] .. [C9b]                   (17) — gate wiring: create_tier/amend_tier/go_live,
                                              drift checks, single-helper lock consistency
[PASS][D1a] .. [D5]                   (7)  — registration path, re-registration refusal
[PASS][E0] .. [E3b]                   (7)  — purchase backstop, gross-cap refusal,
                                              unregistered-gathering ladder gate
[PASS][F0] .. [F4]                    (5)  — soft-line sweep, dedupe, config invariance,
                                              cron job present/active/hourly
TOTAL: 59 [PASS], 0 [FAIL]
ROLLBACK
```
(Raw log retained for this session at
`/tmp/claude-1000/-home-kiyingijmc-zuka/85fd0d89-0a9e-422a-bbcb-93d14efbd712/scratchpad/s093_run.log`
— scratchpad, not committed.)

---

## 4 · Deferred minors (full ledger, from `progress.md`) — none blocking, all recorded

**Task 1:**
- `service_role` still has full table CRUD on `platform_money_config` — a
  service-role UPDATE could bypass `PlatformMoneyConfigChanged`. Decide one
  posture for this table and `gathering_exposure_registration` together at
  final review.
- `[A4]` only asserts `clean_window_days`/`grace_days` survive a NULL-param
  patch; soft/hard ceilings + ladder are unasserted there.
- No `CHECK` constrains the ladder JSONB shape — `set_platform_money_config`
  could write a malformed ladder.

**Task 2:**
- M1 `is_active` filter, M2 dead `ends_at` `COALESCE`, M3 unused `v_grace`,
  M4 redundant `_organiser_cap` call, M5 ladder tie nondeterminism,
  M6 `[B7]` covers 1 of 6 functions, M7 receivable/clean-history double-penalty
  undocumented.
- I4 carried forward: the gathering-row lock is code-verified but was not
  race-proven until Task 4's `s018_17`/`s018_18` closed it.

**Task 3:**
- M3 price×capacity overflow raises a raw `22003`, not a `check_violation`.
- M4 `[C0]` has no pid filter (vacuous only if another session already holds
  the key).
- M5 a level-4 lock is taken for pre-go-live deltas that never reach a
  ceiling check.
- M6 the drift assertion misses `create_tier` on an already-registered
  gathering.
- M7 `[C9a]` is a `prosrc LIKE` — false-fails if the token appears only in a
  comment.
- New minor from fix round 1: `[D5]`'s `prosrc` check could be defeated by
  *commenting out* the compensating call rather than deleting it.

**Task 4:**
- Seed-before-trap ordering in `s018_17`/`s018_18` leaves a leak window on a
  kill mid-run.
- `s018_19` lowers the **shared** `hard_ceiling` for ~80s during its run, so
  concurrent staging sessions can see a spurious `platform_ceiling_reached`
  in that window.
- The gift-lifecycle exclusion comment is factually wrong (paid gifts do
  carry owed settlement) — safe today only because that path is unreachable.
- `[17c]` proves staleness, not a measured breach.
- `[17a]`'s pass text over-claims.
- `[E0]` is a `LIKE` that spans arbitrary text.
- `remove_vendor`'s pre-existing 3→2 lock order is now one reachable edge
  from a deadlock cycle with this branch's new lock ordering — flagged, not
  fixed (out of this branch's scope; `remove_vendor` itself unchanged).
- `[5b]`/`[5c]` (the s062 fix's live fakes) textually reimplement `[2]`'s
  loop rather than sharing code (DO blocks can't share) — a future edit to
  `[2]` not mirrored in `[5]` lets `[5]` pass while `[2]` drifts.

**Task 5:**
- The `occurred_at`-vs-`recorded_at` dedupe-lookback argument is moot at this
  call site today (both default `now()`, neither is supplied by the sweep) —
  correct in principle, does no work yet.

None of the above are re-litigated here; they are recorded so a future
session doesn't have to re-derive them from the raw ledger.

---

## 5 · Founder items — OPEN, not decided (batch for final/founder review)

These were surfaced during Tasks 3–4 review and are explicitly **not**
resolved by this branch — recorded as open questions, not silently defaulted:

1. **CANCELLED gatherings keep consuming the platform ceiling and a
   concurrency slot until their `ends_at`.** Arguably correct — cancellation
   is exactly when refunds fire, so the liability is realized, not released
   — but this behavior is unspecified by the spec and was never an explicit
   ruling.
2. **`set_platform_money_config` accepts `hard_ceiling < soft_ceiling`.** No
   guard prevents a config write where the hard ceiling is set below the
   soft one, which would make the soft-line sweep's warning threshold
   meaningless relative to the hard stop.
3. **Idempotent purchase replay after a cap shrink now `RAISE`s instead of
   converging.** A retried purchase that was valid under the old cap but
   would exceed a since-shrunk cap fails closed rather than settling to the
   already-issued state. Fail-closed is the safe default, but whether it
   should instead converge is an undecided product ruling.

---

## 6 · Standing gates before any of this governs real money (unchanged)

`paidTicketingEnabled` stays `const false`. Before ANY of this framework gates
a real transaction:
- Qualified Ugandan counsel sign-off on spec §12 questions 1–5 (NPS Act 2020
  posture, aggregator status, DPPA, refund/chargeback, EFRIS/VAT).
- `zuka-security` review of the full branch diff (`payment_rails` is a
  careful domain per `CLAUDE.md` routing table) — not yet run on this branch
  as a whole; each task's own review covered spec-conformance and code
  quality, not a dedicated security pass.
- S084 (organiser subaccount split, fail-closed guard) landing on `main` —
  this is gate 1 of the posture-X worst-case fronting model; S093's caps
  bound the liability, S084 is what makes the liability real-money-shaped in
  the first place.
- Refund-engine R1 landing — activates gate 2's receivable seam. Today
  `_organiser_receivable_outstanding_ugx` is a **truthful hardcoded 0**, not
  a real receivable ledger; R1's body swap is a single-function change slot
  already reserved for it.

---

## 7 · Backlog cross-links

Appended (single dense sentence each, matching house style) to
`docs/sessions/_BACKLOG.md`:
- `organiser-payout-speed-express-standard`
- `refund-no-custody-mechanics-adr026`

See the diff on that file in this same commit for the exact wording.

---

## 8 · What Task 6 did NOT do (by design)

- **No merge.** No `git merge`, no push, no branch deletion. `session/S093`
  stays as-is for a final whole-branch review.
- **No `_INDEX.md` row.** This SDD-tracked session was never wired into the
  `zuka session new`/`_INDEX` chain (no `S092`/`S093` pointer exists in
  `NEXT.md` or `_INDEX.md` before this session) — indexing is left to
  whatever finalization step the founder runs after the pending whole-branch
  review, consistent with "don't merge, don't finalize" in this task's brief.
- **No re-run of the 17 pre-existing `s018_concurrency` proofs or
  `harness.sh`'s local path** — explicitly forbidden by this task's own
  environment guardrails (shared-project fixture/event pollution risk) and
  recorded above as UNMET, not silently skipped.
- **No re-run of `s018_17`/`18`/`19`** — no code changed since their Task 4
  run; re-running a race harness against shared staging with no code delta
  to prove would only spend shared-ceiling risk for zero new information.

---

## 9 · Hand-off summary

```
SESSION S093 — DONE (Task 6: verification + bookkeeping)
Did:        Re-ran s093 (59/59 PASS) + s062 (green) against zuka-staging;
            produced the honest gate table above (2 UNMET, 1 PARTIAL, rest MET);
            wrote this session record; cross-linked _BACKLOG.md.
Changed:    docs/sessions/archive/S093-2026-08-09-exposure-capped-direct-settlement.md (new)
            docs/sessions/_BACKLOG.md (2 row appends)
Next:       Local Docker recovery → run the 17 pre-existing s018_concurrency
            proofs + harness.sh local path → a genuine single clean apply of
            all 8 S093 migrations (CI db reset or equivalent) → zuka-security
            review of the whole branch diff → founder disposition of the 3
            open items in §5 → THEN the whole-branch review + ff-merge to main.
Watch-outs: Do not read the Task 1–2 clean-apply as covering Tasks 3–5's
            migrations. Do not re-run s018_17/18/19 or any of the other 17
            proofs against staging — they either add no new information
            (17/18/19, no code changed) or cannot be cleaned up (the other 17).
```

---

*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
