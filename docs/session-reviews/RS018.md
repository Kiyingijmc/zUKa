---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R018"
date:           "2026-07-05"
slug:           "review-of-S018"
parent_session: "S018"
status:         "DONE"
task_domain:    "meta_review"
review_target:  "S018"
target_state:   "EXECUTED_UNFINALIZED"   # code written+reviewed+gated; not yet committed/indexed (§5.0)
resume_of:      "none"
verdict:        "PASS"                    # substance clean; DONE not real until finalized (see caveat)
# ─────────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · R018
### Review **R018** · 2026-07-05 · target = **S018** (`vendor-commission-lock`)

## Ground truth
- **Review-debt gate: CLEAR.** R001–R017 reviewed S001–S017 in order; **S018 is the
  head of the queue** (the only un-reviewed DONE-in-substance session). No gap skipped.
- **Target state: EXECUTED-BUT-UNFINALIZED.** The S018 prompt is committed
  (`0d6a84c`); the *code* — `20260705100000_commission_debt_ledger.sql`,
  `20260705100001_fn_commission_debt_ledger.sql`, `s015_commission_debt_ledger.sql`,
  and a one-line append to `14_Ticketing_Commerce.md` — is written, gated, DoD-filled,
  but **not yet committed or `_INDEX`-recorded** (the R013/R016-J1 finalize window).
  Audited source-of-truth from the working tree (migrations/tests ARE the truth).
- **Shipped scope == claimed scope.** The five §2 deliverables, exactly; the OUT-of-
  scope set (`check_in_ticket`, `vendor_presence`, `reputation`, Flutterwave path) is
  untouched (git diff; `zuka-reality-checker` SHIP). One authorized deviation: RLS uses
  a **new** owner-only helper `_vendor_company_ids_owned_by_caller()` rather than reusing
  S011's owner-or-team helper — founder-ruled plan-gate judgment call #2, correct.

---

## Executive verdict — **PASS** · constitutional-conformance **PASS**

S018 is the strongest plan-to-code correspondence in the chain to date: every one of
the four plan-gate fold-ins is present and correct in the SQL, all relevant platform
traps are avoided by construction, the test suite has real teeth (14 hard-fail
assertions, zero vacuous NOTICE-sinks, zero `WHEN OTHERS` masking), and — the headline
tooling result — **the full money-domain gate set actually ran**, closing the standing
R007 money-routing/settlement blind spot the R001–R011 chain repeatedly flagged
(`zuka-legal` PASS: non-aggregator posture confirmed). Money posture is clean: the
ledger records a debt owed **to Zuka** (its own B2B fee), never buyer→vendor money;
Africa-first is respected (the scan-time read stays a single indexed boolean — no live
aggregate added to check-in). No CRITICAL or HIGH findings.

**The single most important next thing:** finalize atomically — commit the Bible
registry edit + both migrations + the test **in one commit** (the same-commit registry
convention only holds if they land together), then ensure **Session D closes R018-F1**
(the settle RPC must assert a confirmed PSP amount before the real webhook can call it).

**Finalize caveat (state note, not a defect):** at audit time S018 is uncommitted /
`status: PLANNED`. Per §5.0 (R016-J1), *uncommitted = IN_PROGRESS, never DONE*. The
work is verified-correct; it becomes DONE only on commit + front-matter `DONE` + an
`_INDEX` row. That finalization is the build session's action, not the reviewer's
(precedent: R017 on S017).

---

## Findings register (most-severe first)

### R018-F1 · MED · lens C (security, forward-guard) · CONFIRMED
`settle_commission_debt()` takes no payment reference or amount and asserts none
(`20260705100001_fn_commission_debt_ledger.sql:157-216`). It clears the debt **on
being called** — it does not verify that a real PSP payment of the outstanding actually
occurred.
- **Failure scenario:** Session D wires a Flutterwave vendor-fee webhook to call
  `settle_commission_debt(company)`. A spoofed/misrouted/replayed webhook (or one
  confirming a *smaller* payment) clears the *entire* outstanding balance — a vendor
  goes `fee_cleared = true` without having paid. Idempotency protects against
  double-*settlement*, not against settling-without-proof-of-payment.
- **Fix (Session D, not C):** the webhook path must assert the confirmed PSP amount
  ≥ outstanding before calling settle, **or** `settle_commission_debt()` gains a
  `p_payment_ref` + `p_amount_ugx` it asserts against the balance (and stores the ref
  for reconciliation/replay-idempotency at the ledger layer).
- **needs-ADR?** No — a Session D build requirement. Not a C defect (no webhook exists
  yet). This is the R007 money-routing lens correctly applied *forward*.

### R018-F2 · MED · lens F (testing, chain-wide) · CONFIRMED
No true two-session concurrent-write proof of the `FOR UPDATE` path. Lock-before-compute
is present and correct in **both** the derivation trigger (`fn…:73-76`) and `settle`
(`fn…:176-179`); the sequential multi-write chain (tests [5]–[9]) proves the aggregate
recomputes correctly. But the *concurrent contention* path is only static-inferred.
- **Failure scenario:** a real accrual/settlement race regression (e.g. a future edit
  moving the lock after the balance read) would pass the whole suite — the tests cannot
  observe two transactions interleaving.
- **Fix:** the deferred `dblink`/`pg_background` two-session harness (backlog). This is
  the **pre-existing R010-F2 / S010 gap recurring** (S009/S010/S013 shipped with it);
  honestly carried by S018 as a `[~]` partial DoD, not a false checkbox. Not a new S018
  defect — but it now blocks *honest* verification of every money/lock path (see lens H).
- **needs-ADR?** No — a tooling/test-infra investment.

### R018-F3 · LOW · lens F (testing) · CONFIRMED
`settle` is exercised positively only as owner/superuser; the security-critical
*negatives* ([10] anon + authenticated denied EXECUTE) are present, but there is no
positive `SET LOCAL ROLE service_role` execution — which would also confirm `FORCE RLS`
+ default-deny does not block the SECURITY-DEFINER insert path for the *actual* grantee.
- **Fix:** add a `SET LOCAL ROLE service_role; SELECT settle_commission_debt(...)`
  positive case. Belt-and-suspenders; the design is correct (service_role has BYPASSRLS).

### R018-F4 · LOW · lens B (correctness, robustness) · CONFIRMED
`settle` returns a **literal** `fee_cleared = true` (`fn…:200,214`) rather than the
derived post-write value. Correct today — a full settlement always lands the balance at
exactly 0, so `fee_cleared` is unconditionally true afterward — but it would silently
misreport if a partial-settlement mode is ever introduced (the ledger schema already
supports partial amounts even though the RPC does not).
- **Fix (whenever partial settlement lands):** return the derived value, or re-`SELECT`
  `vendor_company.fee_cleared` post-insert. Note for Session D.

### R018-F5 · LOW · lens G (prompt) · CONFIRMED
The §4 DoD line *"concurrent accrual/settlement leaves the cache consistent (`FOR
UPDATE` path tested)"* set a bar the codebase has **no harness to meet** (the S010 gap).
The build honestly absorbed the over-promise by marking it `[~]` partial — but the
prompt itself should have scoped the assertion to the testable claim. Prompt-hardening
diff below.

### R018-F6 · ADVISORY · lens A (constitutional touch) · CONFIRMED
S018 edits a **Bible volume** — `14_Ticketing_Commerce.md:233` — appending
`· VendorCompanyLocked · VendorCompanyUnlocked` to the Vol 14 Ch15 event registry. This
is legitimate: the diff is a pure one-line enumeration append (no doctrine changed), it
follows **S010 precedent** (`f41414a` added `PaymentIntentFailed/ScannerSessionCreated`
identically, accepted through R010), and the **founder-approved plan-gate explicitly
blessed it**. Flagged only so it is consciously blessed and the commit keeps the Bible
edit atomic with the emitting code (see verdict).

---

## Prompt-hardening (lens G)

One targeted diff to the S018 §4 DoD, closing R018-F5 — distinguish the testable claim
from the harness-dependent one so a future money/lock prompt doesn't set an unmeetable bar:

```diff
- - [ ] **`fee_cleared` derivation is correct and race-safe** — accrual → `false`;
-       settlement → `true` only if no other unsettled accrual remains (both cases
-       tested); concurrent accrual/settlement leaves the cache consistent (`FOR UPDATE`
-       path tested). The scan-time read stays a single indexed boolean (no live query).
+ - [ ] **`fee_cleared` derivation is correct** — accrual → `false`; settlement → `true`
+       only if no other unsettled accrual remains (both cases tested); the sequential
+       multi-write recompute is proven. The scan-time read stays a single indexed
+       boolean (no live query).
+ - [ ] **Lock-before-compute is present** — `FOR UPDATE` precedes the balance read in
+       both the trigger and `settle` (proven by code inspection). NOTE: a *true*
+       two-session concurrent-write proof needs the deferred dblink/pg_background
+       harness (R010-F2) — assert lock ordering, and carry the concurrency-coverage
+       gap to backlog rather than claiming it tested.
```

Everything else in the S018 prompt is exemplary and needs no change: mandatory plan-gate,
correct context-load order, explicit OUT-of-scope, named-and-mandatory money gates,
trap enumeration (#1/#2/#3/#5), the §5.0 blocking finalize gate, and a testable DoD.

---

## Tooling / agent / framework optimization (lens H)

**The standing-charge win.** The full money-domain gate set ran — `zuka-legal` +
`zuka-security` (mandatory) + `zuka-backend` + `zuka-tester` + `zuka-reviewer` +
`zuka-reality-checker`. This **closes the R007 blind spot** the R001–R011 chain named
(the money-routing/settlement legal lens that never ran on S007 payments). `zuka-legal`
confirmed non-aggregator posture on the actual schema, not from memory. Gates added real
value, not ceremony: `zuka-security` caught the LOW (missing `REVOKE` on the trigger fn,
fixed in-session) **and** raised the MED forward-guard (R018-F1); `zuka-tester` narrowed
`WHEN OTHERS` → specific errcode in tests [1]/[2]. Framework fit: the money-trade-off
plan-gate reasoning was PACT-shaped, appropriate.

**The one concrete optimization (ranked #1):** build the **two-session concurrency test
harness** (`dblink` / `pg_background`). It is currently backlog, but it has now gone
unmet across **S009, S010, S013, and S018** — every money/lock path in the codebase
rests its race-safety claim on static review alone (R010-F2, R018-F2). It has crossed
from "nice to have" to "the thing blocking honest verification of the Crown-Jewel money
paths." Recommend elevating it from a backlog line to a **named test-infra session**
before the next lock-bearing money session (Session D's webhook is one). This is the
highest-leverage toolchain investment available.

**Secondary:** none. Agent routing, plugin use (supabase), and skill consultation were
fit-for-purpose; no misapplied or redundant tooling observed.

---

## Innovation register (lens J)

- **Harden-now:** R018-F1 (Session D PSP-amount assertion) and R018-F2/the concurrency
  harness (test-infra session). Both are closing known gaps, not new capability — DRL-safe.
- **Innovate-when-ready:** R018-F4 (derivation-read return for a future partial-settlement
  mode) — DRL none, safe whenever partial settlement is actually wanted; do not build the
  partial-settlement path ahead of a real need (Ch3G's "instant full unlock, no appeal
  queue" is the intended MVP simplicity — respect it).
- **No dormant capability was over-built.** The trigger-as-invariant choice (derivation
  enforced at the data layer so Session B's accrual just inserts a row) is a genuinely
  good, forward-safe design decision worth carrying as the pattern for B.

## Durable docs authored — **none** (justified)
S018 is a well-scoped build, not a novel mechanic or entity — nothing here is a reusable
concept that would rot inside this report. The adjacent concepts already exist
(`DESIGN_Vendor_Marketplace.md`, `CONCEPT_In_Event_Vendor_Marketplace.md`). Authoring a
concept doc would be low-value doc-spawning (guardrail §5). Findings live here; the two
forward items belong in `_INDEX` backlog (the build session is writing them).

## ADRs this implies — **none new**
R018-F1 is a Session D build requirement, not a constitutional change. The Bible
registry append (R018-F6) is covered by existing convention + S010 precedent + the
approved plan-gate; it does not need a fresh ADR.

## Coverage statement — all lenses run
A (constitutional) ✓ · B (correctness) ✓ · C (security) ✓ · D (architecture/stack) ✓ ·
E (scope) ✓ · F (testing) ✓ · G (prompt) ✓ · H (tooling) ✓ · I (reality/Africa-first) ✓ ·
J (innovation) ✓. Two-pass adversarial applied to the money/settle path (correctness →
"how do I clear a debt without paying" → R018-F1).

## Review-debt reconciliation
S018 was the oldest (and only) un-reviewed DONE-in-substance session — no gate waiver
needed. **Debt is now CLEAR through S018.** Next review owed: **R019**, when S019 lands
(the S018 prompt sets S019 = Vendor Session B; alternatives: `tx_ref` index R007-F2,
Vendor Session D, Cloudflare edge rate-limit). The concurrency harness (R018-F2/R010-F2)
is carried as standing debt for the next money/lock session to consume.

---

## Hand-off

```
REVIEW R018 — DONE  (target S018 — vendor-commission-lock)
Verdict:    PASS · money-domain build correct, race-safe by construction, teeth-tested;
            full money-gate set ran → closes the R007 settlement blind spot
Findings:   0 CRIT / 0 HIGH / 2 MED / 3 LOW / 1 ADVISORY → docs/session-reviews/S018_review.md
            F1 settle needs PSP-amount assert (Session D) · F2 concurrency proof gap (R010-F2, chain-wide)
Prompt:     hardened (1 diff — scope the concurrency DoD line to the testable claim)
Tooling:    build the dblink/pg_background two-session concurrency harness — now blocks
            honest verification of every money/lock path (S009/S010/S013/S018)
Authored:   none (well-scoped build; no reusable concept to persist)
Caveat:     S018 EXECUTED-but-UNFINALIZED — not DONE until committed (Bible+2 migrations+test
            atomic) + status:DONE + _INDEX row (§5.0 / R016-J1)
Next build: S019 — Vendor Session B (credential + activation; must not disturb S013-F0 throttle)
Debt:       none un-reviewed; caught up through S018
Resume:     none
```
