---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S018"
date:          "2026-07-05"
slug:          "vendor-commission-lock"
parent_session: "S017"
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "revenue_model"     # vendor commission ledger — Zuka's own B2B fee
touches_money: true                # commission debt = money vendors owe Zuka →
                                   # PLAN-GATE REQUIRED (§3) + zuka-legal/zuka-security
touches_trust_or_identity: false   # commission ≠ trust. BUT vendor_company.reputation
                                   # is an inert numeric column (R011-F1) — DO NOT touch it
drl_impact:    "none"              # a ledger + derived cache; no intelligence/prediction
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S018 · 2026-07-05 · "vendor-commission-lock"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S017** (chosen by the founder as
> the product pivot after the test-hardening arc S015/S016/S017 completed).
>
> **This is a MONEY-DOMAIN session.** It touches the commission/revenue posture,
> so §3's **plan-gate is mandatory**: state the plan and wait for the founder's
> go-ahead *before* writing code. The `zuka-legal` and `zuka-security` gates are
> **not optional** here — this is the exact money-routing/settlement lens the
> R001–R011 chain flagged as a standing blind spot (never ran on S007 payments).
>
> **Framework (reach-for):** **PACT** (payments/trade-off reasoning) or **SOLVE**
> (constrained schema problem) fits a money-posture-sensitive schema task.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, **red line 4** (money posture:
   Zuka is not a payment aggregator) and **red line 1** (trust is never a number —
   governs why `vendor_company.reputation` stays inert).
2. `CLAUDE.md` — the operating contract (locked stack, **§5 money posture / NPS
   Act 2020**, routing table, WSL2 watch-out).
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — then read
   **Vol 14** (Ticketing & Commerce) and **Vol 23 Ch6** (Bank of Uganda / PSP-only
   money movement) + **Ch9** (Anti-Drain Principles). Do not work from memory.
4. `docs/concepts/DESIGN_Vendor_Marketplace.md` — **the design of record for this
   session.** Read **§2 Q6** (`fee_cleared` precomputed-cache design), **§4**
   (Commission and Money Posture — the hard constraint), and **§7 step 4**
   (Session C's exact deliverables). Also `docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md`
   Ch 3G/Ch 9 for the anti-drain reasoning.
5. `docs/sessions/_INDEX.md` — S011 built the vendor foundation (Session A:
   `vendor_company`/`vendor_team`/`vendor_team_member` + RLS + ADR-022 circular-RLS
   primitive); `vendor_company.fee_cleared BOOLEAN NOT NULL DEFAULT true` **already
   exists** (S011 stored the column; **this session wires its real derivation**).

Confirm in one line that you've loaded these and state ZUKA's identity in your own
words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run the standard preflight and **report a pass/fail table** (real project repo at
its root, NOT `migmatNails/zukabible`; nine `.claude/agents/` present;
`docs/sessions/_INDEX.md` present). **WSL2 watch-out:** the `supabase` CLI shim may
be broken on this machine — use `psql` directly against `127.0.0.1:54322`. If any
structural check fails, STOP, show the fix, wait.

Then establish **task-specific ground truth** before touching anything:
```bash
# vendor_company + fee_cleared already exist (S011); commission_debt_ledger must NOT yet:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\d public.vendor_company" | grep -i fee_cleared
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\dt public.commission_debt_ledger"  # expect: no rows / does not exist
# confirm the full S004–S017 suite is green before you build on top of it:
ls supabase/tests/s0*.sql
```
Report the preflight table + a one-paragraph ground-truth summary: confirm
`fee_cleared` exists and defaults `true`, `commission_debt_ledger` does not yet
exist, and the existing suite is green. Only on all-pass (or my explicit waiver)
continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Vendor Session C — the **commission lock**: an append-only
`commission_debt_ledger`, the `fee_cleared` derivation that flips
`vendor_company.fee_cleared` on every ledger write, and the `settle_commission_debt()`
RPC. This is the money-mechanism that **Vendor Session B** (credential + activation)
reads at scan time — B is blocked on it.

**Why it matters / what it unblocks:** `check_in_ticket()`'s future vendor branch
(Session B) must read `vendor_company.fee_cleared` off the already-locked scan path
as a single indexed boolean — "instant unlock, no appeal queue" (Design §2 Q6). That
flag has no real derivation yet (S011 just stored `DEFAULT true`). This session
builds the ledger that is its source of truth and the trigger that keeps the cache
honest, so B can land cleanly afterward.

**Exact scope (what "doing this task" means) — grounded in Design §4 + §7 step 4:**

1. **`commission_debt_ledger`** — **append-only (ADR-015): no UPDATE, no DELETE;
   corrections append.** Minimum-viable columns per Design §4:
   `vendor_company_id (FK → vendor_company)`, `entry_type ('accrual'|'settlement')`
   CHECK, `amount_ugx BIGINT` (**integer minor units UGX; CHECK > 0**),
   `source_gathering_id (FK → gathering, nullable for a settlement)`, `created_at`.
   **It never holds vendor money** — it is a record of what a company owes *Zuka*
   for sales Zuka drove (anti-drain, Ch 3G). CanonicalEntity metadata per the S011
   pattern if the house style requires it.
2. **`fee_cleared` derivation** — a function + trigger (or a single function called
   in-tx by the writers) that, **in the same transaction as each ledger write**,
   recomputes `vendor_company.fee_cleared`: an `accrual` sets it `false`; a
   `settlement` sets it `true` **only if no other unsettled `accrual` remains** for
   that company. Precomputed-flag design (Design §2 Q6), **not** a live aggregate
   at scan time. Must be race-safe (an accrual and a settlement posting concurrently
   must not leave the cache wrong — use the same `FOR UPDATE` discipline S009/S013
   established).
3. **`settle_commission_debt()`** RPC — writes a `settlement` ledger entry and flips
   `fee_cleared`. **`SECURITY DEFINER`; `REVOKE EXECUTE … FROM PUBLIC` (name PUBLIC);
   grant only the authorised caller** (service_role / the fee-payment confirmation
   path — a vendor must not self-settle a debt they haven't paid). Bind identity via
   `auth.uid()`/`request.jwt.claim`, **never `current_user`** (trap #2). Idempotent
   on a re-posted settlement (double-confirm is a no-op — mirror `confirm_ticket_payment`).
4. **RLS** on `commission_debt_ledger` — an owner reads only their own company's
   ledger (reuse the S011 `get_vendor_company()` / ADR-022 curated-read pattern; do
   not re-expose owner-scoped fields). No client role writes it directly.
5. **Tests** (`s015_…`? — pick the next free `s0NN` suite number; **hard-fail from
   the start**, mirror S010+): append-only enforced (UPDATE/DELETE rejected);
   `fee_cleared` flips correctly on accrual→settlement including the "other unsettled
   accrual remains → stays false" case; the concurrency/`FOR UPDATE` path; `settle_…`
   grant hygiene (anon/authenticated **denied**); idempotent double-settle; UGX
   `amount_ugx > 0` CHECK; RLS non-exposure of another company's ledger.

**Explicitly OUT of scope (do NOT touch this session):**
- **`check_in_ticket()` and the accrual write-path** — wiring the accrual insertion
  into the scan/vendor branch is **Session B**. C builds the *mechanism* (table +
  derivation + settle RPC); it does not decide *when* an accrual is written. (You may
  write a test that inserts an accrual directly to exercise the derivation — that is
  not the same as wiring it into `check_in_ticket`.)
- **`vendor_presence`, `VendorPresenceActivated/Blocked`, `vendor_feed()`, the vendor
  console** (Sessions B / F).
- **The Flutterwave vendor-fee collection path / `register_vendor_credential()`**
  (Session D). C does not build the fee *payment*; it builds the debt *ledger* that a
  fee payment later settles.
- **`vendor_company.reputation`** — the inert `NUMERIC(3,2)` column. **Do not
  activate, populate, or read it.** R011-F1 is unresolved: numeric reputation needs a
  founder ruling vs SOUL red line 1 ("trust never a number") before any use.
- **Route B (poster-based activation)** — external dependency, not scheduled.
- Any new dependency / stack change (would need an ADR — propose, don't add).

**Relevant Bible volume(s) / ADRs:** Vol 14 (Ticketing & Commerce), Vol 23 Ch6/Ch9
(PSP money movement + anti-drain). **ADR-015** (append-only ledger), **ADR-022**
(S011 circular-RLS primitive — reuse for the ledger's owner-read), **ADR-014**
(human revocation). Design: `DESIGN_Vendor_Marketplace.md §2 Q6 / §4 / §7`.
Known-traps to verify: **#1** (REVOKE EXECUTE on the SECURITY DEFINER settle fn),
**#2** (`current_user` ≠ caller), **#3** (if you emit a domain event, INSERT-then-
RAISE in one tx destroys it — emit via return value / after), **#5** (forward-only,
no rollback migration).

> Scope discipline: the deliverable is the ledger + derivation + settle RPC + their
> tests. If you find B-shaped work (accrual wiring) or C-adjacent gaps, **log it for
> a future session** (§6) — do not absorb it. One session, one task.

---

## 3 · EXECUTION RULES (how to do the work)

- **PLAN-GATE (mandatory — `touches_money: true`).** Before writing any code, state:
  (a) the ledger schema + the derivation mechanism (trigger vs in-tx function) and why
  it is race-safe; (b) who is authorised to call `settle_commission_debt()` and how
  identity is bound; (c) the affected volumes/ADRs; (d) the DRL/CRL implication (this
  is Phase-1 data, no intelligence). **Then wait for the founder's go-ahead.** Do not
  code before confirmation.
- **Run the money gates — they are not optional.** Per `CLAUDE.md` routing
  (revenue/payment domain): **`zuka-legal`** must confirm the ledger keeps Zuka out of
  NPS-Act aggregator status (it records a *debt owed to Zuka*, never custody of
  buyer→vendor money — Design §4 NPS confirmation), and **`zuka-security`** must audit
  the `settle_…` grant hygiene + ledger RLS. **`zuka-backend`** leads the build;
  **`zuka-tester`** proves the invariants; **`zuka-reviewer`** checks ADR-015/ADR-022
  conformance. A quick **`zuka-reality-checker`** pass confirms C is Phase-1 in-scope
  (not over-building ahead of B). Name each gate + verdict in §4a, or the founder
  waives each by name.
- **Research before building.** Don't invent an API surface — verify the S011
  `vendor_company`/`get_vendor_company()` surface and the `confirm_ticket_payment`
  idempotency pattern against the real migrations before mirroring them.
- **Honour the constitutional rules:** append-only (ADR-015 — the ledger has no
  UPDATE/DELETE), forward-only migrations, `SECURITY DEFINER` REVOKE hygiene, money in
  **integer minor-unit UGX**, no raw PII in any append-only store, Africa-first (the
  scan-time read must stay a single indexed boolean — no latency added to check-in).
- **Small, reviewable steps.** Show the migration + function diffs; explain the
  derivation's concurrency reasoning explicitly.
- **Own uncertainty.** If the derivation or the settle-authz has a real ambiguity,
  say so and stop — a wrong money-cache is worse than a slow one.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task) — FILLED, S018

- [x] **`commission_debt_ledger` exists, append-only** — migration applies cleanly
      forward-only; `UPDATE`/`DELETE` **rejected** (tests [1]/[2], narrow `raise_exception`
      errcode); `entry_type`/`amount_ugx > 0` CHECKs proven (tests [3]/[4]).
- [~] **`fee_cleared` derivation is correct and race-safe** — accrual → `false`;
      settlement → `true` only if no other unsettled accrual remains (both cases
      tested, [5]-[8], balance model). **Partial**: `FOR UPDATE` lock-before-read
      ordering is present in both the trigger and `settle_commission_debt()`
      (confirmed by zuka-backend + zuka-security code inspection) and the sequential
      multi-write chain [5]-[9] proves correct recomputation across repeated writes —
      but no true two-session concurrent-write harness exists. zuka-tester flagged
      this as a real, not-fully-closed line item. Carried to backlog (mirrors the
      pre-existing, never-resolved R010-F2 gap), not silently checked off. Scan-time
      read stays a single indexed boolean, unchanged.
- [x] **`settle_commission_debt()` is locked** — `SECURITY DEFINER`,
      `REVOKE EXECUTE … FROM PUBLIC, anon, authenticated`, `GRANT service_role` only;
      no `current_user` (GRANT boundary is the identity binding, mirrors
      `confirm_ticket_payment`); anon/authenticated denied (test [10a/b]),
      service_role retains EXECUTE (test [10c]); idempotent double-settle (test [9]).
- [x] **RLS non-exposure** — owner-only (narrower than S011's owner-or-member helper,
      founder-ruled judgment call #2); cross-company non-exposure (test [11]);
      non-owner team member denied (test [12]); anon denied (test [13]).
- [x] **Tests enforce, not narrate** — `s015_commission_debt_ledger.sql`, 14/14
      hard-fail (`RAISE EXCEPTION`); full **S004–S015 sweep: 12/12 suites exit 0**.
- [x] **No out-of-scope files** — `check_in_ticket`, `vendor_presence`, `reputation`,
      the Flutterwave path untouched (confirmed via git diff by zuka-reality-checker).
- [x] Forward-only, committed (no AI trailer) — `7c2babb`. No locked-stack drift; no
      secrets.
- [x] Relevant Bible volumes accurate — Vol 14 Ch15 registry updated same-commit
      (`VendorCompanyLocked`/`VendorCompanyUnlocked` added).

### 4a · Standing DoD — the surface guards (apply the ones this task triggers) — FILLED

- [x] **Gates ran** — `zuka-legal` **PASS** (non-aggregator posture confirmed; no PII)
      · `zuka-security` **PASS-WITH-FIXES** (0 Crit/High; LOW fixed in-session —
      explicit `REVOKE` added on the trigger function; MED **carried to Session D** —
      `settle_commission_debt()` takes no payment-ref/amount, so D's webhook must
      assert the confirmed PSP amount ≥ outstanding before calling settle, or the
      RPC gains a payment_ref/amount arg it asserts against) · `zuka-backend` **PASS**
      (no correctness bugs after independent deep review) · `zuka-tester` **CONCERNS**
      (2 of 3 findings fixed in-session — narrowed `WHEN OTHERS`→specific errcode in
      [1]/[2]; the third, the concurrency-proof gap, is real and carried to backlog,
      not fixed) · `zuka-reviewer` **PASS** (ADR-015/022/014 conformance) ·
      `zuka-reality-checker` **SHIP** (in-scope; `reputation` untouched).
- [x] **Tests enforce, not narrate** — hard-fail, re-runnable; chain sweep green.
- [x] **Privileged functions are locked** — `settle_commission_debt()` REVOKEd from
      PUBLIC/anon/authenticated, identity-bound via GRANT boundary, anon-denied test
      shipped (trap #1/#2). `_commission_debt_ledger_recompute_fee_cleared()` also
      explicitly REVOKEd (zuka-security LOW, fixed) though not independently
      exploitable (trigger-only function).
- [x] **Money settles cleanly** — no funds settle in this session; the ledger only
      ever records a debt owed **to Zuka itself** (its own B2B platform fee), never
      buyer→vendor money — zuka-legal confirmed the non-aggregator posture holds
      (Design §4). No PaymentIntent/TTL introduced.
- [x] **No raw PII in the immutable store** — ledger carries `vendor_company_id`/
      `source_gathering_id` by reference only; emitted event payloads carry only
      company id, amount, and ledger-entry id.

Present this checklist filled in. **Do not claim done with unchecked boxes.** If
blocked, mark `BLOCKED` and say precisely what's needed.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

0. **Finalize-or-it-didn't-happen (blocking — not `DONE` until all three hold, and
   you state the commit sha in §7):** (a) **committed** forward-only, no AI trailer;
   (b) **recorded** — front-matter `status: DONE` + the filled §4/§4a + §7 appended
   into this file; (c) **indexed** — a build-session row in `docs/sessions/_INDEX.md`.
   (S013/S016 both stalled at PLANNED/uncommitted — R013-F/R016-F1. Do not repeat it.)
1. Show the completed §4 + §4a checklist.
2. Give a 4–6 line summary: the ledger + derivation + settle RPC, the money-posture
   confirmation (Zuka not an aggregator), any caveat, and confirmation that Vendor
   Session B is now unblocked (has a real `fee_cleared` to read).
3. **Ask the founder to confirm conclusion explicitly.** Wait for "confirmed"
   (or "blocked"/"more work"). Do **not** write the next-session prompt until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm)

Once the founder confirms:
1. **Finalise this session's record** — `status: DONE` (or `BLOCKED`), append the
   filled §4/§4a + §7 into this file at
   `docs/sessions/archive/S018-2026-07-05-vendor-commission-lock.md`.
2. **Append to `docs/sessions/_INDEX.md`** — one build row; tick the S018 backlog
   line; carry owed review debt (**R017 is done; R018 will be owed for THIS session**).
3. **Write the next-session prompt** from `docs/sessions/_TEMPLATE.md`. The natural
   next step is now **Vendor Session B** (credential + activation — extends
   `check_in_ticket()` to read the `fee_cleared` this session just made real, writes
   `vendor_presence`, fires VendorPresenceActivated/Blocked; **B re-touches
   `check_in_ticket` — the S013-F0 per-RPC PIN throttle placement must not be
   disturbed**). Alternatives if the founder redirects: the `tx_ref` payments index
   (R007-F2), Vendor Session D (organiser vendor setup — parallel-safe), or the
   Cloudflare edge rate-limit (S014 residual). Set `session_id`=S019,
   `parent_session`=S018, `date`=today; tight single-task scope.
4. **Refresh the pointer:** `cp` the new archive file to `docs/sessions/NEXT.md`.
5. **Commit** the session records and next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S018 — DONE
Did:        Built the commission lock: append-only commission_debt_ledger,
            fee_cleared derivation trigger (race-safe FOR UPDATE, balance
            model), settle_commission_debt() RPC (service_role-only,
            idempotent), owner-only RLS. VendorCompanyLocked/Unlocked
            registered in Vol 14 Ch15 same-commit.
Changed:    supabase/migrations/20260705100000_commission_debt_ledger.sql,
            supabase/migrations/20260705100001_fn_commission_debt_ledger.sql,
            supabase/tests/s015_commission_debt_ledger.sql,
            docs/architecture/bible-v4/14_Ticketing_Commerce.md
Commit:     7c2babb
Next:       SESSION S019 — Vendor Session B (credential + activation)
            → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: (1) vendor_company.fee_cleared now has a REAL derivation — B can
            read it off the already-locked check_in_ticket() scan path as a
            single indexed boolean, no live query needed. (2) Concurrency:
            FOR UPDATE lock-before-read is present in both the trigger and
            settle_commission_debt(), verified by code inspection + a
            sequential multi-write test chain, but NOT by a true two-session
            harness — carried to backlog (mirrors R010-F2). (3) zuka-security
            MED for Session D: settle_commission_debt() takes no payment
            reference — D's webhook must assert confirmed PSP amount ≥
            outstanding before calling settle, or the RPC needs a payment-ref
            arg. (4) B must not disturb the S013-F0 per-RPC PIN throttle
            placement when extending check_in_ticket().
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
