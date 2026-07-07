---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S021"
date:          "2026-07-06"
slug:          "concurrency-test-harness"
parent_session: "S020"
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "infra"             # test-infrastructure — a two-session concurrent-
                                   # write harness that finally exercises the FOR
                                   # UPDATE / advisory-lock / TOCTOU paths under REAL
                                   # contention (they are static-review-only today)
touches_money: false               # writes NO money logic — it VERIFIES the existing
                                   # money/lock paths. But it audits Crown-Jewel money
                                   # code, so zuka-security + zuka-tester lead.
touches_trust_or_identity: false
drl_impact:    "none"              # pure test infrastructure; no intelligence
touches_dormant_capability: "none" # not an Appendix J capability
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S021 · 2026-07-06 · "concurrency-test-harness"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: written by session **S020** (vendor-organiser-setup, DONE). The
> founder chose this as S021 over the product-forward candidates (Session E /
> F / crosswalk / order-fulfilment) and **fixed the order of what follows**
> (see §6): after this harness, the chain runs **E → F → crosswalk →
> order-fulfilment**.
>
> **Why this, now.** Every `FOR UPDATE` / `pg_advisory_xact_lock` / TOCTOU path
> in this codebase rests its race-safety claim on **static review alone** — no
> test has ever exercised two transactions actually interleaving. R010-F2
> flagged the missing harness at S010; R018-F2 re-flagged it; it has now gone
> unmet across **S009, S010, S013, S018, and S020** (five money/lock
> deferrals). R018 called it "the highest-leverage toolchain investment
> available… elevate it to a named test-infra session **before the next
> lock-bearing money session**." The next money session in the chain (Phase-2
> vendor order-fee accrual) is exactly that. Do this first, or add a sixth
> static-only deferral.
>
> **Framework (reach-for):** **SOLVE** (a constrained infra problem: interleave
> two txns at a controlled point without a new dependency) then **PACT** for
> the harness-technology trade-off in §3's plan-gate.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, red lines, locked terminology.
2. `CLAUDE.md` — operating contract (locked stack, **the WSL2 Supabase watch-out**
   — the `supabase` CLI shim is broken here; use `psql` directly, and note the
   Docker health-check false-"unhealthy" quirk if you ever start containers).
3. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — confirm the
   Supabase-native testing approach; the eight scale technologies are
   migration-only. A **new Postgres contrib extension is a stack change** —
   see §3 plan-gate before enabling one.
4. `docs/session-reviews/S018_review.md` — **R018-F2** (the concurrency-proof
   gap, most precisely stated) and lens H ("build the two-session harness").
5. `docs/sessions/_INDEX.md` — the backlog carries the exact deferrals this
   session must convert from static-inferred to contention-proven (S009/S010/
   S013/S018 lock paths + **S020 Finding B**, the `register_vendor_credential`
   TOCTOU double-issue whose DB backstop was deferred *specifically to this
   session* because a partial-unique index would reject S019's committed
   `s016` fixture as written).

Confirm in one line that context is live + state ZUKA's identity in your own
words. Then PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — report a pass/fail table)

- Real repo at root (not `migmatNails/zukabible`); nine `.claude/agents/`;
  `docs/sessions/_INDEX.md` present.
- **DB reachable** (gate every psql run on this — a non-zero suite exit on an
  unreachable DB is a DB problem, not a code regression, R017-F2):
```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c 'SELECT 1' \
  >/dev/null 2>&1 && echo "DB reachable" || echo "DB DOWN — start it first"
```
- **Task-specific ground truth** (what's available for the harness, and the
  live lock paths it must exercise):
```bash
# Is dblink / pg_background already available or installable? (drives the §3 decision)
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c \
  "SELECT name, installed_version, default_version FROM pg_available_extensions WHERE name IN ('dblink','pg_background','pg_stat_statements');"
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\dx"
# The lock paths under test still live where the backlog says:
grep -rn "pg_advisory_xact_lock" supabase/migrations/*.sql          # S010 velocity, S013 PIN throttle
grep -rn "FOR UPDATE" supabase/migrations/*fn_commission_debt*.sql  # S018 derivation + settle
grep -rn "FOR UPDATE" supabase/migrations/*expire_pending*.sql      # S009 sweep
# S020 Finding B target + the s016 fixture that blocks the naive index fix:
grep -n "No-double-issue guard\|v_dup_count" supabase/migrations/20260706100001_fn_vendor_organiser_setup.sql
grep -n "000000000201\|000000000202\|team_alpha" supabase/tests/s016_vendor_credential_activation.sql
ls supabase/tests/s0*.sql   # highest = s017 → you write s018
```
Report the table + a one-paragraph ground-truth summary. Continue only on
all-pass (or explicit waiver).

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Build a **two-session concurrent-write test harness** and use it
to convert the standing lock/TOCTOU race-safety claims from static-inferred to
**contention-proven** — and, with it, **close S020 Finding B** (make the
`register_vendor_credential` one-credential-per-(team,gathering) invariant real
under concurrency).

**Why it matters / what it unblocks:** it retires R010-F2 / R018-F2 — the debt
that makes every Crown-Jewel money/lock path (five of them) rest on reading, not
running. It is the gate the next money session (order-fee accrual) needs so it
doesn't add a sixth static-only deferral.

**Mandatory plan-gate item — state findings + a recommendation, get the
founder's ruling, before building the harness (do not silently pick):**

1. **Harness technology.** Three shapes, pick one and justify:
   - **(A) external two-`psql` orchestration** — a bash/SQL harness that opens
     two real sessions and interleaves them at a controlled barrier (advisory
     lock / a sentinel row / `pg_sleep` gating), **no new Postgres extension**.
     Supabase-first, ADR-free, matches the WSL2-`psql`-direct reality.
   - **(B) `dblink`** — a contrib extension to open a second connection from
     inside a test txn. Cleaner interleaving, but **enabling a contrib
     extension is a stack change → needs an ADR** (CLAUDE.md §3). Confirm it's
     even available (preflight) before proposing.
   - **(C) `pg_background`** — non-core, likely unavailable on Supabase; probably
     a non-starter (confirm from preflight, don't assume).
   State which, why, and — if B/C — draft the ADR **first** (propose, don't add).
   **Recommendation to pressure-test, not to rubber-stamp:** (A) keeps us
   ADR-free and Supabase-native, but prove it can actually force the interleave
   the invariants need (both txns inside the critical section before either
   commits) — if it can't, that's the real argument for (B) + an ADR.

**Once ruled on, exact scope:**
1. **The harness** — the chosen mechanism, reusable, documented: run two
   transactions that both reach a named critical section before either commits,
   with deterministic (not `pg_sleep`-flaky) ordering where possible.
2. **Contention proofs** (new suite `s018_concurrency_*`; hard-fail, re-runnable)
   for the existing paths — each must show the lock/guard actually serialises,
   AND that removing/reordering it would let the race through (teeth):
   - S010 `initiate_ticket_purchase` velocity `pg_advisory_xact_lock` (two
     concurrent buys by one Person cannot both clear a threshold-boundary check).
   - S018 `commission_debt_ledger` `fee_cleared` derivation trigger + `settle_commission_debt()` `FOR UPDATE` (two concurrent ledger writes for one company serialise; no lost update / double-settle).
   - S013 PIN throttle `pg_advisory_xact_lock` (the S013-F0 assert-before-crypt
     bound holds under concurrent guesses).
   - S009 `expire_pending_tickets` `FOR UPDATE` re-check (a concurrent
     confirm vs. expire cannot double-spend a capacity slot).
3. **Close S020 Finding B** — the one place this session is allowed to touch
   product code + another session's test:
   - **Reconcile `s016`** so the intended invariant becomes expressible: its
     `[2]` blocked-vendor scenario currently issues a *second credential for the
     same (team, gathering)* purely to reach the block branch. The faithful
     model of a company-level lock is a **second team of the same (still-locked)
     company** — change that fixture so "one credential per (team, gathering)"
     stops being violated by the test itself. Keep `s016`'s block-path assertion
     intact and green.
   - Then **add the partial unique index** `ticket(vendor_team_id, gathering_id)
     WHERE ticket_type='vendor' AND status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN')`
     (forward-only), keep `register_vendor_credential`'s friendly pre-check for
     the message, and **prove via the harness** that two concurrent registers
     for one (team, gathering) yield exactly one credential (the loser aborts).
4. If the harness reveals a **real race bug** in any path above (not just proves
   safety), that is a genuine finding: fix the minimal lock/ordering defect
   (money/lock → `zuka-security` + `zuka-backend` gates) or, if out of a safe
   in-session scope, log it precisely — do not paper over it.

**Explicitly OUT of scope (do NOT touch this session):**
- **Session E** (`menu_template`/`vendor_menu_item`), **Session F** (`vendor_feed`
  + console + blocked-vendor reactivation), the **crosswalk write-path**
  (`create_vendor_tier`), and **order-fulfilment** — those are the *next four*
  sessions, in that order (§6). This session builds none of them.
- Any new **product** capability, money logic, or dormant-capability table/RPC.
- The eight scale technologies (Redis/Kafka/etc.) — not a harness dependency.
- Rewriting lock logic that the harness proves *correct* — if it's safe, prove
  it and move on; don't "improve" a working lock.

**Relevant Bible / ADRs:** ADR-015 (append-only — the harness reads the event
store, never mutates it), ADR-016 (Supabase-first — favour the no-new-extension
harness), forward-only migrations. If the plan-gate picks `dblink`/`pg_background`,
a **new ADR** (next free number) is required first. Known-traps still apply to any
new SECURITY DEFINER test helper (#1 REVOKE, #2 `current_user`).

> Scope discipline: the deliverable is **the harness + the contention proofs +
> closing Finding B**. If the harness tempts you toward "while I'm here, harden
> X" on a path it proves *safe*, resist — log it (§6). One session, one task.

---

## 3 · EXECUTION RULES

- **Plan-gate first** (the harness-tech decision above): findings + recommendation,
  then wait for the founder's go-ahead. If the answer is `dblink`/`pg_background`,
  the ADR is written and approved **before** any harness code.
- **Gates:** `zuka-tester` **leads** (this is verification infrastructure —
  prove teeth: each concurrency test must fail if the lock is removed/reordered).
  `zuka-security` audits every path it touches as a Crown-Jewel money/lock path
  and reviews the Finding-B index + `s016` change. `zuka-backend` for the index
  migration + any real race fix. `zuka-reviewer` for ADR-conformance (esp. if a
  new extension ADR is introduced). `zuka-reality-checker` confirms no product /
  E/F/crosswalk/order-fulfilment creep.
- **Research before building** — confirm the chosen mechanism can actually force
  the interleave (a harness that can't reach the race proves nothing). A
  `pg_sleep`-timing-only harness that "usually" interleaves is **not** teeth;
  prefer a deterministic barrier (advisory lock / sentinel).
- **Honour the constitution** — forward-only migrations, append-only event store,
  no locked-stack drift without an ADR, no secrets.
- **Own uncertainty** — if approach (A) genuinely cannot force a needed
  interleave, say so and make the case for (B)+ADR rather than shipping a
  harness that only proves the easy paths.

---

## 4 · DEFINITION OF DONE (fill in; do not claim done with unchecked boxes)

- [x] **Plan-gate ruled + founder-confirmed** — Shape **(A) external two-psql,
      ADR-free** (founder ruled; `pg_background` unavailable, `dblink` would need
      an ADR). No new extension → no ADR (confirmed by `zuka-reviewer`).
- [x] **Harness exists** — `supabase/tests/s018_concurrency/harness.sh`, reusable
      + documented (`README.md`); forces two real backends to a controlled
      barrier via `pg_blocking_pids` + `idle-in-transaction` (deterministic, not
      `pg_sleep`). Validated by a spike, then five proofs.
- [x] **Contention proofs green with teeth** — S010 velocity + S013 PIN advisory
      locks, S018 commission `FOR UPDATE`, S009 expire-vs-confirm `FOR UPDATE`,
      each proven to serialise AND each with a demonstrated teeth failure when the
      lock is stripped from the live body (then reverted). 16 assertions, exit 0,
      re-runnable. S018 teeth shows a stale 30000 balance (missing the concurrent
      +50000); S009 teeth shows the sweep capturing a ticket being confirmed.
- [x] **S020 Finding B closed** — `s016` reconciled (block-path `[2]` green, now a
      2nd team of the same locked company); forward-only partial UNIQUE index
      `20260706120000` added; harness `[5b]` proves two concurrent registers yield
      exactly one credential (loser aborts `unique_violation`), `[5c]` teeth shows
      double-issue without the index.
- [x] **Any real race bug** — **none found**; all four existing locks proven
      load-bearing (teeth confirm removal breaks them). Finding B's known TOCTOU is
      the only gap, now closed by the index.
- [x] **Full suite sweep green** — s004–s017 = **14 files, 14/14 green** incl. the
      reconciled `s016`; plus the new s018 concurrency suite (5 proofs / 16
      assertions). Re-run fresh at the conclusion gate.
- [x] **No out-of-scope files** — only `s018_concurrency/*`, the index migration,
      and the `s016` reconcile (`zuka-reality-checker`: SHIP, zero creep).
- [x] Forward-only, committed (no AI trailer) as `73236c5`, explicit-path staged
      (Flutter scaffold + pre-existing `.gitignore` edit deliberately excluded).
      No locked-stack drift (ADR-free). No secrets (only the local dev password).

### 4a · Standing DoD (apply what this task triggers)
- [x] **Gates ran** — `zuka-tester` **PASS (lead)** · `zuka-security` **PASS**
      (0 Crit/High) · `zuka-backend` **PASS** · `zuka-reviewer` **PASS** ·
      `zuka-reality-checker` **SHIP**. All LOW notes folded in (teeth-twin REVOKE
      hardening; migration terminal-status doc fix; s018_04 re-check scope note).
- [x] **Tests enforce, not narrate** — every claim hard-fails (`fail()` → non-zero
      exit; `wait_blocked_by` fails on timeout); teeth demonstrated per path.
- [x] **Privileged helpers locked** — the teeth twins (built from live bodies)
      REVOKE the Supabase auto-grant (`anon`/`PUBLIC`, + `authenticated` where the
      proof calls as `postgres`); none left behind; twins inherit the originals'
      `auth.uid()` binding, never `current_user`.
- [x] **No raw PII / no event-store mutation** — verified **0 committed
      `domain_events`** (ADR-015 honoured); fixtures direct-INSERT seeded then
      purged; the one committed row (`[5b]`) is a mutable `ticket` with no
      event-emitting trigger, deleted immediately.

---

## 5 · CONCLUSION GATE

0. **Finalize-or-it-didn't-happen (blocking):** (a) committed forward-only, no
   AI trailer, atomic (harness + proofs + Finding-B index + `s016` reconcile +
   any ADR, coherent commit(s)); (b) recorded — this file `status: DONE` + filled
   §4/§4a + §7 appended; (c) indexed — a build row in `_INDEX.md`.
1. Show the filled §4/§4a.
2. 4–6 line summary: harness shape, which lock paths are now contention-proven,
   Finding B closed, any race bug found.
3. **Ask the founder to confirm explicitly.** Wait for "confirmed". Do not write
   the next prompt until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm) — THE ORDER IS FIXED

The founder set the post-harness sequence on 2026-07-06. Write **S022 = Session E**
next; do not re-litigate the order. The full locked chain:

```
S021  concurrency-test-harness          ← THIS session
S022  Session E — menu_template / vendor_menu_item + save/import RPCs
        (parallel-safe; unblocks F's menu display and order-fulfilment)
S023  Session F — vendor_feed() + vendor_status_toggle() + vendor console;
        OWNS blocked-vendor reactivation (the S020 item2 deferral)
S024  crosswalk write-path — create_vendor_tier() / extend create_tier() so an
        organiser can DESIGNATE a vendor tier in-app (today register_vendor_credential
        only runs against a SEEDED tier; this makes D truly end-to-end)
S025  order-fulfilment (Phase 2) — the vendor ORDER state machine + fulfilment
        scan + the forgiving order-fee accrual into commission_debt_ledger; the
        first path that actually WRITES an accrual (and the R018-F1 PSP-amount
        assert finally comes due here). Design of record: DESIGN_Vendor_Marketplace §9B
        + the S021-DRAFT-vendor-order-fulfilment.md draft (resequenced to here).
```

On confirm: finalize this record to `docs/sessions/archive/S021-2026-07-06-concurrency-test-harness.md`;
append a build row + tick the harness backlog line + carry any discovered work
to `_INDEX.md`; write the **S022 (Session E)** prompt from `_TEMPLATE.md`
(`session_id`=S022, `parent_session`=S021, `date`=today); refresh
`docs/sessions/NEXT.md`; commit.

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S021 — DONE
Did:        Two-session concurrency harness (Shape A, ADR-free) proves S010/S013/
            S018/S009 locks under real contention (16 assertions, teeth) + closes
            S020 Finding B (partial UNIQUE index + s016 reconcile).
Changed:    supabase/tests/s018_concurrency/ (harness + 5 proofs + runner + README);
            supabase/migrations/20260706120000_..._index.sql (forward-only);
            supabase/tests/s016_vendor_credential_activation.sql (reconcile).
Commit:     73236c5 (code) + docs-finalize commit.
Next:       SESSION S022 — "menu-templates" (Session E)  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated · R021 owed
Watch-outs: Harness = external two-psql, NO extension/ADR. No real race bug found —
            the four locks are load-bearing (teeth prove it). S020 Finding B is now
            DB-ENFORCED (partial UNIQUE index), not just a friendly pre-check.
            Harness is bash-driven (unlike the .sql suites): run via
            `bash supabase/tests/s018_concurrency/run_all.sh`; needs the local DB up.
            Teeth transiently swap a live trigger / drop the index — EXIT-guarded +
            verified restore; localhost-pinned. A `flutter create` scaffold landed
            in the working tree (untracked) — decide its handling separately.
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
