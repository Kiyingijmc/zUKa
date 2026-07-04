---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S015"
date:          "2026-07-04"
slug:          "s004-s005-nonregression-repair"
parent_session: "S014"
status:        "PLANNED"            # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "testing"           # test-suite integrity; no product/schema change
touches_money: false
touches_trust_or_identity: false   # test-fixture repair only — but s005 IS the trust
                                   # non-exposure invariant suite: preserve, never weaken it
drl_impact:    "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S015 · 2026-07-04 · "s004-s005-nonregression-repair"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S014**.
>
> **Target selection (founder may redirect before running):** S014 chose this —
> the two oldest verification suites (`s004`, `s005`) have been **RED since S011**
> (pre-existing `create_gathering`/`ends_at` schema drift), which puts a standing
> asterisk on every session's "non-regression green" claim. S014's founder note:
> *"worth a dedicated cleanup before it rots further."* This is a chain-integrity
> fix, not product. Redirect alternatives, both real and queued: **(b) Vendor
> Session B** (unblocked since S013; re-touches `check_in_ticket`), **(c) the
> `tx_ref` payments index** (R007-F2). If you'd rather run B or the index, say so
> and I'll swap this prompt — it is not yet executed.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines. Note red line 1
   (**trust is never a number to the world**) — `s005` is the suite that PROVES
   it; this task must strengthen that proof, never soften it.
2. `CLAUDE.md` — the operating contract (locked stack, routing table, WSL2 watch-out).
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — then skim
   **Vol 11** (Trust OS — the non-exposure invariant `s005` guards) and **Vol 04**
   (Canonical Data Model — `gathering`, `create_gathering`). Do not work from memory.
4. `docs/sessions/_INDEX.md` — the R005-F1 headline (s005 was NOTICE-only) and the
   repeated "retrofit foundational tests to hard-fail" backlog item are the *why*
   behind this task's second half.

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run the standard preflight and **report a pass/fail table** (real project repo at
its root, NOT `migmatNails/zukabible`; the nine `.claude/agents/` present;
`docs/sessions/_INDEX.md` present). If ANY check fails, STOP, show the fix, wait.

Then establish **task-specific ground truth** — reproduce the two failures and
find the current truth they drifted from, before touching anything:
```bash
# 1. Reproduce the two RED suites (expect a hard ERROR from each):
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/tests/s004_go_live_slice_verify.sql 2>&1 | grep -E 'ERROR|does not exist|null value' | head
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/tests/s005_rls_verification.sql   2>&1 | grep -E 'ERROR|does not exist|null value' | head

# 2. The current create_gathering signature the suites must call (7-arg, organiser-first):
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -tAc \
 "select pg_get_function_identity_arguments(p.oid) from pg_proc p
   join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.proname='create_gathering';"

# 3. gathering NOT NULL columns the suites' direct INSERTs must satisfy:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -tAc \
 "select column_name from information_schema.columns
   where table_name='gathering' and is_nullable='NO' order by ordinal_position;"

# 4. How the suites call/insert today (the drifted call sites):
grep -nE 'create_gathering\(|INSERT INTO public.gathering' \
  supabase/tests/s004_go_live_slice_verify.sql supabase/tests/s005_rls_verification.sql
```
Report the preflight table + a one-paragraph ground-truth summary: the exact
drift in each suite (which call/insert, old shape → current shape) and whether the
suites are currently NOTICE-only or hard-fail (`grep -c 'RAISE EXCEPTION'`).
Only on all-pass (or my explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Repair `s004` and `s005` so the full **S004–S014** non-regression
chain is genuinely green — realign both to the current schema AND convert their
assertions to hard-fail.

**Why it matters / what it unblocks:** `s004` (the go-live slice) and `s005` (the
**trust-state non-exposure** invariant) have been RED since S011's `ends_at` /
`create_gathering` migration, so every session since has claimed "non-regression
green" with an asterisk excluding them. Worse, per R005-F1 these two are
**NOTICE-only** — even once they run, a real regression prints `[FAIL]` but the
script exits 0, so they don't actually guard anything. A green-but-toothless suite
is not a fix. This restores the audit chain's core promise: that "non-regression
green" means what it says. `s005` specifically is the only committed proof of
SOUL red line 1 (trust never a number to the world) — it must run AND bite.

**Exact scope (what "doing this task" means):**

1. **Realign `s004` to the live schema** — update its `create_gathering(...)` call
   site(s) to the current **7-arg, organiser-first** signature (and any other
   drift the preflight surfaces), so the suite runs clean and every assertion
   passes against current behaviour.
2. **Realign `s005` to the live schema** — supply `ends_at` (and any other NOT NULL
   column) on its direct `gathering` INSERT(s) so it runs clean and passes.
3. **Convert both suites to hard-fail** (`RAISE EXCEPTION` on defect, `RAISE NOTICE
   '[PASS]…'` on success — the S010+ convention; mirror `s013`/`s006`). This is
   the load-bearing half: a passing NOTICE-only suite is not a regression guard.
   **Preserve every existing assertion's intent** — especially s005's
   trust-non-exposure checks; you are strengthening enforcement, NOT removing or
   loosening any invariant. If an assertion currently only logs `[FAIL]`, it must
   now abort the run.
4. **Prove the teeth:** show `grep -c 'RAISE EXCEPTION'` > 0 for each, and
   demonstrate (temporarily, in-session, reverted before commit) that flipping one
   assertion's expected value makes the suite exit **non-zero**. Then run the full
   **S004–S014** sweep and show every suite green.

**Explicitly OUT of scope (do NOT touch this session):**
- **Any RPC, migration, RLS policy, or table** — this is **test-only**. If you find
  a genuine bug in `create_gathering`/RLS/an RPC while repairing, **STOP and report
  it** as a discovered finding (§6); do NOT fix product code in this session.
- **`s006`/`s008`/`s009` hard-fail back-port** — `s008`/`s009` currently PASS
  (NOTICE-only but green); converting them is the separate codebase-wide backlog
  item, not this task. `s006` was already back-ported in S013. Touch only `s004`/`s005`.
- **Vendor Session B**, the **`tx_ref` index**, **discovery**, **offline**, any
  **Flutter/client** work.
- Adding NEW test coverage beyond what's needed to keep the existing assertions'
  intent — this is a *repair + enforce*, not a test-expansion session.

**Relevant Bible volume(s) / ADRs:** Vol 11 (Trust non-exposure — s005's subject),
Vol 04 (data model). Reviews: **R005-F1** (s005 NOTICE-only), R004 (s004 context),
and the standing "retrofit foundational tests to hard-fail" backlog item.

> Scope discipline: two files, `s004` + `s005`. If you discover product bugs or
> want to convert other suites, record it for a future session (§6) — do not expand.

---

## 3 · EXECUTION RULES (how to do the work)

- **Reproduce before repairing.** The preflight already ran both suites; fix each
  drift against the *live* signature/columns you queried, never against memory.
- **No plan-gate required** (`touches_money=false`, `touches_trust_or_identity=false`
  — test-fixture repair, no invariant change). But s005 guards a constitutional red
  line: if any repair would change *what* an assertion proves, STOP and flag it
  before proceeding.
- **Honour the conventions:** one `BEGIN … ROLLBACK` per suite; `\set ON_ERROR_STOP
  on`; assertions hard-fail with a message naming the regression they catch.
- **Small, reviewable steps.** Show the drift diff per suite and the hard-fail
  conversion; keep the assertion *logic* identical, only its failure *mechanism*
  changes (NOTICE → EXCEPTION).
- **Own uncertainty.** If a currently-"passing" NOTICE assertion turns out to
  already be failing silently (i.e. converting it to hard-fail makes it abort),
  that means it was masking a real regression — STOP, report it, do not paper over it.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] **`s004` runs clean and passes** against the current schema (7-arg
      `create_gathering` + any other drift) — no ERROR, all assertions green.
- [ ] **`s005` runs clean and passes** (`ends_at` + any NOT NULL supplied); every
      trust-non-exposure assertion preserved and now hard-fail.
- [ ] **Both are hard-fail** — `grep -c 'RAISE EXCEPTION'` > 0 each; a deliberately
      broken assertion is shown to exit non-zero (then reverted).
- [ ] **Full S004–S014 non-regression green** — the whole sweep passes; the
      "non-regression green" asterisk is gone.
- [ ] **No product code touched** — no migration/RPC/RLS/table change (git shows only
      the two test files). Any product bug found is reported, not fixed.
- [ ] Forward-only, committed with a clear message (no AI trailer).
- [ ] No locked-stack drift; no secrets. Relevant Bible volume still accurate.

### 4a · Standing DoD — the surface guards (apply the ones this task triggers)

- [ ] **Gates ran** — name each + verdict. Suggested: `zuka-tester` (the assertions
      still prove what they claim, and the hard-fail conversion preserved intent —
      especially the trust-non-exposure checks). `zuka-security` if any doubt the
      s005 repair could weaken the trust invariant. Or I waive each by name.
- [ ] **Tests enforce, not narrate** — THIS is half the task: both suites must
      `RAISE EXCEPTION` on regression, proven non-zero-exit.
- [ ] **Trust-state non-exposure preserved** — s005's invariant assertions are intact
      and now enforcing; no raw trust dimension became client-readable as a side effect.
- [ ] **Anon surface / Money / PII** — N/A (test-only; no new surface, no funds, no
      event writes).

Present this checklist filled in. **Do not claim done with unchecked boxes.**
If blocked (e.g. a repair surfaces a real product bug), mark `BLOCKED` and say precisely what's needed.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

1. Show the completed §4 + §4a checklist.
2. Give a 4–6 line summary: what drifted, how each suite was realigned + hardened,
   any product bug discovered (reported, not fixed), any caveat.
3. **Ask me to confirm conclusion explicitly.** Wait for my "confirmed" (or
   "blocked" / "more work"). Do **not** write the next-session prompt until I confirm.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

Once I confirm conclusion:
1. **Finalise this session's record.** Set `status:` to `DONE` (or `BLOCKED`),
   append the filled §4/§4a checklist + §7 hand-off into this file, and save to
   `docs/sessions/archive/S015-2026-07-04-s004-s005-nonregression-repair.md`.
2. **Append to `docs/sessions/_INDEX.md`** — one build-session row; tick the S015
   backlog line.
3. **Write the next-session prompt** from `docs/sessions/_TEMPLATE.md`. Candidates
   then queued: **Vendor Session B** (unblocked since S013), the **`tx_ref` index**
   (R007-F2), the **Cloudflare edge rate-limit** on `/rpc/discovery_feed*` (S014
   discovered — pairs with ADR-021, pre-production), **Offline Phase 3**, or whatever
   this session discovers. Ask which priority if genuinely ambiguous. Set
   `session_id`=S016, `parent_session`=S015, `date`=today; tight single-task scope.
4. **Refresh the pointer:** `cp` the new archive file to `docs/sessions/NEXT.md`.
5. **Commit** the session records and next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S015 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S016 — "<slug>"  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything the next session must know>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
