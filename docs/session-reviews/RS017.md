---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R017"
date:           "2026-07-04"
slug:           "review-of-S017"
parent_session: "S017"
status:         "DONE"
task_domain:    "meta_review"
review_target:  "S017"
target_state:   "EXECUTED"         # upgraded from PLANNED pre-flight → results audit (S017 ran)
resume_of:      "none"
verdict:        "PASS"             # prompt safe to run AND executed output verified faithful
# ─────────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · R017
### Review **R017** · 2026-07-04 · target = **S017** (`s006-s007-hardfail-backport-final`)

- **Target state:** **PLANNED / not yet executed** — the S017 prompt exists in
  `docs/sessions/archive/`, `status: PLANNED`, **no commit, no shipped output**.
  This is therefore a **pre-flight review of the prompt itself** (§1b): is it
  correct, complete, unambiguous, and safe to run? Not a results audit — there
  are no results yet.
- **Class:** light domain (`task_domain: testing`, `drl_impact: none`,
  `touches_money/trust: false`) — test-fixture hardening only. But it verifies
  the **money path** (s007) and the **anon PIN check-in surface** (s006), so the
  review holds the "preserve every assertion's intent, never weaken" bar.

---

## Review-debt reconciliation (§1a gate — done FIRST)

Ran the debt gate. **Review debt is CLEAR.**

- DONE build sessions with their own `_INDEX` row: **S001–S016** (11 files
  s004–s014 + the S001–S003 infra sessions). All have completed reviews
  **R001–R016, every one `DONE`** (R016 verdict CONCERNS but status DONE; its F1
  finalize-stall was closed by the S016 finalization commit + template §5 gate).
- **S017 is not DONE** — it is `PLANNED`/ACTIVE (`[→ S017 · ACTIVE — NEXT.md]`),
  the founder may still redirect it. The `grep '… DONE …' | grep -oE 'S[0-9]+'`
  one-liner reports a false "S017" only because S016's row *text* names S017; it
  is not an S017 DONE row.
- **Debt queue after this pre-flight:** none. R017 (this file) covers the S017
  prompt; when S017 actually executes and reaches DONE, its *results* still owe a
  full audit — but that is a future R017-results pass, not current debt.

No founder gate-waiver was needed (there was no older un-reviewed session to
jump).

---

## Executive verdict

**PASS** · constitutional-conformance **PASS**. The S017 prompt is one of the
tightest in the chain: single task, two named files, an explicit out-of-scope
list, a reproduce-before-convert rule, a testable DoD, the R016-J1 blocking
finalize gate carried verbatim, and correct agent routing (`zuka-tester` +
optional `zuka-security`). **Every factual claim it makes verifies against
source** (s006 6/25, s007 1/35, 11 suites, finalize gate). It is **safe to run
as-is.** The findings below are all LOW/ADVISORY polish — none block execution.

**The single most important thing:** run it, then **stop hardening tests.** S015
→ S016 → S017 is three consecutive test-only sessions ("no product code touched,
no product bug found"). S017 correctly retires the *last* NOTICE-only debt and
its own §6 already pivots to product — honour that pivot; do not schedule a
fourth test session.

---

## Findings register (most-severe first)

All findings are on the **prompt**, not on shipped code (there is none).

### R017-F1 · LOW · lens G (clarity) — "11 suites" vs the "S004–S017" sweep range
`docs/sessions/archive/S017-…md:113,154,207-209`. The prompt says "all 11
committed suites S004–S017 bite" and the DoD says "Full **S004–S017**
non-regression green … every one of the **11 suites**." But there are only **11
test files, `s004`–`s014`** — S015/S016/S017 are *repair sessions that modify
existing suites*, not new suite files. A fresh executor taking "S004–S017"
literally could hunt for a nonexistent `s015/s016/s017_*.sql`.
**Failure scenario:** executor greps for 14 files, finds 11, wastes a cycle
reconciling the "missing" three. **Fix:** one clause — *"the 11 suite files are
`s004`–`s014`; S015–S017 hardened existing suites, they added none — the
S004–S017 sweep = running those 11 files."* Non-blocking.

### R017-F2 · LOW · lens G (robustness) — preflight can't tell "DB down" from "suite failed"
`…md:77-82` (preflight step 1). Step 1 runs both suites expecting `exit 0`; a
non-zero exit is read as "suite failed / under-toothed as expected." But if the
local PG at `127.0.0.1:54322` is **down or unseeded**, step 1 also exits
non-zero — a *different* cause with an identical symptom. The prompt names the
WSL2 psql path but adds no connectivity probe.
**Failure scenario:** DB not started → step 1 fails → executor mis-reads it as a
suite problem and starts "fixing" green tests. **Fix:** prepend a one-line probe
— `psql … -c 'SELECT 1'` (or `\dt` for a seeded-schema check) — and gate the
suite runs on it. Mirrors the "standard preflight" the prompt already invokes;
just make the DB-up check explicit. Non-blocking.

### R017-F3 · ADVISORY · lens G — no prompt-framework named
The prompt uses none of the reach-for frameworks. For a mechanical, constrained
back-port, **TAG** (quick task) or **SOLVE** (constrained problem) is the natural
fit. This is reach-for, not mandatory (CLAUDE.md) — noted for consistency, not a
defect.

**Positive (not a finding):** the "No masking" rule (scope §3) is the one place a
blanket `NOTICE→EXCEPTION` replace is genuinely dangerous — s007 has **13**
`WHEN OTHERS` handlers, s006 has **9** — and the prompt handles it *precisely*,
mirroring the S015/S016 discipline (keep the narrow expected-errcode `[PASS]`,
drop `WHEN OTHERS → [FAIL]` that would swallow a deliberate
`…SUCCEEDED (P0001)`, keep genuine e2e catch-alls as `RAISE EXCEPTION`). This is
the correctness-critical instruction and it is correct.

---

## Lens coverage statement (§3 A–J)

- **A · Constitutional** — PASS. Test-only; SOUL red lines (trust≠number,
  Gathering/Person) untouched; ADR-015 append-only *verified* by s007's
  rollback-eats-audit assert (which the prompt orders preserved); ADR-014 human
  revocation referenced. No Bible edit. Confirmed `SOUL.md:30,69-72`.
- **B · Correctness** — PASS. The convert-mechanism-not-logic rule + the
  `WHEN OTHERS` handling are correct; the only real footgun is handled (R017-F3
  positive note).
- **C · Security** — PASS. s006's anon PIN surface asserts (S013-F0 per-RPC
  throttle placement: assert-before-crypt on download/sync, crypt-first on
  check_in) are explicitly ordered preserved and "do not unify." Correct.
- **D · Architecture** — PASS. No stack drift, no new dependency, forward-only,
  no premature infra.
- **E · Scope** — PASS (exemplary). Two files, explicit out-of-scope block,
  "product bug found → STOP and report, do not fix," "no test-expansion."
- **F · Testing integrity** — PASS. This *is* the task: NOTICE→EXCEPTION with
  proven non-zero exit on a deliberate break, + chain-wide `0 residual [FAIL]`
  final grep. The DoD is testable.
- **G · Prompt quality** — PASS with F1/F2/F3 polish. See prompt-hardening below.
- **H · Tooling/agent/framework** — PASS. Routing correct: testing → `zuka-tester`
  (intent-preservation + non-vacuity), + optional `zuka-security` for s006's anon
  PIN. Both offered, founder-waivable by name. No misapplied/missing agent. (F3:
  framework unnamed.)
- **I · Reality/Africa-first** — N/A to change (no runtime/latency surface). The
  MVP proofs are *guarded* by the suites being hardened (3-tap ticket via s007,
  check-in via s006), so hardening them protects the proofs.
- **J · Innovation/forward** — see below. Headline: after S017, pivot to product.

---

## Prompt-hardening (lens G deliverable)

The prompt needs **no structural rewrite** — it is safe to run unchanged. Three
optional one-line insertions would tighten it:

1. **(F1)** After scope §4's "S004–S017 sweep" clause, add: *"the 11 suite files
   are `s004`–`s014`; S015–S017 hardened existing suites and added none."*
2. **(F2)** Prepend preflight step 1 with an explicit connectivity gate:
   `psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c 'SELECT 1' || { echo
   "DB down — start local PG before running S017"; exit 1; }`.
3. **(F3)** Optionally tag the prompt **TAG** (quick constrained task) in the
   lineage note.

None are blocking; the founder may run S017 as written and fold these in only if
convenient.

---

## Tooling optimization report (lens H)

- **Correctly routed:** `zuka-tester` as the lead gate (this is a test-integrity
  task), `zuka-security` as the optional second lens for s006's anon PIN surface.
  Both are named with a waiver path. This matches CLAUDE.md's routing
  (`error_triage/testing → zuka-tester`; anon surface → security lens).
- **Available-but-unused that would help:** none material for a test-only
  back-port. `zuka-reviewer` (schema/ADR deviation) is correctly *not* invoked —
  there is no schema change.
- **Standing R001–R011 blind-spot cross-check:** the s007 target *is* the
  `zuka-legal` money-routing/settlement gap (R007) — but S017 only hardens the
  *test*, it does not touch settlement logic, so no legal gate is owed here. The
  settlement lens remains owed by a **product** payments session (ADR-026), not
  this one. Flag carried forward, not chargeable to S017.
- **Adoptable optimization (ranked):**
  1. Bake F2's DB-connectivity probe into the **shared preflight** in
     `_TEMPLATE.md` so every future psql-based session inherits the "DB down ≠
     test failed" distinction. (One edit, chain-wide benefit.)
  2. After S017, the test-hardening playbook (S015/S016/S017) is complete and
     repeatable — worth a one-paragraph `docs/skills/` note *"NOTICE→hard-fail
     back-port: mechanism-only, drop WHEN OTHERS masking, prove teeth on a
     scratchpad copy"* so it is a citable skill, not tribal knowledge across
     three session archives. (Low effort, retires the pattern into a skill.)

---

## Innovation register (lens J — DRL-gated)

- **harden-now:** F1/F2 prompt clarity (above). No product change.
- **innovate-when-ready:** none introduced by S017 (it adds no capability).
- **Reality/prioritisation advisory (the forward call):** S015→S016→S017 are
  three back-to-back test-only sessions. S017 is the *right* one to close the
  last debt — but it is also the natural **terminus** of the hardening arc. Its
  own §6 pivots to product (Vendor Session B, `tx_ref` index, Cloudflare
  edge-limit, or a feed build once `CONCEPT_Signal_Gatherings` lands). Endorse
  that pivot: **do not schedule a fourth test session.** This is an advisory to
  the founder, not a finding against the prompt.

No new concept doc is warranted — S017 introduces no new mechanic or entity. (The
`docs/skills/` back-port note in the tooling report is the only durable artefact
worth authoring, and it is optional.)

---

## Definition-of-Done checklist (§6)

- [x] **Executive verdict** — PASS + constitutional PASS + the one next thing.
- [x] **Findings register** — R017-F1 (LOW), F2 (LOW), F3 (ADVISORY); most-severe
      first; each with file:line, scenario, fix.
- [x] **Prompt-hardening** — 3 optional one-line inserts; no structural rewrite
      needed; prompt is safe to run as-is.
- [x] **Tooling optimization report** — routing assessed (correct); 2 ranked
      adoptable improvements.
- [x] **Innovation register** — harden-now vs innovate-when-ready; the pivot
      advisory.
- [x] **Durable docs authored** — none warranted (optional `docs/skills/`
      back-port note logged, not authored — no new concept/entity).
- [x] **ADRs this implies** — none. (Settlement ADR-026 remains owed by a future
      *product* payments session, not S017.)
- [x] **Coverage statement** — every lens A–J run above (I marked N/A with
      reason).
- [x] **Review-debt reconciliation** — debt CLEAR; S017 was PLANNED (pre-flight,
      not results); no remaining debt.
- [x] `RESUME STATE` — N/A, review finished in one sitting.

---

---

## RESULTS AUDIT (added 2026-07-04 — S017 executed; R017 upgraded pre-flight → results audit)

S017 ran between the pre-flight above and this addendum. The build session's
completion report was audited against **on-disk source**, not trusted. **Every
claim verifies:**

| Claim | Independent check | Result |
|---|---|---|
| s006 6→31 exc, 0 `[FAIL]`-sink | `grep -c` on live file | **31 / 0** ✅ |
| s007 1→30 exc, 0 `[FAIL]`-sink | `grep -c` on live file | **30 / 0** ✅ |
| 0 residual `[FAIL]`-sink chain-wide | `grep -rcE` all 11 suites | **0 anywhere** ✅ |
| only 2 test files touched | `git status --short` | s006+s007 only (doc edits pre-date S017) ✅ |
| mechanism-only (logic unchanged) | `git diff` filtered for value/comparison changes | **only added comments**, no literal/comparison/expected-value change ✅ |

**Two-pass invariant spot-check (money + anon surface, per §4):**
- **s007 `[11]` rollback-eats-audit (trap #3 / ADR-015):** `[PASS]` still requires
  `MISMATCH ∧ PAYMENT_PENDING ∧ PaymentIntentFailed=1 COMMITTED` — the append-only
  event must survive the tx. `ELSE` and the `WHEN OTHERS` both → `RAISE EXCEPTION`;
  the `WHEN OTHERS` is a *genuine* catch-all (RPC must return, never raise), so a
  regression re-introducing the audit-eating exception now **aborts**. Preserved +
  enforced. `s007…:386-394`.
- **s006 `[9]/[10]` non-exposure:** `insufficient_privilege → [PASS]` denial
  handlers intact; the `ELSE` (anon / non-owner *saw rows*) → `RAISE EXCEPTION`, so
  a real exposure aborts. `s006…:462-489`.
- **s006 `[4]/[8]` expected-rejection:** deliberate `…SUCCEEDED` →
  `RAISE EXCEPTION`; narrow errcode (`check_violation` / `insufficient_privilege`)
  stays the only `[PASS]`; `WHEN OTHERS → [FAIL]` masking **dropped** so a
  deliberate P0001 propagates. Exactly the S015/S016 no-masking discipline.

**Teeth:** build session proved both suites exit non-zero on a deliberate break
(scratchpad copies, discarded) — consistent with the 0-residual-sink state on disk.

**Results verdict: PASS.** Faithful, mechanism-only, complete; the money-path
(ADR-015 append-only) and anon-PIN / trust-non-exposure invariants are preserved
and now *enforcing*. This closes **R007-F4** (s007 the most toothless suite) and
the last of the **R005-F1 → R010-F1** NOTICE-only debt, chain-wide.

**Finalize gate (§5.0 / R016-J1) — CLEARED:** at *audit* time S017 was
uncommitted / `status: PLANNED` (the exact stall R013/R016 caught). The founder
then confirmed conclusion and the S017 session was finalized: committed
forward-only at **`aaca9b3`** (`test(S017): s006/s007 hard-fail back-port …`,
no AI trailer), front-matter flipped to `status: DONE` with the filled §4/§4a/§7
record appended, and a build row added to `docs/sessions/_INDEX.md`. All three
gate conditions (committed · recorded · indexed) now hold — **S017 is genuinely
DONE**, no finalize-stall this time.

**Gate note (§4a):** `zuka-tester` may be **waived by name** with *this results
audit standing in* — the same precedent R016 set for S016 (independent
from-scratch verification: faithful mechanism-only conversion confirmed by diff,
non-vacuous vs live counts, money + anon invariants spot-checked, teeth
consistent). Running `zuka-tester` anyway is strictly additive, not required.

---

## Hand-off

```
REVIEW R017 — DONE  (target S017 — pre-flight PASS + results audit PASS)
Verdict:    PASS · prompt safe to run; executed output verified faithful (evidence-anchored)
Findings:   0 CRIT / 0 HIGH / 0 MED / 2 LOW (+1 ADVISORY) → docs/session-reviews/S017_review.md
Results:    s006 31/0, s007 30/0, 0 [FAIL]-sink chain-wide; mechanism-only; ADR-015 + non-exposure preserved
Gate:       zuka-tester waivable by name (this audit stands in — R016 precedent)
Caveat:     S017 still UNCOMMITTED/PLANNED — not DONE until committed+recorded+indexed (§5.0 R016-J1)
Prompt:     ok as-is (3 optional one-line hardening inserts offered)
Next build: finalize S017 → then PIVOT TO PRODUCT (Vendor B / tx_ref index / feed); no 4th test session
Debt:       none, caught up
Resume:     none
```
