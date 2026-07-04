---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S017"
date:          "2026-07-04"
slug:          "s006-s007-hardfail-backport-final"
parent_session: "S016"
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "testing"           # test-suite integrity; no product/schema change
touches_money: false               # test-only — but s007 verifies the payment path
                                   # (webhook signature, idempotency, server-side price,
                                   # rollback-eats-audit fix); preserve those money-adjacent
                                   # assertions faithfully, never weaken
touches_trust_or_identity: false   # test-only — but s006 verifies the anon PIN check-in
                                   # surface; preserve its security-adjacent asserts faithfully
drl_impact:    "none"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S017 · 2026-07-04 · "s006-s007-hardfail-backport-final"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S016**.
>
> **Target selection (founder may redirect before running):** S016 chose this —
> `s006` and `s007` are the **last two PARTIALLY-toothless suites** in the chain.
> S015 (s004/s005) and S016 (s008/s009) retired every *fully* NOTICE-only suite
> (0 → hard-fail). But two suites were only *partly* back-ported and still carry a
> large residual: **`s007` = 1 `RAISE EXCEPTION` / 35 `[FAIL]` NOTICEs** (the most
> toothless suite in the whole chain — and it guards the **money path**; this is
> the never-closed **R007-F4**), and **`s006` = 6 / 25** (S013 hardened 6, left 25).
> Finishing these makes **all 11 suites 100% hard-fail** — the NOTICE-only debt is
> then *completely* retired, chain-wide, with nothing left behind. Test-only,
> forward-only, low-risk. **Redirect alternatives, all real and queued:**
> **(b) Vendor Session B** (unblocked since S013; product progress; re-touches
> `check_in_ticket`), **(c) the `tx_ref` payments index** (R007-F2), **(d) the
> Cloudflare edge rate-limit** on `/rpc/discovery_feed*` (S014 discovery residual,
> pre-production/infra, pairs with ADR-021), or **(e) a feed build** once its design
> (`CONCEPT_Signal_Gatherings`) lands. If you'd rather run one of those, say so and
> I'll swap this prompt — it is not yet executed.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract (locked stack, routing table, WSL2 watch-out).
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — then skim
   **Vol 14** (Ticketing & Commerce, Ch10 payments / Ch15 event registry — `s007`'s
   subject) and **Vol 16 / Scanner-Pro concept** (anon PIN check-in surface —
   `s006`'s subject). Do not work from memory.
4. `docs/sessions/_INDEX.md` — the R005-F1 → R010-F1 NOTICE-only debt lineage, plus
   **R007-F4** (s007 1-exception) and **R006-F3** (s006 NOTICE-only) are the *why*;
   **S015 and S016 are the pattern to mirror** (blanket NOTICE→EXCEPTION + drop
   `WHEN OTHERS` masking in expected-rejection blocks).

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
but are under-toothed, before touching anything:
```bash
# 1. Both suites run clean today (expect exit 0 each):
for f in supabase/tests/s006_scanner_checkin.sql supabase/tests/s007_payments_flutterwave.sql; do
  PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -v ON_ERROR_STOP=1 \
    -f "$f" >/dev/null 2>&1; echo "$f exit: $?"
done

# 2. …but under-toothed — count teeth vs residual NOTICE-only [FAIL] sinks:
for f in supabase/tests/s006_scanner_checkin.sql supabase/tests/s007_payments_flutterwave.sql; do
  echo -n "$f  exc="; grep -c 'RAISE EXCEPTION' "$f"
  echo -n "$f  residual [FAIL] NOTICE="; grep -cE "RAISE NOTICE '\[FAIL\]" "$f"
done

# 3. Confirm nothing is already silently failing (must print nothing):
for f in supabase/tests/s006_scanner_checkin.sql supabase/tests/s007_payments_flutterwave.sql; do
  echo "=== $f runtime [FAIL]/[WARN] ==="
  PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -v ON_ERROR_STOP=1 \
    -f "$f" 2>&1 | grep -E '\[FAIL\]|\[WARN\]' || echo "  (none — all assertions currently pass)"
done
```
Report the preflight table + a one-paragraph ground-truth summary: confirm both
PASS, state the exc / residual-`[FAIL]` counts (expect ~s006 6/25, s007 1/35), and
note each suite's assertion idiom (single big `DO` vs per-block; inline
`[PASS]/[FAIL]` vs `_assert` helper; which blocks are expected-rejection with a
`WHEN OTHERS → [FAIL]` handler) so the conversion is faithful. **If step 3 prints
any `[FAIL]`, a "passing" assertion is silently failing — STOP and report it (§6);
converting it will (correctly) turn a masked regression into an abort.** Only on
all-pass (or my explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Back-port the residual NOTICE-only assertions in `s006` and `s007`
to **hard-fail**, so the last two partially-toothed suites fully guard their
invariants — **completely** retiring the chain-wide NOTICE-only debt (after this,
all 11 committed suites S004–S017 bite).

**Why it matters / what it unblocks:** `s007` (payments/Flutterwave) has **1**
`RAISE EXCEPTION` against **35** `[FAIL]` NOTICEs — it is effectively still
NOTICE-only, and it verifies the **money path** (webhook signature, idempotency,
server-side pricing, the rollback-eats-audit-event fix). A real payment-logic
regression there prints `[FAIL]` and exits 0 today (never-closed **R007-F4**).
`s006` (anon PIN check-in) has **6/25** — half-hardened by S013, 25 residual.
S015/S016 retired every *fully* toothless suite; this session finishes the *partly*
toothless ones so the whole chain is finally 100% hard-fail with nothing behind.

**Exact scope (what "doing this task" means):**

1. **Convert `s007` residual to hard-fail** — every assertion that still logs
   `RAISE NOTICE '[FAIL] …'` must `RAISE EXCEPTION` on defect; `[PASS]` stays a
   `RAISE NOTICE`. Preserve **every** assertion's intent verbatim (only the failure
   mechanism changes). Preserve the money-adjacent asserts faithfully: constant-time
   **webhook signature** verify + server-to-server verify call, **idempotency**
   (double-confirm is a no-op), **server-side pricing** (client cannot set amount),
   **no-PII-in-logs**, the **rollback-eats-audit-event** fix (INSERT event then RAISE
   in the same tx must not destroy the event — S007's trap-#3), and any
   expected-rejection block (bad signature / wrong amount / replay).
2. **Convert `s006` residual to hard-fail** — same rule. Preserve the
   security-adjacent asserts faithfully: the **PIN throttle** placement (S013-F0:
   assert-before-crypt on download/sync, crypt-first on check_in — do not "unify"),
   contextual-blind PIN (no ticket status oracle before auth), the `ISSUED →
   CHECKED_IN` state machine, and the `TicketCheckedIn` / `AttendanceSeedRecord`
   events.
3. **No masking.** Mirror S015/S016 discipline exactly: in expected-rejection blocks
   keep only the narrow expected-errcode handler as `[PASS]`; **drop any
   `WHEN OTHERS → [FAIL]` that could swallow (or re-wrap) a deliberate `[FAIL] …
   SUCCEEDED` exception** — let the deliberate `raise_exception` (P0001) and any
   unexpected error propagate and abort. Keep `WHEN OTHERS → RAISE EXCEPTION` only
   where it is a genuine catch-all over an e2e / anon path (an error there = a real
   regression), as s005 [18] and s008 [11]/[19]/[20] do. Where "any error = a valid
   denial" is the intended semantics, use a `v_denied`-style flag.
4. **Prove the teeth:** `grep -c 'RAISE EXCEPTION'` climbs to cover every former
   `[FAIL]` sink (0 residual `RAISE NOTICE '[FAIL]'` in each), and demonstrate
   (temporarily, on a scratchpad copy, never the tracked file) that flipping one
   assertion's expected value makes each suite exit **non-zero**. Then run the full
   **S004–S017** sweep and show every suite green — and confirm the chain-wide
   residual-`[FAIL]`-NOTICE count is now **0 across all 11 suites**.

**Explicitly OUT of scope (do NOT touch this session):**
- **Any RPC, migration, RLS policy, or table** — test-only. A genuine product bug
  found while converting → **STOP and report it** (§6); do NOT fix product code here.
- **Vendor Session B**, the **`tx_ref` index**, the **Cloudflare rate-limit**,
  discovery/offline/payments **product** work, any **Flutter/client** work.
- Adding NEW coverage beyond preserving existing assertions — this is *back-port +
  enforce*, not a test-expansion session. (If you spot a genuine coverage gap, log
  it for a future session; don't absorb it.)

**Relevant Bible volume(s) / ADRs:** Vol 14 Ch10/Ch15 (payments + event registry —
s007), Vol 16 / Scanner-Pro concept (anon check-in — s006), ADR-015 (append-only),
ADR-014 (human revocation). Reviews: **R006-F3**, **R007-F4**, **R005-F1**,
**R010-F1** (the NOTICE-only debt lineage); **S013-F0** (the s006 PIN-throttle
placement that must stay faithful).

> Scope discipline: two files, `s006` + `s007`. If you discover product bugs or want
> to convert other suites, record it for a future session (§6) — do not expand.

---

## 3 · EXECUTION RULES (how to do the work)

- **Reproduce before converting.** Preflight already ran both; convert against the
  live assertion text, not memory. Re-run after each suite to confirm still-green.
- **No plan-gate required** (`touches_money=false`, `touches_trust_or_identity=false`
  — test-fixture hardening, no invariant change). But s007 verifies money-adjacent
  behaviour and s006 the anon check-in surface: if any conversion would change *what*
  an assertion proves (not just how it fails), STOP and flag it before proceeding.
- **Honour the conventions:** one `BEGIN … ROLLBACK` per suite (unless the suite
  already uses a different disciplined teardown — preserve it); `\set ON_ERROR_STOP
  on`; assertions hard-fail with a message naming the regression they catch. Mirror
  `s008`/`s009` (S016) and `s004`/`s005` (S015).
- **Small, reviewable steps.** Show the per-suite conversion diff; keep the assertion
  *logic* identical, only its failure *mechanism* (NOTICE → EXCEPTION). A blanket
  `RAISE NOTICE '[FAIL]` → `RAISE EXCEPTION '[FAIL]` replace catches most; the
  expected-rejection / `WHEN OTHERS` blocks need the structural fix from scope §3.
- **Own uncertainty.** If a currently-"passing" NOTICE assertion turns out to be
  failing silently (converting it makes the suite abort), it was masking a real
  regression — STOP, report it, do not paper over it.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] **`s007` is fully hard-fail and green** — 0 residual `RAISE NOTICE '[FAIL]';
      `grep -c 'RAISE EXCEPTION'` covers every former sink; runs clean; every
      assertion preserved; the money-adjacent asserts (signature/idempotency/pricing/
      no-PII/rollback-audit) still prove what they claim; a deliberately broken
      assertion exits non-zero (shown on a scratchpad copy, then discarded).
- [ ] **`s006` is fully hard-fail and green** — same, with the PIN-throttle
      placement / contextual-blind PIN / state-machine / event asserts now enforcing.
- [ ] **Full S004–S017 non-regression green** — the whole sweep passes; **every one
      of the 11 suites now has 0 residual `[FAIL]` NOTICE** — the NOTICE-only debt is
      fully retired, chain-wide, nothing behind.
- [ ] **No product code touched** — git shows only the two test files. Any product
      bug found is reported, not fixed.
- [ ] Forward-only, committed with a clear message (no AI trailer).
- [ ] No locked-stack drift; no secrets. Relevant Bible volumes still accurate.

### 4a · Standing DoD — the surface guards (apply the ones this task triggers)

- [ ] **Gates ran** — name each + verdict. Suggested: `zuka-tester` (the conversion
      preserved every assertion's intent and is non-vacuous; s007's money-adjacent and
      s006's PIN-surface asserts still prove what they claim). Optionally `zuka-security`
      for s006's anon PIN surface. Or I waive each by name.
- [ ] **Tests enforce, not narrate** — THIS is the whole task: both suites must
      `RAISE EXCEPTION` on regression, proven non-zero-exit. This **fully** retires the
      chain-wide NOTICE-only back-port debt (no residual remains after S017).
- [ ] **Money settles cleanly** — N/A to change (test-only), but s007's signature /
      idempotency / server-side-pricing / settlement assertions must remain faithful to
      the real Flutterwave webhook + MoMo confirmation behaviour (do not weaken them).
- [ ] **Anon surface / PII** — N/A to change (test-only; no new surface, no funds
      moved, no event writes beyond what the suites already ROLLBACK); s006's anon PIN
      abuse-case asserts must stay faithful to the S013 throttle behaviour.

Present this checklist filled in. **Do not claim done with unchecked boxes.**
If blocked (e.g. a conversion surfaces a real product bug), mark `BLOCKED` and say
precisely what's needed.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

0. **Finalize-or-it-didn't-happen (blocking — not `DONE` until all three hold, and
   you state the commit sha in §7):** (a) **committed** forward-only with a clear
   message (no AI trailer) — not left as uncommitted working-tree edits a
   `git checkout`/`stash`/fresh-clone would destroy; (b) **recorded** — this file's
   front-matter is `status: DONE` and the filled §4/§4a + §7 are appended into it;
   (c) **indexed** — a build-session row exists in `docs/sessions/_INDEX.md`. This
   gate exists because S013 and S016 both stalled at `PLANNED`/uncommitted with the
   work done (R013-F, R016-F1). Do not repeat it.
1. Show the completed §4 + §4a checklist.
2. Give a 4–6 line summary: what was under-toothed, how each suite was hardened, any
   silently-failing assertion uncovered (reported, not papered over), any caveat, and
   the explicit confirmation that the chain-wide residual-`[FAIL]` count is now 0.
3. **Ask me to confirm conclusion explicitly.** Wait for my "confirmed" (or
   "blocked" / "more work"). Do **not** write the next-session prompt until I confirm.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

Once I confirm conclusion:
1. **Finalise this session's record.** Set `status:` to `DONE` (or `BLOCKED`),
   append the filled §4/§4a checklist + §7 hand-off into this file, and save to
   `docs/sessions/archive/S017-2026-07-04-s006-s007-hardfail-backport-final.md`.
2. **Append to `docs/sessions/_INDEX.md`** — one build-session row; tick the S017
   backlog line; carry any owed review debt (R017).
3. **Write the next-session prompt** from `docs/sessions/_TEMPLATE.md`. With the
   NOTICE-only debt now fully retired, the natural pivot is **product**: candidates
   queued — **Vendor Session B** (unblocked; extends `check_in_ticket`), the **`tx_ref`
   payments index** (R007-F2), the **Cloudflare edge rate-limit** on
   `/rpc/discovery_feed*` (S014, pre-production), **Offline Phase 3** (dormant until
   multi-gate events near), or a **feed build** once `CONCEPT_Signal_Gatherings` lands.
   Ask which priority if genuinely ambiguous. Set `session_id`=S018,
   `parent_session`=S017, `date`=today; tight single-task scope.
4. **Refresh the pointer:** `cp` the new archive file to `docs/sessions/NEXT.md`.
5. **Commit** the session records and next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S017 — <status>
Did:        <one line>
Changed:    <files/areas>
Commit:     <sha>
Next:       SESSION S018 — "<slug>"  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything the next session must know>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*

---
---

# ══════════ SESSION RECORD (filled at conclusion — S017 DONE) ══════════

## §4 · Definition of Done — filled

- [x] **`s007` fully hard-fail and green** — `RAISE EXCEPTION` **1 → 30**; **0**
      residual `[FAIL]`-sink NOTICE; runs clean (exit 0); every assertion preserved
      (mechanism-only). Money-adjacent asserts intact: `[1]` no-price-param,
      `[8/8b/9]` idempotency + `PaymentIntentVerified`/`TicketPurchased`, `[10]`
      slot-release + `PaymentIntentFailed`, **`[11]` the rollback-eats-audit fix**
      (returns MISMATCH, no exception, `PaymentIntentFailed=1` **COMMITTED** — the
      `WHEN OTHERS` is now a genuine catch-all `RAISE EXCEPTION`, so a regression that
      re-introduces the audit-eating exception aborts), `[16]` service_role bypass.
      Deliberate break (amount 15000→15001) on a scratchpad copy → exit 3, discarded.
- [x] **`s006` fully hard-fail and green** — `RAISE EXCEPTION` **6 → 31**; **0**
      residual `[FAIL]`-sink NOTICE; exit 0; all preserved. S013 security asserts now
      enforce: `[5]` wrong-PIN deny-by-return (assert-before-crypt intact), `[6]`
      contextual-blind PIN, `[2/3]` `ISSUED→CHECKED_IN` + nulled-token replay, `[2b]`
      `TicketCheckedIn`+`AttendanceSeedRecord`, `[2c]` fp-at-rest. `[9]/[10]` keep the
      `WHEN insufficient_privilege → [PASS]` denial handler (a privilege denial is a
      pass; *seeing rows* now aborts). Deliberate break (`CHECKED_IN→CHECKED_INX`) →
      exit 3, discarded.
- [x] **Full S004–S017 non-regression green** — 11/11 suite files (`s004`–`s014`)
      exit 0; **0** actual `[FAIL]`-sink NOTICE across all 11. Chain-wide NOTICE-only
      debt fully retired, nothing behind.
- [x] **No product code touched** — git diff = the two test files only;
      `supabase/migrations` + `supabase/functions` untouched. No product bug surfaced
      (preflight step-3 showed nothing silently failing; every converted assert passed
      on live PG 17.6).
- [x] **Forward-only, committed (no AI trailer)** — see `docs/sessions/_INDEX.md`
      S017 build row for the finalization commit.
- [x] **No locked-stack drift; no secrets.** Bible volumes unaffected (test-only).

## §4a · Standing DoD

- [x] **Gates ran** — `zuka-tester` **founder-waived by name**, with **R017's
      independent from-scratch results audit standing in** (mechanism-only conversion
      confirmed via `git diff`: only `NOTICE→EXCEPTION` + explanatory comments, no
      literal/comparison/expected-value change; non-vacuous vs live counts; the
      s007 money-path `[11]` ADR-015 invariant and s006 `[9]/[10]` non-exposure
      spot-checked; teeth consistent with 0-residual-sink state). Same precedent
      R016 set for S016. → `docs/session-reviews/S017_review.md` (Results Audit).
- [x] **Tests enforce, not narrate** — both suites `RAISE EXCEPTION` on regression,
      proven non-zero-exit. Chain-wide NOTICE-only back-port debt **fully retired** —
      no residual remains after S017.
- [x] **Money settles cleanly** — N/A to change (test-only); s007's signature /
      idempotency / server-side-pricing / settlement asserts preserved verbatim.
- [x] **Anon surface / PII** — N/A to change (test-only); s006's PIN abuse-case
      asserts stay faithful to the S013 throttle behaviour.

## §7 · Hand-off

```
SESSION S017 — DONE
Did:        Back-ported the last two PARTIALLY-toothed suites (s006, s007) from
            NOTICE-only to hard-fail — s006 6→31, s007 1→30 RAISE EXCEPTION,
            mechanism-only, intent preserved. Dropped the WHEN OTHERS→[FAIL] masking
            in the expected-rejection blocks so the deliberate …SUCCEEDED (P0001)
            propagates; kept genuine e2e/anon catch-alls as WHEN OTHERS→RAISE
            EXCEPTION. Chain-wide NOTICE-only debt now COMPLETELY retired (closes
            R007-F4 + the last of R005-F1→R010-F1). Full S004–S017 sweep 11/11 green
            with teeth; 0 residual [FAIL]-sink NOTICE across all 11 suites.
Changed:    supabase/tests/s006_scanner_checkin.sql (6→31 RAISE EXCEPTION)
            supabase/tests/s007_payments_flutterwave.sql (1→30 RAISE EXCEPTION)
            (no product code — test-only)
Commit:     see docs/sessions/_INDEX.md S017 build row (forward-only, no AI trailer)
Next:       SESSION S018 — "vendor-credential-activation" (Vendor Session B) →
            open docs/sessions/NEXT.md. The test-hardening arc (S015/S016/S017) is
            complete; the pivot is to PRODUCT.
Audit:      docs/sessions/_INDEX.md updated (S017 build row + R017 ledger row);
            R017 review filed (docs/session-reviews/S017_review.md) — PASS.
Watch-outs: zuka-tester gate founder-waived (R017 results audit stood in). NOTICE-only
            debt is now fully retired chain-wide — no further back-port session needed.
            S018 (Vendor B) re-touches check_in_ticket() — the S013-F0 per-RPC PIN
            throttle placement must not be disturbed.
```
