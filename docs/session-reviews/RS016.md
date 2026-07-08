# ZUKA — Master Engineering Review · R016
### Review **R016** · 2026-07-04 · target = **S016** (`s008-s009-hardfail-backport`)

- **Reviewer:** Master Engineering Reviewer (Opus 4.8)
- **Target state:** **PLANNED / UNFINALIZED** — implementation exists and is
  verifiably green in the **working tree**, but the session was never concluded:
  frontmatter is `status: PLANNED`, there is **no commit**, **no `_INDEX.md` row**,
  and the §4/§4a checklist + §7 hand-off are still empty template placeholders.
  This is the **same posture S013 was in at R013** — review the implementation as
  built, and flag the finalization gap as the headline.
- **Class:** light in domain (test-only, `drl_impact: none`), but the target is
  *not concluded*, so the verdict distinguishes **the work** (sound) from **the
  session** (unfinished).
- **Method:** live re-run + source-of-truth. I independently reproduced the entire
  verification this session (ran both suites, proved the teeth by deliberate break,
  ran the full S004–S016 sweep, and confirmed the working-tree scope).

---

## Executive verdict

**CONCERNS — the work PASSES; the session is UNFINALIZED.** The s008/s009 hard-fail
back-port itself is correct, non-vacuous, and green — I verified every claim
independently (below). But S016 was never concluded: **nothing is committed**, the
session prompt is still `PLANNED`, and there is no `_INDEX.md` ledger row. So the
chain's audit invariant ("a DONE session is committed + indexed") is currently
violated for S016, and a `git stash`/`checkout` or a fresh clone would silently lose
the entire session's work. Constitutional conformance of the *code* is PASS; the
*process* state is FAIL until it is finalized.

**The single most important thing to do next (blocking for "DONE"):** finalize S016
— commit the two test files with a clear message, set the prompt `status: DONE`,
append the filled §4/§4a checklist + §7 hand-off, and add the `_INDEX.md` build-row
(+ the R015/R016 ledger rows). Until then S016 is IN_PROGRESS, not DONE.

---

## Independent verification (I reproduced every claim this session)

| Claim (from the working-tree state / narration) | Independent result |
|---|---|
| both suites exit 0, zero FAIL/ERROR | ✅ s008 exit 0 (24 PASS), s009 exit 0 (14 PASS) |
| teeth: s008 = 31, s009 = 15 `RAISE EXCEPTION` (was 0/0) | ✅ exact match |
| zero residual NOTICE-only `[FAIL]` in either | ✅ 0 / 0 |
| 8 `WHEN OTHERS` in s008 = legit e2e/anon-feed catch-alls, all now `RAISE EXCEPTION` | ✅ 8, all hard-fail (mirror s005 [18] pattern) |
| teeth proven — break one assertion → non-zero exit | ✅ corrupted **scratchpad copies** → **exit 3**, exact `[FAIL]` surfaced as `ERROR:`; real files untouched (copies removed) |
| full S004–S016 non-regression sweep green | ✅ **11/11 green** |
| only the two test files touched, no product code | ✅ among code, only `s008`+`s009` differ vs HEAD; **zero migrations/RPC/RLS/table** changed |

**The back-port is real and the chain S004–S016 genuinely bites.** s008/s009 were
the last two NOTICE-only suites; the chain-wide R005-F1 → R010-F1 NOTICE-only debt
is now retired except the explicitly-logged `s006` residual.

---

## Findings register (most-severe first)

### F1 · HIGH · CONFIRMED · lens E/process (session not finalized — audit-chain invariant violated)
**S016 is `status: PLANNED`, uncommitted, and absent from `_INDEX.md`, yet its work is complete — the chain has an unrecorded, uncommitted DONE-in-substance session.**
- **Where:** frontmatter `S016-…-backport.md:7` (`status: "PLANNED"`); `git log`
  shows **no S016 commit** (last commit touching s008/s009 is S011's `bcfc8cf`);
  `grep '^| S016 ' docs/sessions/_INDEX.md` → **empty** (the debt-grep only "saw"
  S016 because S015's DONE row *references* it as the next candidate); the archive
  file has **0** finalization markers (no `COMPLETION RECORD`, no filled §4, no
  `SESSION S016 — DONE`).
- **Failure scenario:** the entire session's product (two hardened suites) lives only
  as uncommitted working-tree edits. A `git checkout -- .`, `git stash` drop, a
  branch switch, or a fresh clone **silently destroys it**, and because there is no
  `_INDEX.md` row, the audit chain would show S015 → (nothing) with no trace it ever
  existed. The R-series debt gate itself was momentarily fooled (the S016 "DONE" in
  the earlier grep was a false positive from S015's reference text).
- **Fix (the finalize checklist — exactly the target's own §6):**
  1. `git add supabase/tests/s008_discovery_tiers_geo.sql supabase/tests/s009_payment_expiry_sweep.sql`
     and commit forward-only, clear message, no AI trailer (e.g. `test(S016): back-port
     s008/s009 NOTICE-only → hard-fail — retire chain-wide R005-F1 debt`).
  2. Set `S016-…-backport.md` frontmatter `status: DONE`; append the filled §4/§4a
     checklist + §7 hand-off (all boxes are satisfiable — I verified them).
  3. Add the S016 build-row to `docs/sessions/_INDEX.md`; tick the S016 backlog line;
     carry the R015/R016 ledger rows.
  4. Refresh `docs/sessions/NEXT.md` with the S017 prompt (candidates already queued
     in the target's §6: Vendor Session B, `tx_ref` index, Cloudflare rate-limit,
     `s006` residual clean-up, or the feed build once its design lands).
- **needs-ADR? No.** This is a process/finalization defect, not a design one. **HIGH**
  because the loss window is real and the audit chain is currently inconsistent — not
  CRITICAL because the work is correct and recovery is a mechanical finalize, nothing
  is broken in production.
- **Note:** this exactly mirrors **R013-F** (S013 was also PLANNED/uncommitted at
  review time). It is becoming a **recurring pattern** — see the tooling section.

### F2 · LOW · CONFIRMED · lens F (scope vs the DoD's "S004–S016" claim, while unfinalized)
**The target DoD asserts "Full S004–S016 non-regression green," but S016 contributes no committed suite of its own — the sweep is S004–S014 files (11), with S015/S016 being repairs to earlier suites.**
- **Where:** DoD `S016-…-backport.md:172`; the sweep is `s004…s014` (S015 repaired
  s004/s005, S016 hardens s008/s009 — neither adds an `s015`/`s016` file).
- **Assessment:** not a defect — the phrasing "S004–S016" denotes the *chain of
  sessions* whose cumulative test surface is green, which is true (11/11). Flagged only
  so the eventual `_INDEX.md` row states it precisely ("full S004–S014 suite sweep
  green; S016 = the s008/s009 hardening within it") rather than implying 16 suite
  files exist. **needs-ADR? No.**

### F3 · ADVISORY · CONFIRMED · lens F (residual, correctly scoped out — confirm carry)
**`s006` still has residual NOTICE-only assertions (partial back-port from S013).**
- The target correctly scoped this out (§ out-of-scope, `:128-130`) and logged it. It
  is now the **last** NOTICE-only residue in the chain. Carry it as the standing
  clean-up candidate (a natural S017/S018 micro-task). No action on S016.

---

## Prompt-hardening (lens G)

The S016 prompt is **strong** and near-identical in shape to S015's (which worked):
reproduce-before-convert PREFLIGHT, "no masking" discipline lifted from S015, the
money-adjacent `s009` assertions (capacity release, `PaymentIntentExpired`, the
`FOR UPDATE` race — R009-F3's teeth) explicitly called out to preserve faithfully,
and a clean out-of-scope block. **The prompt is not the problem — the session's
non-conclusion is.** One structural hardening applies to *this whole prompt family*
(S013/S016 both stalled at PLANNED):

**Add a terminal, non-optional finalize gate to §5/§6 of the build template**
(`docs/sessions/_TEMPLATE.md`), so "DONE" is unreachable without it:

```diff
  ## 5 · CONCLUSION GATE
+ 0. **Finalize-or-it-didn't-happen (blocking):** before claiming DONE, the session
+    MUST have (a) committed its code with a clear message, (b) set this file's
+    frontmatter status: DONE + appended the filled §4/§4a + §7, and (c) added its
+    _INDEX.md row. A session whose work is only in the working tree is IN_PROGRESS,
+    never DONE. State the commit sha in the hand-off.
```

That single gate would have prevented both R013-F and R016-F1.

---

## Tooling / agent / skill / framework optimization (lens H)

- **Routing:** correct for `task_domain: testing` — `zuka-tester` is the lead the
  prompt names. (Whether the gate actually ran cannot be confirmed from the
  unfinalized record — there is no filled §4a — which is itself a symptom of F1.)
- **Recurring process gap (ranked #1 optimization, now with two data points):**
  **S013 and S016 both stalled at `PLANNED`/uncommitted with the work done.** This is
  no longer a one-off. The fix is structural, not per-session: the **finalize gate**
  above, plus a lightweight **chain-integrity check** the reviewer (or a pre-commit
  hook) can run —
  ```bash
  # any archive prompt marked DONE must have a matching _INDEX row AND a commit;
  # any prompt with uncommitted working-tree code must NOT still say PLANNED silently.
  ```
  Adopting this closes the exact hole that made the R014→R016 debt-gate briefly
  misread S016 as DONE.
- **Optimization #2 (carried from R014/R015):** gate-verdict provenance artifact —
  doubly relevant here, since S016's §4a gate verdicts are simply *absent*.

---

## Innovation register (lens J)

- **J1 · harden-now (process):** the finalize gate + chain-integrity check (lens
  G/H). Highest leverage — it prevents a whole class of lost-work/inconsistent-audit
  incidents. DRL: none (tooling).
- **J2 · harden-now:** finalize S016 itself (F1). DRL: none.
- **No innovate-when-ready items, no concept doc** — a test back-port produces no new
  reusable mechanic/entity. Nothing to author (correct).

---

## Known-trap checklist (§4) — result

| # | Trap | Verdict for S016 |
|---|------|------------------|
| 6 | NOTICE-only vacuous tests | **This session's whole point** — s008 (0→31) and s009 (0→15) now hard-fail; teeth proven by break→exit-3; non-vacuous vs real seeds. Retires the chain-wide NOTICE-only debt (only `s006` residual remains, logged). |
| 3 | INSERT event + RAISE same tx | **N/A** — suites are `BEGIN..ROLLBACK`, no committed events. s009's `PaymentIntentExpired` assertion reads the emitted event within the tx, then rolls back. |
| 5 | Forward-only migrations | **Pass** — no migration (test-only). |
| others | — | **N/A** — no product surface, money movement, or new anon path. |
| — | **Finalize gate (F1)** | **FAIL** — uncommitted, unindexed, `PLANNED`. The one box that isn't green. |

---

## Coverage statement (lenses A–J)

- **A · Constitutional** — PASS (code). ADR-015 honoured (ROLLBACK-scoped, no
  committed events); s009's money-adjacent assertions preserved faithfully;
  terminology intact; no DRL impact.
- **B · Correctness** — PASS. Conversion is mechanism-only (NOTICE→EXCEPTION), intent
  preserved; verified green + teeth.
- **C · Security** — PASS. No new surface; s008's anon-feed assertions still enforce
  zero-login discovery bounds.
- **D · Architecture** — PASS. Pure test files, no drift, no deps.
- **E · Scope & process** — **CONCERNS (F1)**. Code scope is clean (two files, no
  product change); **process is incomplete** (uncommitted/unindexed/PLANNED).
- **F · Testing integrity** — PASS. Hard-fail, non-vacuous, no masking (the 8 s008
  `WHEN OTHERS` are legit catch-alls, now all raising). F2/F3 are phrasing/residual
  notes.
- **G · Prompt quality** — strong prompt; the gap is the missing finalize gate (a
  template-level fix, not an S016 prompt defect).
- **H · Tooling** — routing correct; **recurring finalize-stall pattern** is the top
  optimization.
- **I · Africa-first** — N/A (test-only).
- **J · Innovation** — J1 (finalize gate) + J2 (finalize S016); nothing to author.

All lenses run or justified N/A.

---

## Review-debt reconciliation

- **Before R016:** R001–R015 reviewed S001–S015 in order (R014, R015 done this
  session).
- **Target:** S016 is the head of the remaining queue. It is **not a committed DONE**
  (F1), but its implementation is complete and verifiable, so — per the R-template's
  PLANNED-vs-DONE rule — I reviewed the *built* artifact as-is and flagged the
  finalization gap, rather than deferring. Reviewing it now (vs waiting for a commit)
  is the right call: it surfaces F1 *before* the work can be lost.
- **Debt remaining after R016:** **none for S001–S016** once S016 is finalized. The
  chain is caught up. Next R-series target is **S017** when it reaches DONE.
- **Standing open items to carry forward:** R014-N1 (discovery nearby aggregate
  bound) + N2 (grant-test robustness); the `s006` residual NOTICE-only clean-up
  (R016-F3); and the **finalize gate** (R016-J1) — recommend it lands in
  `_TEMPLATE.md` before the next build session.

---

## Definition of Done — filled

- [x] **Executive verdict** — CONCERNS (work PASS, session UNFINALIZED); the one next
  thing = finalize S016.
- [x] **Findings register** — F1 (HIGH, finalization), F2 (LOW, phrasing), F3
  (ADVISORY, s006 residual).
- [x] **Prompt-hardening** — the template-level finalize gate (lens G).
- [x] **Tooling optimization report** — recurring finalize-stall pattern (S013+S016)
  + chain-integrity check.
- [x] **Innovation register** — J1 finalize gate, J2 finalize S016; nothing to author.
- [x] **Durable docs authored** — none (correct).
- [x] **ADRs this implies** — none.
- [x] **Coverage statement** — all lenses A–J run/justified.
- [x] **Review-debt reconciliation** — S016 was the queue head; debt clears once S016
  is finalized.
- [ ] **RESUME STATE** — N/A (completed in one sitting).

---

## Hand-off

```
REVIEW R016 — DONE  (target S016)
Verdict:    CONCERNS · the s008/s009 hard-fail back-port is correct + verified green with teeth, BUT the session is UNFINALIZED (PLANNED, uncommitted, no _INDEX row)
Findings:   0 CRIT / 1 HIGH (F1 finalize) / 0 MED / 1 LOW (F2 phrasing) + 1 ADVISORY (F3 s006 residual)
Prompt:     strong; the fix is a TEMPLATE-level finalize gate (prevents the S013+S016 finalize-stall class)
Tooling:    recurring finalize-stall (S013, S016) → add finalize gate + a chain-integrity check
Authored:   none (test back-port; nothing new to persist)
Next build: FINALIZE S016 first (commit + status:DONE + _INDEX row), THEN S017 (Vendor Session B / tx_ref index / Cloudflare rate-limit / s006 residual)
Debt:       none S001–S016 once S016 is finalized — chain caught up
Resume:     none
```
