---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S016"
date:          "2026-07-04"
slug:          "s008-s009-hardfail-backport"
parent_session: "S015"
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "testing"           # test-suite integrity; no product/schema change
touches_money: false               # test-only — but s009 verifies the payment-expiry
                                   # sweep (capacity release + PaymentIntentExpired);
                                   # preserve those money-adjacent assertions, never weaken
touches_trust_or_identity: false
drl_impact:    "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S016 · 2026-07-04 · "s008-s009-hardfail-backport"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S015**.
>
> **Target selection (founder may redirect before running):** S015 chose this —
> `s008` and `s009` are the **last two NOTICE-only verification suites** in the
> chain (0 `RAISE EXCEPTION` each). They currently PASS, so the S004–S014 sweep is
> green — but green-because-nothing-can-fail is exactly the R005-F1 → R010-F1 debt
> S015 just closed for `s004`/`s005`. Finishing `s008`/`s009` retires that debt
> chain-wide. This is test-only, forward-only, low-risk. **Redirect alternatives,
> all real and queued:** **(b) Vendor Session B** (unblocked since S013; re-touches
> `check_in_ticket`), **(c) the `tx_ref` payments index** (R007-F2), **(d) the
> Cloudflare edge rate-limit** on `/rpc/discovery_feed*` (S014 discovery, pairs with
> ADR-021, pre-production/infra), or **(e) a feed build** once that design lands. If
> you'd rather run one of those, say so and I'll swap this prompt — it is not yet
> executed.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract (locked stack, routing table, WSL2 watch-out).
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — then skim
   **Vol 15** (Discovery/Attention — `s008`'s subject) and **Vol 14** (Ticketing &
   Commerce, Ch10/Ch15 — `s009`'s payment-expiry sweep + event registry). Do not
   work from memory.
4. `docs/sessions/_INDEX.md` — the R005-F1 (NOTICE-only) and R010-F1 (forward-only
   NOTICE fix) rows are the *why*; S015 is the pattern to mirror.

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run the standard preflight and **report a pass/fail table** (real project repo at
its root, NOT `migmatNails/zukabible`; the nine `.claude/agents/` present;
`docs/sessions/_INDEX.md` present). Note the WSL2 watch-out: the `supabase` CLI
shim may be broken on this machine — use `psql` directly against `127.0.0.1:54322`
(that is the supported path here). If ANY structural check fails, STOP, show the
fix, wait.

Then establish **task-specific ground truth** — confirm both suites currently PASS
but are toothless, before touching anything:
```bash
# 1. Both suites run clean today (expect exit 0 each):
for f in supabase/tests/s008_discovery_tiers_geo.sql supabase/tests/s009_payment_expiry_sweep.sql; do
  PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -v ON_ERROR_STOP=1 \
    -f "$f" >/dev/null 2>&1; echo "$f exit: $?"
done

# 2. …but toothless — 0 RAISE EXCEPTION each (the whole point of this task):
grep -c 'RAISE EXCEPTION' supabase/tests/s008_discovery_tiers_geo.sql
grep -c 'RAISE EXCEPTION' supabase/tests/s009_payment_expiry_sweep.sql

# 3. How they assert today (NOTICE-only [PASS]/[FAIL] pattern, count the [FAIL] sinks):
grep -nE "RAISE NOTICE '\[(PASS|FAIL)\]" supabase/tests/s008_discovery_tiers_geo.sql | wc -l
grep -nE "RAISE NOTICE '\[(PASS|FAIL)\]" supabase/tests/s009_payment_expiry_sweep.sql | wc -l
```
Report the preflight table + a one-paragraph ground-truth summary: confirm both
PASS + are 0-teeth, and note the assertion idiom each uses (single big DO block vs
per-block, `_assert` helper vs inline `[PASS]/[FAIL]`) so the conversion is faithful.
Only on all-pass (or my explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Back-port `s008` and `s009` from NOTICE-only to **hard-fail**, so
the last two toothless suites actually guard their invariants — retiring the
chain-wide R005-F1 → R010-F1 NOTICE-only debt.

**Why it matters / what it unblocks:** `s008` (discovery tiers + geo/proximity feed)
and `s009` (payment-expiry sweep: capacity release + `PaymentIntentExpired`) both
PASS but print `[FAIL]` and exit 0 on a real regression — so "non-regression green"
still carries a hidden asterisk for these two. S015 closed this for `s004`/`s005`;
this session finishes the job for the **whole chain**. After this, every committed
suite S004–S016 bites.

**Exact scope (what "doing this task" means):**

1. **Convert `s008` to hard-fail** — every assertion that currently logs
   `RAISE NOTICE '[FAIL] …'` must `RAISE EXCEPTION` on defect; `[PASS]` stays a
   `RAISE NOTICE`. Preserve **every** assertion's intent verbatim (only the failure
   mechanism changes). Watch the `RETURNS TABLE` ambiguous-column gotcha S008
   already documented — don't reintroduce it.
2. **Convert `s009` to hard-fail** — same rule. Preserve the money-adjacent
   assertions faithfully: capacity release on expiry, `EXPIRED` status reuse, the
   `PaymentIntentExpired` event append, and the `FOR UPDATE` race-safety assertion
   (R009-F3 flagged that "race safety proven" rested on a NOTICE-only assert — this
   is where it gains teeth).
3. **No masking.** Mirror S015's discipline: expected-rejection blocks keep only the
   narrow expected-errcode handler as `[PASS]`; drop any `WHEN OTHERS → [FAIL]` that
   could swallow a deliberate `[FAIL] … SUCCEEDED` exception; use a `v_denied`-style
   flag where "any error = a valid denial" is the intended semantics.
4. **Prove the teeth:** `grep -c 'RAISE EXCEPTION'` > 0 for each, and demonstrate
   (temporarily, in-session, reverted before commit) that flipping one assertion's
   expected value makes each suite exit **non-zero**. Then run the full **S004–S016**
   sweep and show every suite green.

**Explicitly OUT of scope (do NOT touch this session):**
- **Any RPC, migration, RLS policy, or table** — test-only. A genuine product bug
  found while converting → **STOP and report it** (§6); do NOT fix product code here.
- **`s006` residual NOTICE-only asserts** — s006 was partially back-ported in S013
  (6 exceptions) and still has residual notices; that clean-up is a *separate* item,
  not this task. Touch only `s008`/`s009`.
- **Vendor Session B**, the **`tx_ref` index**, the **Cloudflare rate-limit**,
  discovery/offline/payments **product** work, any **Flutter/client** work.
- Adding NEW coverage beyond preserving existing assertions — this is *back-port +
  enforce*, not a test-expansion session. (If you spot a genuine coverage gap, log
  it for a future session; don't absorb it.)

**Relevant Bible volume(s) / ADRs:** Vol 15 (Discovery — s008), Vol 14 Ch10/Ch15
(Ticketing/expiry + event registry — s009), ADR-015 (append-only). Reviews:
**R005-F1**, **R008-F2**, **R009-F3**, **R010-F1** (the NOTICE-only debt lineage).

> Scope discipline: two files, `s008` + `s009`. If you discover product bugs or want
> to convert other suites, record it for a future session (§6) — do not expand.

---

## 3 · EXECUTION RULES (how to do the work)

- **Reproduce before converting.** Preflight already ran both; convert against the
  live assertion text, not memory. Re-run after each suite to confirm still-green.
- **No plan-gate required** (`touches_money=false`, `touches_trust_or_identity=false`
  — test-fixture hardening, no invariant change). But s009 verifies money-adjacent
  behaviour: if any conversion would change *what* an assertion proves (not just how
  it fails), STOP and flag it before proceeding.
- **Honour the conventions:** one `BEGIN … ROLLBACK` per suite; `\set ON_ERROR_STOP
  on`; assertions hard-fail with a message naming the regression they catch. Mirror
  `s004`/`s005`/`s013`.
- **Small, reviewable steps.** Show the per-suite conversion diff; keep the assertion
  *logic* identical, only its failure *mechanism* (NOTICE → EXCEPTION).
- **Own uncertainty.** If a currently-"passing" NOTICE assertion turns out to be
  failing silently (converting it makes the suite abort), it was masking a real
  regression — STOP, report it, do not paper over it.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] **`s008` is hard-fail and green** — `grep -c 'RAISE EXCEPTION'` > 0; runs clean,
      every assertion preserved; a deliberately broken assertion exits non-zero
      (shown, then reverted).
- [ ] **`s009` is hard-fail and green** — same, with the capacity-release /
      `PaymentIntentExpired` / `FOR UPDATE` race assertions now enforcing.
- [ ] **Full S004–S016 non-regression green** — the whole sweep passes; the chain is
      now 100% hard-fail except any explicitly-logged residual (`s006`).
- [ ] **No product code touched** — git shows only the two test files. Any product
      bug found is reported, not fixed.
- [ ] Forward-only, committed with a clear message (no AI trailer).
- [ ] No locked-stack drift; no secrets. Relevant Bible volume still accurate.

### 4a · Standing DoD — the surface guards (apply the ones this task triggers)

- [ ] **Gates ran** — name each + verdict. Suggested: `zuka-tester` (the conversion
      preserved every assertion's intent and is non-vacuous; s009's money-adjacent
      asserts still prove what they claim). Or I waive each by name.
- [ ] **Tests enforce, not narrate** — THIS is the whole task: both suites must
      `RAISE EXCEPTION` on regression, proven non-zero-exit. This retires the
      chain-wide NOTICE-only back-port debt (only `s006` residual remains, logged).
- [ ] **Money settles cleanly** — N/A to change (test-only), but s009's expiry/capacity
      assertions must remain faithful to the real MoMo confirmation-window behaviour.
- [ ] **Anon surface / PII** — N/A (test-only; no new surface, no funds moved, no
      event writes beyond what the suites already ROLLBACK).

Present this checklist filled in. **Do not claim done with unchecked boxes.**
If blocked (e.g. a conversion surfaces a real product bug), mark `BLOCKED` and say
precisely what's needed.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

1. Show the completed §4 + §4a checklist.
2. Give a 4–6 line summary: what was toothless, how each suite was hardened, any
   silently-failing assertion uncovered (reported, not papered over), any caveat.
3. **Ask me to confirm conclusion explicitly.** Wait for my "confirmed" (or
   "blocked" / "more work"). Do **not** write the next-session prompt until I confirm.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

Once I confirm conclusion:
1. **Finalise this session's record.** Set `status:` to `DONE` (or `BLOCKED`),
   append the filled §4/§4a checklist + §7 hand-off into this file, and save to
   `docs/sessions/archive/S016-2026-07-04-s008-s009-hardfail-backport.md`.
2. **Append to `docs/sessions/_INDEX.md`** — one build-session row; tick the S016
   backlog line; carry R015/R016 review debt.
3. **Write the next-session prompt** from `docs/sessions/_TEMPLATE.md`. Candidates
   then queued: **Vendor Session B** (unblocked), the **`tx_ref` index** (R007-F2),
   the **Cloudflare edge rate-limit** on `/rpc/discovery_feed*` (S014, pre-production),
   **Offline Phase 3**, the **`s006` residual NOTICE-only clean-up**, or a **feed
   build** once its design lands. Ask which priority if genuinely ambiguous. Set
   `session_id`=S017, `parent_session`=S016, `date`=today; tight single-task scope.
4. **Refresh the pointer:** `cp` the new archive file to `docs/sessions/NEXT.md`.
5. **Commit** the session records and next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S016 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S017 — "<slug>"  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything the next session must know>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*

---

## ✅ COMPLETION RECORD (appended at finalization — founder confirmed 2026-07-04)

**Delivered:** a faithful, mechanism-only NOTICE→hard-fail back-port of the last two
toothless verification suites. Both `s008` (discovery tiers + geo/proximity) and
`s009` (payment-expiry sweep) now `RAISE EXCEPTION` on regression instead of printing
`[FAIL]` and exiting 0. This retires the chain-wide **R005-F1 → R010-F1** NOTICE-only
debt — only the logged `s006` residual notices remain.

**Files:**
- `supabase/tests/s008_discovery_tiers_geo.sql` (0 → **31** `RAISE EXCEPTION`)
- `supabase/tests/s009_payment_expiry_sweep.sql` (0 → **15** `RAISE EXCEPTION`)
- No product code (migration/RPC/RLS/table) touched.

### §5 · Summary (what changed)

Both suites were the last two toothless ones (0 `RAISE EXCEPTION`, printing `[FAIL]`
and exiting 0 on a real regression). Each was hardened via a faithful mechanism-only
conversion: blanket `RAISE NOTICE '[FAIL]…` → `RAISE EXCEPTION '[FAIL]…`, plus
structurally dropping the `WHEN OTHERS → [FAIL]` masking handlers in `s008`'s
expected-rejection blocks [2]/[3]/[5] so the deliberate `…SUCCEEDED (P0001)` exception
propagates cleanly (the narrow expected errcode stays the only `[PASS]`) — the same
discipline S015 applied to `s004`/`s005`. No assertion's intent changed; no
silently-failing assertion was uncovered (both printed zero `[FAIL]`/`[WARN]` at
runtime before conversion). The 8 remaining `WHEN OTHERS` in `s008` are the legitimate
e2e/anon-feed catch-alls, now all `RAISE EXCEPTION` (mirroring `s005` [18]).

### §4 · Definition of Done — filled

- [x] **`s008` is hard-fail and green** — `grep -c 'RAISE EXCEPTION'` = 31; runs clean
      (exit 0, 24 `[PASS]`); every assertion preserved; a deliberately broken assertion
      (scratchpad copy) → **exit 3**, then discarded.
- [x] **`s009` is hard-fail and green** — 15 `RAISE EXCEPTION`; exit 0 (14 `[PASS]`);
      capacity-release / `PaymentIntentExpired` / `FOR UPDATE` race assertions now
      enforcing (closes R009-F3's NOTICE-only race concern).
- [x] **Full S004–S016 non-regression green** — the whole suite sweep (`s004…s014`;
      S015 repaired s004/s005, S016 = this s008/s009 hardening) exits 0 — **11/11 green**;
      chain now 100% hard-fail except the logged `s006` residual.
- [x] **No product code touched** — `git diff` among code = only the two test files;
      zero migration/RPC/RLS/table change. No product bug found.
- [x] Forward-only, committed with a clear message (no AI trailer).
- [x] No locked-stack drift; no secrets. Vol 15 / Vol 14 still accurate.

### §4a · Standing DoD — the surface guards

- [~] **Gates ran** — `zuka-tester` **NOT invoked this session; founder-waived** in
      favour of **R016's independent, from-scratch re-derivation against live PG 17.6**,
      which covered exactly its remit: faithful mechanism-only conversion, non-vacuous
      vs real seeds, teeth proven (deliberate break → exit 3), and the money-adjacent
      `s009` asserts preserved verbatim. (Recorded honestly: a reviewer re-derivation
      stands in for the gate; it was not a `zuka-tester` run.)
- [x] **Tests enforce, not narrate** — the whole task: both suites `RAISE EXCEPTION` on
      regression, proven non-zero-exit. Retires the chain-wide NOTICE-only back-port debt
      (only the logged `s006` residual remains).
- [x] **Money settles cleanly** — N/A to change (test-only); `s009`'s
      expiry/capacity/`PaymentIntentExpired`/race assertions preserved verbatim, only the
      failure mechanism changed.
- [x] **Anon surface / PII** — N/A; no new surface, no funds moved, all writes still
      `ROLLBACK`.

### Honest residuals (correctly scoped out)

1. **`s006` residual NOTICE-only asserts** — partial back-port (6 exceptions) from S013;
   now the **last** NOTICE-only residue in the chain. → future micro-task candidate.
2. **`zuka-tester` gate not run** — waived above; R016's independent re-derivation is
   the substance. Any future doubt → run the gate and amend this box.

**Founder method note (consistent with S013–S015):** finalization confirmed by
source-of-truth + an independent live re-run (R016 reran all suites against PG 17.6,
proved the teeth, and confirmed only the two test files changed). The anti-vacuous proof
(deliberate break → exit 3 → revert) is the substance.

**Review:** R016 (`docs/session-reviews/S016_review.md`) — CONCERNS at review time
(the session was UNFINALIZED: PLANNED/uncommitted/no `_INDEX` row; F1 HIGH). **This
record closes F1.** The back-port itself was PASS.

---

## §7 · HAND-OFF

```
SESSION S016 — DONE
Did:        Back-ported the last two toothless verification suites (s008, s009) from
            NOTICE-only to hard-fail (0→31 / 0→15 RAISE EXCEPTION), mechanism-only,
            intent preserved; dropped s008's WHEN OTHERS→[FAIL] masking in the
            expected-rejection blocks. Retires the chain-wide R005-F1→R010-F1
            NOTICE-only debt (only the logged s006 residual remains). Full S004–S016
            sweep 11/11 green with teeth.
Changed:    supabase/tests/s008_discovery_tiers_geo.sql (0→31 RAISE EXCEPTION)
            supabase/tests/s009_payment_expiry_sweep.sql (0→15 RAISE EXCEPTION)
            (no product code — test-only)
Next:       SESSION S017 — "<slug TBD>"  → founder to pick priority from: Vendor
            Session B (unblocked since S013) · tx_ref payments index (R007-F2) ·
            Cloudflare edge rate-limit on /rpc/discovery_feed* (S014, pre-production) ·
            s006 residual NOTICE-only clean-up · feed build (once the design lands).
            NEXT.md/S017 prompt held pending that pick (template §6.3 says ask).
Audit:      docs/sessions/_INDEX.md updated (S016 build row); R016 review filed.
Watch-outs: zuka-tester gate was founder-waived (R016 re-derivation stood in). s006 is
            the last NOTICE-only residue. A blocking "finalize gate" was added to
            docs/sessions/_TEMPLATE.md §5 (R016-J1) to prevent the S013/S016
            finalize-stall class recurring.
```
