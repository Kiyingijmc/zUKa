# ZUKA — Master Engineering Review · R015
### Review **R015** · 2026-07-04 · target = **S015** (`s004-s005-nonregression-repair`)

- **Reviewer:** Master Engineering Reviewer (Opus 4.8)
- **Target state:** DONE — committed `da485a8` (test code = only `s004`/`s005`; no
  working-tree drift from HEAD).
- **Class:** **light review** — test-only, product-untouched, `drl_impact: none`.
  Light in breadth, *not* in rigour on the one thing that matters: `s005` is the
  committed proof of **SOUL red line 1** (trust is never a number to the world), so
  that invariant got a full evidence check.
- **Method:** source-of-truth + live re-run. I ran the full S004–S016 sweep myself
  (all green) and independently confirmed the `s005` trust-non-exposure blocks are
  hard-fail **and** non-vacuous.

---

## Executive verdict

**PASS — constitutional conformance PASS.** S015 did exactly what its prompt set
out and honoured its hardest constraint: it realigned the two oldest verification
suites to the live auth-bound schema **and** converted both from NOTICE-only to
hard-fail, **strengthening** the trust-non-exposure proof rather than weakening it.
The standing "non-regression green (asterisk: s004/s005 red)" caveat that every
session since S011 carried is genuinely retired. No product code was touched
(commit `da485a8` = the two test files + session records). Committed teeth match
the record exactly: **s004 = 26, s005 = 21** `RAISE EXCEPTION` (was 0/0).

**The single most important thing to do next:** nothing blocks. This closes
**R005-F1** (s005 trust-non-exposure was NOTICE-only) *with teeth* — verified below.

---

## Independent verification (the crown-jewel check)

`s005`'s trust-non-exposure assertions are enforcing and non-vacuous — confirmed
against the committed file, not the narration:
- `seed_trust_profile(...)` seeds a **real** `trust_profile` row (`s005:95`), so the
  hide-tests are not passing on an empty table.
- **[12]** anon → 0 `trust_profile` rows, else `RAISE EXCEPTION` (`s005:328-332`).
- **[13]** authenticated → 0 rows *even though one exists*, else `RAISE EXCEPTION`
  (`s005:345-349`).
- **[14]** authenticated reading the raw `reliability` dimension → `RAISE EXCEPTION
  '[FAIL] … INVARIANT BREACH'` (`s005:362-366`).
- The narration's teeth demonstration (inject `GRANT SELECT` + a permissive RLS
  policy on `trust_profile` → block [13] aborts exit 3) is consistent with this
  structure and independently plausible; I confirmed the assertions themselves are
  `RAISE EXCEPTION` and target the right columns/roles. **R005-F1 closed with teeth
  — CONFIRMED.**

Full **S004–S016 sweep run this session: 11/11 green** (`s004…s014`; `s015` repaired
`s004/s005`, `s016` = the `s008/s009` work). `s004`/`s005` both exit 0.

---

## Findings register (most-severe first)

### N1 · LOW · CONFIRMED · lens E/verification (orphaned committed test fixture)
**A pre-rewrite `s004` persistent fixture (`zzz-s004-test-venue`) remains committed in the live DB after the rewrite to `BEGIN..ROLLBACK`.**
- **Where:** S015 hand-off watch-out (`S015-…-repair.md:358-362`): the old suite used
  persistent sentinels + `DELETE`; the rewrite uses `BEGIN..ROLLBACK`, so the new
  suite's fixtures no longer persist — but an `zzz-s004-test-venue` row inserted by a
  pre-rewrite run may still sit in the local DB. The new suite uses a different slug
  (`zzz-s004-verify-venue`), so there's no collision.
- **Failure scenario:** harmless today (no collision, ROLLBACK-scoped), but it is
  orphaned state in the shared local DB — a latent surprise for a future suite that
  greps venues or counts discoverable rows without a slug filter. It is *not* in the
  repo (it's DB residue), so it can't be cleaned by a migration cleanly.
- **Fix:** a one-line `DELETE FROM public.venue WHERE slug = 'zzz-s004-test-venue';`
  run against the local DB (not a migration — it's test residue), or simply note it
  as known-benign. **needs-ADR? No.** LOW because it's inert and slug-isolated.

### N2 · ADVISORY · CONFIRMED · lens G (prompt under-anticipated the drift breadth)
**The S015 prompt framed the drift as "7-arg `create_gathering` + `ends_at`"; the real drift was every mutating RPC (S005's auth-binding had rebound all four).**
- **Where:** prompt §2.1 (`S015-…-repair.md:111-114`) vs the results section
  ("wider than the prompt anticipated", `:254-267`): `publish_gathering`/`go_live`
  went 2-arg→1-arg and `issue_ticket` became the `service_role` bypass path — none of
  which the prompt named, forcing a **full rewrite** of `s004` rather than the
  "realign" the prompt scoped.
- **Assessment:** **not a scope violation** — the prompt hedged with "and any other
  drift the preflight surfaces" (`:113`) and the PREFLIGHT explicitly queried the live
  signature (`:71-80`), so the session correctly discovered and handled it. The
  observation is a prompt-quality note for the next drift-repair prompt: when the
  cause is a known re-binding migration (here S005's `20260630160004`), name the
  *migration* as the drift source, not a single symptom — it sets accurate scope
  expectations. Cheap improvement; no action required on S015.
- **needs-ADR? No.**

---

## Prompt-hardening (lens G)

The S015 prompt was **strong and well-fitted** to a test-repair task: it required
reproduce-before-repair (PREFLIGHT ran both suites + queried the live signature),
made the hard-fail conversion the explicitly "load-bearing half", and — critically —
put a constitutional guard rail on the risky part ("s005 guards a red line: if any
repair would change *what* an assertion proves, STOP and flag"). That guard is
exactly why the trust invariant came out strengthened, not softened. One minor
sharpening (N2): name the re-binding migration as the drift source. Otherwise ship
as-is.

---

## Tooling / agent / skill / framework optimization (lens H)

- **Routing:** correct for `task_domain: testing`. `zuka-tester` led (faithful
  conversion, no masking, proofs/guards exercised for the right reasons);
  `zuka-security` correctly pulled in **because** the repair touched the trust
  invariant — it independently confirmed `reliability NOT NULL DEFAULT 0` is what
  makes [14] catch column-level exposure. That is precisely the right escalation: a
  nominally test-only session that brushes a crown jewel gets the security lens. Good
  judgment.
- **No misuse, no missing tool.** The recurring "founder can't independently confirm
  the subagent gates fired" note applies (same as S013/S014); the substance survives
  because the anti-vacuous proof (deliberate break → exit 3 → revert) is the real
  evidence, and I re-ran the sweep myself. Optimization carried from R014 stands
  (gate-verdict provenance artifact) — no new S015-specific tooling gap.

---

## Innovation register (lens J)

- **J1 · harden-now (trivial):** clear the orphaned `zzz-s004-test-venue` DB residue
  (N1). DRL: none.
- **No innovate-when-ready items.** This was a chain-integrity repair, not a feature.
  No new concept/mechanic → no concept doc (correct; nothing to author).

---

## Known-trap checklist (§4) — result

| # | Trap | Verdict for S015 |
|---|------|------------------|
| 5 | Forward-only migrations | **Pass** — no migration at all (test-only). |
| 6 | NOTICE-only vacuous tests | **This session's whole point** — both suites converted 0→hard-fail (s004=26, s005=21); teeth proven by break→exit-3. The chain's oldest NOTICE-only debt (R005-F1) retired with teeth. |
| others | — | **N/A** — no product surface, no money, no new anon path, no events emitted (ROLLBACK-scoped). |

---

## Coverage statement (lenses A–J)

- **A · Constitutional** — PASS. SOUL red line 1 (trust non-exposure) strengthened,
  independently verified; ADR-015 untouched (no events); terminology intact; no
  money/DRL impact.
- **B · Correctness** — PASS. s004 realigned to the auth-bound RPC surface (7-arg
  create / 1-arg publish+go_live / service_role bypass issue); s005 realigned
  (`ends_at` + 7-arg). Both green in my re-run; committed teeth counts match.
- **C · Security** — PASS. Trust invariant proof hardened, not softened; no raw
  dimension became client-readable (zuka-security independently confirmed).
- **D · Architecture** — PASS. Pure test files, no stack drift, no new deps.
- **E · Scope** — PASS. Two files only; s004's full rewrite (vs "realign") justified
  by the drift breadth and stayed within test-only scope; product bugs would have
  been reported (none found). N1 is inert residue.
- **F · Testing integrity** — PASS. Hard-fail, non-vacuous, intent-preserving; the
  load-bearing conversion is real.
- **G · Prompt quality** — strong; one advisory sharpening (N2).
- **H · Tooling** — PASS; correct routing + the right security escalation on a
  crown-jewel touch.
- **I · Africa-first** — N/A (test-only; no runtime surface, no payload).
- **J · Innovation** — J1 harden-now (residue cleanup); nothing to author.

All lenses run or justified N/A.

---

## Review-debt reconciliation

- **Before R015:** R001–R014 reviewed S001–S014 in order; R014 (S014) DONE this
  session.
- **Target:** S015 is the oldest un-reviewed **committed DONE** session — correct next
  target, no gate skip.
- **Debt remaining after R015 (oldest-first):** **S016** — but note S016 is
  **not a committed/finalized DONE** (frontmatter `PLANNED`, no commit, no `_INDEX`
  row); its s008/s009 work exists only in the working tree. R016 (written alongside
  this) reviews that implementation as-is and flags the finalization gap. After S016
  the chain is caught up.

---

## Definition of Done — filled

- [x] **Executive verdict** — PASS + constitutional PASS + R005-F1 closed with teeth.
- [x] **Findings register** — N1 (LOW residue), N2 (ADVISORY prompt-note).
- [x] **Prompt-hardening** — name-the-re-binding-migration sharpening (lens G / N2).
- [x] **Tooling optimization report** — routing correct; the crown-jewel security
  escalation called out as the reference pattern.
- [x] **Innovation register** — J1 harden-now; nothing to author.
- [x] **Durable docs authored** — none (correct; no new concept).
- [x] **ADRs this implies** — none.
- [x] **Coverage statement** — all lenses A–J run/justified.
- [x] **Review-debt reconciliation** — S015 was oldest un-reviewed; remaining: S016
  (unfinalized — see R016).
- [ ] **RESUME STATE** — N/A (completed in one sitting).

---

## Hand-off

```
REVIEW R015 — DONE  (target S015)
Verdict:    PASS · oldest-NOTICE-only debt (R005-F1) retired with teeth; trust non-exposure strengthened + independently verified
Findings:   0 CRIT / 0 HIGH / 0 MED / 1 LOW (N1 orphaned test-venue residue) + 1 ADVISORY (N2 prompt drift-scope note)
Prompt:     strong; one sharpening (name the re-binding migration as the drift source)
Tooling:    routing correct — the zuka-security escalation on a crown-jewel touch is the reference pattern
Authored:   none (test-repair; nothing new to persist)
Next build: none required (J1 = a one-line DB residue cleanup, optional)
Debt:       S016 — but UNFINALIZED (PLANNED/uncommitted); see R016
Resume:     none
```
