---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S019"
date:          "2026-07-05"
slug:          "vendor-credential-activation"
parent_session: "S018"
status:        "PLANNED"            # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ticketing"         # vendor credential + scan-time activation — BUT it
                                   # re-touches check_in_ticket() (smart_bucket_qr scan
                                   # path) → zuka-security is MANDATORY (S013-F0 throttle)
touches_money: false               # READS vendor_company.fee_cleared (a boolean cache);
                                   # moves/records NO money — writes no ledger entry.
                                   # Money-posture-adjacent: it ENFORCES the C fee-lock.
touches_trust_or_identity: false   # but the scan path is security-critical; the S013-F0
                                   # per-RPC PIN throttle is a load-bearing invariant.
drl_impact:    "none"              # a presence record + a boolean-gated branch; no intelligence
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S019 · 2026-07-05 · "vendor-credential-activation"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: written by session **S018** (commission-lock). S018 built the
> `fee_cleared` derivation this session **reads**; **B was blocked on C — now
> unblocked.**
>
> **This session re-touches `check_in_ticket()` — the Crown-Jewel scan path.**
> That function carries the **S013-F0 (CRITICAL, R013)** per-RPC PIN throttle
> whose *placement is load-bearing*. A `CREATE OR REPLACE` that reproduces the body
> incorrectly re-opens a venue-wide door-DoS. So §3's **plan-gate is mandatory**
> (security-critical scan-path change), and the **`zuka-security` gate is not
> optional**.
>
> **Framework (reach-for):** **RACE** (new feature: credential → activation) for the
> build shape; **PACT** for the throttle-preservation / fee-lock trade-off reasoning.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology (**Gathering** not Event,
   **Person** not User), **red line 5** (zero-login discovery is sacred — do NOT
   touch `discovery_feed()`; vendor discovery is a *separate* future RPC), **red
   line 6** (Africa-first: the scan-time read must add no latency to check-in).
2. `CLAUDE.md` — operating contract (locked stack, routing table, **WSL2 watch-out**).
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — then read
   **Vol 14 Ch6/Ch7** (Matching Engine, contextual-blind scanner) and **Vol 14
   Ch15** (event registry — you will add two events, same-commit) + **Vol 10 Ch11**
   (AttendanceSeedRecord — the Memory OS seed the current check-in already emits;
   do not disturb it). Do not work from memory.
4. `docs/concepts/DESIGN_Vendor_Marketplace.md` — **the design of record.** Read
   **§1 VendorPresence** (the entity), **§2 Activation Flow** (Q trigger point, Q
   Route B, Q fee-cleared check — the exact `check_in_ticket()` extension), **§5**
   (Phase-1 / Route-A cut lines) and **§7 SESSION B** (this session's exact scope).
5. `docs/session-reviews/S018_review.md` (R018) — two carried findings you must
   honour: **R018-F1** (settle needs a PSP-amount assert — *Session D, not you*) and
   the **deadlock-hygiene note**: `check_in_ticket()` must read `fee_cleared`
   **without `FOR UPDATE`** and, if it ever locks `vendor_company`, do so **last** —
   `settle_commission_debt()` takes a `vendor_company` `FOR UPDATE`, so a lock-order
   cycle is the risk.
6. `docs/sessions/_INDEX.md` — S011 built vendor company/team (Session A); S018
   built `commission_debt_ledger` + the `fee_cleared` derivation trigger + `settle`
   (Session C). `vendor_company.fee_cleared BOOLEAN NOT NULL DEFAULT true` is now
   **really derived** — this session reads it at the gate.

Confirm in one line that you've loaded these and state ZUKA's identity in your own
words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run the standard preflight and **report a pass/fail table** (real project repo at
its root, NOT `migmatNails/zukabible`; nine `.claude/agents/` present;
`docs/sessions/_INDEX.md` present). **WSL2 watch-out:** the `supabase` CLI shim may
be broken — use `psql` directly against `127.0.0.1:54322`; `supabase status` after
`supabase start --ignore-health-check`.

Then establish **task-specific ground truth** before touching anything:
```bash
# The CURRENT (S013-hardened) check_in_ticket — you extend THIS body, throttle intact:
grep -n 'check_in_ticket' supabase/migrations/20260704100002_pin_hardening_functions.sql
# fee_cleared derivation (S018) exists and is real:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\d public.commission_debt_ledger"
# vendor_presence must NOT yet exist (this session creates it):
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\dt public.vendor_presence"   # expect: does not exist
# vendor_team exists (Session A — resolve target for credential_id):
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\dt public.vendor_team"
# next free test-suite number:
ls supabase/tests/s0*.sql   # expect highest = s015 → you write s016
```
Report the preflight table + a one-paragraph ground-truth summary: confirm the
current `check_in_ticket` source location + that its **S013-F0 throttle** is present,
`fee_cleared` is real, `vendor_presence` does not exist, `vendor_team` exists, and the
full S004–S015 suite is green. Only on all-pass (or my explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Vendor Session B — **credential + scan-time activation (Route A
only)**: define the vendor credential, create the `vendor_presence` lifecycle table,
and extend `check_in_ticket()` in place so that scanning a **vendor-class** credential
reads `vendor_company.fee_cleared` off the already-locked scan path and either
**activates** the listing (`VendorPresenceActivated`) or **blocks** it with a
gate-visible message (`VendorPresenceBlocked`) — the "told at the gate, not discovered
by silence" rule (Design §2 Q, Ch 3G). This is what makes S018's `fee_cleared` a real
lock instead of an inert boolean.

**Why it matters / what it unblocks:** "No scan, no listing" becomes true **by
construction** — activation happens in the *same transaction* as check-in, so no
listing can go live without a real scan and no second call can be skipped or replayed.
It makes S018's commission lock *enforceable*, and it is the prerequisite for Session F
(attendee `vendor_feed()` + vendor console).

**Exact scope — grounded in Design §7 SESSION B + §1 + §2:**

1. **Credential shaping (forward-only CHECK updates):** add `'vendor'` to
   `ticket.ticket_type`'s CHECK and `'vendor_listing_fee'` to
   `ticket.provenance_origin`'s CHECK (Design §5). No new ticket *states* (Design §1
   verified `check_in_ticket` already status-guards on ISSUED→CHECKED_IN — a vendor
   credential rides the identical lifecycle).
2. **`vendor_presence`** — the listing-lifecycle entity (Design §1). Columns:
   `vendor_team_id → vendor_team`, `gathering_id → gathering`, `credential_id →
   ticket.id`, `status` CHECK `[DORMANT|ACTIVATING|LIVE|PAUSED|CLOSED]`,
   `location_text`, `activated_at`, `closed_at`, + the S011 CanonicalEntity metadata
   (`attributes`/`version`/`created_at`/`updated_at` + `set_updated_at` trigger).
   **This table is MUTABLE (status toggles later in Session F) — it is NOT append-only;
   do not put the ledger's append-only triggers on it.** RLS: the owning
   company/team may read their own presence (reuse the S011 `_vendor_company_ids_for_caller()`
   / ADR-022 pattern — team-visible is correct here, unlike the debt ledger); **no
   client-role direct write** (writes happen only inside `check_in_ticket()` /
   Session F's toggle, both SECURITY DEFINER).
3. **Extend `check_in_ticket()` IN PLACE** (`CREATE OR REPLACE`, reproducing the
   **current S013-hardened body verbatim** — see the CRITICAL watch-out below). Add
   `t.ticket_type` to the ticket SELECT; **after** the existing status `UPDATE ... SET
   status='CHECKED_IN'` and alongside the existing `TicketCheckedIn` /
   `AttendanceSeedRecord` inserts, add the vendor branch (Design §2):
   ```
   IF v_ticket_type = 'vendor' THEN
       resolve vendor_team + vendor_company via credential_id = this ticket
       read vendor_company.fee_cleared   -- PLAIN read, NO FOR UPDATE (R018 deadlock note)
       IF fee_cleared THEN  INSERT vendor_presence (... status='LIVE');  emit VendorPresenceActivated
       ELSE                 set v_vendor_lock_message; emit VendorPresenceBlocked   -- NO RAISE
   END IF;
   ```
   **A blocked listing is NOT a check-in failure** — the Person is still checked in as
   an attendee; only the *listing* is withheld. **Do not `RAISE` on the block path**
   (and emit the event *before* any possible later raise — trap #3).
   `check_in_ticket()`'s `RETURNS TABLE` gains **one nullable column**
   `vendor_lock_message TEXT` carrying the Ch 3G gate message; the 99% attendee path
   returns it `NULL`.
4. **Two new domain events** — `VendorPresenceActivated` · `VendorPresenceBlocked`
   (Design §5 event list). **Register both in the Vol 14 Ch15 event registry
   same-commit** (the S018/S010 convention — a one-line append to
   `docs/architecture/bible-v4/14_Ticketing_Commerce.md`; this is the one sanctioned
   Bible touch, and the plan-gate blesses it).
5. **Tests** (`s016_…`; **hard-fail from the start**, mirror S018): (a) a fee-cleared
   vendor credential scanned → `vendor_presence` LIVE + exactly one
   `VendorPresenceActivated`, `vendor_lock_message` NULL; (b) a **locked** vendor
   (flip `fee_cleared` false by inserting an accrual **directly** — the S018 test
   pattern) → **no** LIVE presence, exactly one `VendorPresenceBlocked`,
   `vendor_lock_message` non-NULL, **and the Person is still CHECKED_IN**; (c) a
   normal (non-vendor) ticket → no presence row, no vendor events (regression: the
   attendee path is untouched); (d) **S013-F0 throttle preserved** — the PIN throttle
   still behaves exactly as S013 shipped (a correct PIN is never gated — crypt-first
   ordering intact); (e) `vendor_presence` RLS (owner/team reads own, another company
   denied, no client write); (f) the new `RETURNS TABLE` column shape. Full
   **S004–s016 sweep green**.

**Explicitly OUT of scope (do NOT touch this session):**
- **`register_vendor_credential()`** (how a vendor credential is *issued* — wraps
  `initiate_ticket_purchase()`) → **Session D**. You may insert a `ticket_type='vendor'`
  row **directly** in a test to exercise the scan branch (same as S018 inserted
  accruals directly). Do not build the issuance RPC.
- **Writing commission ACCRUALS** — S018's trigger fires on ledger writes, but *where*
  an accrual is written (activation vs. credential issuance) is **an open design
  decision (B-vs-D), not yours to settle here.** You only *read* `fee_cleared`. If you
  find the accrual-write naturally wants to live in the scan branch, **log it as a §6
  open question** — do not absorb it. (This is why (b) flips the flag via a direct
  ledger insert in the test, not via your code.)
- **`vendor_feed()`, `vendor_status_toggle()`, the vendor console** → **Session F**.
- **`vendor_category`, `vendor_credential_fee`, terms, menus** → Sessions D / E.
- **Route B (poster-based activation), `attendance_presence`** → external, owned by
  `CONCEPT_Poster_Acquisition_Engine.md`, blocked on its DPPA question. **Route A only**
  (founder-confirmed 2026-07-01, Design §6).
- **`vendor_company.reputation`** — the inert `NUMERIC(3,2)` column (R011-F1). **Do not
  read, populate, or activate it.**
- **`discovery_feed()`** — zero-login discovery is sacred (SOUL red line 5). Vendor
  discovery is a *separate* authenticated RPC in Session F; do not bolt onto it.
- Any new dependency / stack change (ADR first — propose, don't add).

**Relevant Bible volume(s) / ADRs:** Vol 14 (Ticketing & Commerce, Ch6/7/15), Vol 10
Ch11 (AttendanceSeedRecord). **ADR-015** (append-only events — the two new events;
`vendor_presence` itself is mutable, not an event store), **ADR-022** (S011 circular-RLS
helper, reuse for presence read), **ADR-021** (check-in NO-CACHE — unchanged),
**ADR-014**. Design: `DESIGN_Vendor_Marketplace.md §1 / §2 / §5 / §7`. Known-traps to
verify: **#2** (`current_user` ≠ caller — inside the SECURITY DEFINER check_in), **#3**
(emit the presence event *before* any later raise — the block path must not raise),
**#4** (the extended `RETURNS TABLE` — qualify columns; new `vendor_lock_message` OUT
name), **#5** (forward-only).

> Scope discipline: the deliverable is the credential CHECKs + `vendor_presence` + the
> `check_in_ticket()` vendor branch + their events + tests. If you find D/E/F-shaped
> work or the accrual-write question, **log it for a future session (§6)** — do not
> absorb it. One session, one task.

---

## 3 · EXECUTION RULES (how to do the work)

- **PLAN-GATE (mandatory — security-critical scan-path change).** Before writing any
  code, state: (a) **exactly how you reproduce the current S013-hardened
  `check_in_ticket()` body** and where the vendor branch is inserted, with the
  **S013-F0 throttle placement preserved verbatim** (crypt-first ordering — a correct
  operator PIN is never gated; the throttle key stays `gathering_id`); (b) the
  `vendor_presence` schema + its RLS + why it is mutable (not append-only); (c) how the
  block path avoids trap #3 (event emitted, no raise) and how `fee_cleared` is read
  **without `FOR UPDATE`** (R018 deadlock note); (d) the DRL/CRL implication (none). 
  **Then wait for the founder's go-ahead.** Do not code before confirmation.
- **Run the gates — name each + verdict in §4a (or founder waives each by name).**
  **Mandatory: `zuka-security`** (the S013-F0 throttle must not regress; the scan path
  is a Crown Jewel — assume-breach the vendor branch). **`zuka-backend`** leads the
  build; **`zuka-tester`** proves the invariants **including a throttle-preservation
  test**; **`zuka-reviewer`** checks ADR-015/021/022 conformance; **`zuka-reality-checker`**
  confirms Route-A/Phase-1 scope (no D/E/F creep). **`zuka-legal`** — a *light* pass on
  the gate `vendor_lock_message` (it displays a debt amount + DPPA on `vendor_presence`
  by-reference) — not the full money-gate C ran, since B moves no money.
- **Research before building.** Reproduce the *real* current `check_in_ticket` body
  (`20260704100002_pin_hardening_functions.sql`) and the S011 `vendor_team` /
  `_vendor_company_ids_for_caller()` surface before mirroring — do not invent.
- **Honour the constitutional rules:** the two events are append-only (ADR-015);
  forward-only migrations; SECURITY DEFINER REVOKE hygiene stays as S013 left it; the
  scan-time `fee_cleared` read is a **single indexed boolean** — no live aggregate, no
  added check-in latency (Africa-first, ADR-021 no-cache unchanged).
- **Small, reviewable steps.** Show the `check_in_ticket` diff explicitly and call out,
  line by line, that the throttle block is byte-identical to S013.
- **Own uncertainty.** If reproducing the throttled body has any ambiguity, STOP and
  show it — a regressed door-throttle is a CRITICAL (R013-F0), not a nit.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] **Credential CHECKs updated** — `ticket_type` accepts `'vendor'`,
      `provenance_origin` accepts `'vendor_listing_fee'`; migration forward-only.
- [ ] **`vendor_presence` exists** — mutable lifecycle table (NOT append-only), FKs to
      `vendor_team`/`gathering`/`ticket`, `status` CHECK, RLS owner/team-read + no
      client write (all proven by test).
- [ ] **`check_in_ticket()` vendor branch correct** — vendor credential + `fee_cleared`
      true → `vendor_presence` LIVE + one `VendorPresenceActivated`; `fee_cleared` false
      → one `VendorPresenceBlocked` + non-NULL `vendor_lock_message` **and the Person is
      still CHECKED_IN**; non-vendor ticket unaffected. All tested, hard-fail.
- [ ] **S013-F0 throttle preserved** — a test proves the PIN throttle behaves exactly as
      S013 shipped (correct PIN never gated; crypt-first ordering intact). **No CRITICAL
      regression of the door path.**
- [ ] **`RETURNS TABLE` extended safely** — one nullable `vendor_lock_message TEXT`
      added; trap #4 (column qualification) honoured; existing 4 columns unchanged.
- [ ] **Events append-only + registered** — `VendorPresenceActivated` /
      `VendorPresenceBlocked` emitted (block path emits *before* any raise — trap #3),
      both added to the Vol 14 Ch15 registry **same-commit**.
- [ ] **Tests enforce, not narrate** — `s016` hard-fails (`RAISE EXCEPTION`) on every
      invariant above; full **S004–s016 sweep green**.
- [ ] **No out-of-scope files** — `register_vendor_credential`, `vendor_feed`,
      `discovery_feed`, `reputation`, menus/categories, the ledger writer untouched
      (git diff confirms).
- [ ] Forward-only, committed (no AI trailer). No locked-stack drift; no secrets.
- [ ] Relevant Bible volumes still accurate (Vol 14 registry updated; else discrepancy logged).

### 4a · Standing DoD — the surface guards (apply the ones this task triggers)

- [ ] **Gates ran** — name each + verdict. **Mandatory: `zuka-security`** (S013-F0
      throttle + scan-path). Plus `zuka-backend` (lead), `zuka-tester` (invariants +
      throttle-preservation), `zuka-reviewer` (ADR-015/021/022), `zuka-reality-checker`
      (Route-A scope), `zuka-legal` (light — gate message + DPPA). Or founder waives by name.
- [ ] **Tests enforce, not narrate** — hard-fail, re-runnable; chain sweep green; a
      throttle-preservation assertion present.
- [ ] **Crown-Jewel scan path intact** — `check_in_ticket` reproduced with the S013-F0
      throttle placement verbatim; a correct operator PIN is never gated (proven).
- [ ] **No latency added to check-in** (Africa-first) — the vendor branch runs only for
      `ticket_type='vendor'`; the attendee path is a single extra column select at most.
- [ ] **No raw PII in the immutable store** — the two events carry
      `vendor_team_id`/`gathering_id`/`ticket_id` by reference; no raw personal data.

Present this checklist filled in. **Do not claim done with unchecked boxes.** If
blocked, mark `BLOCKED` and say precisely what's needed.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

0. **Finalize-or-it-didn't-happen (blocking — not `DONE` until all three hold, and you
   state the commit sha in §7):** (a) **committed** forward-only, no AI trailer, with the
   Bible registry edit + migrations + test **in one atomic commit** (R018 same-commit
   requirement); (b) **recorded** — front-matter `status: DONE` + the filled §4/§4a + §7
   appended into this file; (c) **indexed** — a build-session row in `docs/sessions/_INDEX.md`.
   (S013/S016 stalled at PLANNED/uncommitted — R013-F/R016-F1. Do not repeat it.)
1. Show the completed §4 + §4a checklist.
2. Give a 4–6 line summary: the credential + `vendor_presence` + the `check_in_ticket`
   vendor branch, an explicit confirmation the **S013-F0 throttle is byte-preserved**,
   any caveat, and that **Session F** (vendor_feed + console) is now unblocked (presence
   activates for real).
3. **Ask the founder to confirm conclusion explicitly.** Wait for "confirmed"
   (or "blocked"/"more work"). Do **not** write the next-session prompt until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm)

Once the founder confirms:
1. **Finalise this session's record** — `status: DONE` (or `BLOCKED`), append the filled
   §4/§4a + §7 into this file
   (`docs/sessions/archive/S019-2026-07-05-vendor-credential-activation.md`).
2. **Append to `docs/sessions/_INDEX.md`** — one build row; tick the S019 backlog line;
   carry review debt (**R018 done; R019 will be owed for THIS session**). Log any open
   items surfaced (esp. the **accrual-write B-vs-D question** if it came up).
3. **Write the next-session prompt** from `docs/sessions/_TEMPLATE.md`. Natural next
   steps (founder picks): **Session D** (organiser vendor setup — `register_vendor_credential`,
   categories, terms; parallel-safe, and the natural home to resolve the accrual-write
   question + close **R018-F1** PSP-amount assert before any Flutterwave vendor-fee
   webhook), **Session F** (vendor_feed + console — now unblocked by B), the standing
   **dblink/pg_background concurrency harness** (R018-F2/R010-F2 — the top tooling debt),
   or the `tx_ref` payments index (R007-F2). Set `session_id`=S020,
   `parent_session`=S019, `date`=today; tight single-task scope.
4. **Refresh the pointer:** `cp` the new archive file to `docs/sessions/NEXT.md`.
   *(This session exists because that step was skipped after S018 — do not skip it.)*
5. **Commit** the session records and next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S019 — <status>
Did:        <one line — vendor credential + scan-time activation, Route A>
Changed:    <files/areas — incl. check_in_ticket (throttle preserved) + vendor_presence>
Commit:     <sha>
Next:       SESSION S020 — "<slug>"  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated · R019 owed
Watch-outs: <esp. that S013-F0 throttle stays byte-preserved; the accrual-write B/D question>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
