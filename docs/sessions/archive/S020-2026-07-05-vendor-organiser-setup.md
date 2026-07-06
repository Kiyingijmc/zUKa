---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S020"
date:          "2026-07-05"
slug:          "vendor-organiser-setup"
parent_session: "S019"
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ticketing"         # vendor credential ISSUANCE — wraps the existing
                                   # initiate_ticket_purchase() payment path
touches_money: true                # register_vendor_credential() initiates a REAL
                                   # Flutterwave PaymentIntent for the vendor's own
                                   # listing/credential fee (Route A: baked into a
                                   # vendor-tier ticket price) → PLAN-GATE REQUIRED
touches_trust_or_identity: false
drl_impact:    "none"              # organiser-facing setup entities + a wrapped
                                   # purchase flow; no intelligence/prediction
touches_dormant_capability: "none" # not an Appendix J capability; Phase-1 vendor
                                   # marketplace work, founder-confirmed 2026-07-01
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S020 · 2026-07-05 · "vendor-organiser-setup"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: written by session **S019** (vendor-credential-activation, "Vendor
> Session B" — DONE, founder-confirmed). B built the *scan-time activation
> mechanism*; **this session (Vendor Session D) builds how a vendor
> credential comes to exist in the first place**, and how much they pay for
> it.
>
> **This is a MONEY-DOMAIN session** (`touches_money: true`): §3's plan-gate
> is **mandatory**. `register_vendor_credential()` wraps the already-built
> `initiate_ticket_purchase()` → Flutterwave → `confirm_ticket_payment()`
> path (Route A: the commission is baked into a higher-priced vendor
> `gathering_tier`, per Design §4 — **no new payment integration**), but it
> is still a real money-initiating RPC and gets the same scrutiny S007/S009/
> S018 did. `zuka-legal` + `zuka-security` are **not optional**.
>
> **This session must also resolve two carried open questions before
> writing schema** (see §2's plan-gate items) — do not silently pick an
> answer; state findings and get the founder's ruling, the same discipline
> S018/S019 used for their own judgment calls.
>
> **Framework (reach-for):** **SOLVE** (constrained schema problem: category/
> fee/terms entities) for the build shape; **PACT** for the accrual-vs-prepay
> money-model reasoning below.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, red line 4 (non-aggregator money posture —
   the exact lens this session's plan-gate must satisfy), red line 8 (no
   dark patterns — vendor terms acceptance must be genuine consent, not a
   buried checkbox).
2. `CLAUDE.md` — operating contract (locked stack, routing table, WSL2
   watch-out, §5 money posture / NPS Act 2020).
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — then Vol 14
   Ch1 (Ticket Provenance), Ch11 (Payments & Checkout), Ch15 (event registry
   — you will add events here). Do not work from memory.
4. `docs/concepts/DESIGN_Vendor_Marketplace.md` — **the design of record.**
   Read **§1** (Vendor Credential — reuses the closed-system Ticket entity),
   **§4** (Commission and Money Posture, especially "Listing fee collection"
   — Route A's fee is baked into a vendor-tier `gathering_tier.price_ugx`,
   flowing through the *unchanged* `initiate_ticket_purchase()` path) and
   **§5** (`vendor_category`, `vendor_credential_fee`, `vendor_terms_template`,
   `vendor_terms_acceptance` schema shapes) and **§7 SESSION D** (this
   session's exact deliverables, confirmed independent of B/C — could have
   run in parallel, did not, and that's fine).
5. `docs/session-reviews/S018_review.md` (R018) — **R018-F1** (MED, explicitly
   addressed to Session D): `settle_commission_debt()` takes no payment
   reference or amount; before any Flutterwave webhook calls it, the webhook
   must assert the confirmed PSP amount ≥ outstanding, or the RPC needs a
   `payment_ref`/amount argument. Resolve this **only if** this session's own
   money model actually needs `settle_commission_debt()` to be called from a
   new webhook (see plan-gate item 1 below — it may turn out Route A's
   credential fee never touches `settle_commission_debt()` at all).
6. `docs/sessions/archive/S019-2026-07-05-vendor-credential-activation.md`
   — Session B's full record, including the founder's sharpened open
   question at its confirmation (§5): a blocked vendor has no re-scan path
   back to LIVE after settling — needs an explicit owner (this session, or
   Session F). See plan-gate item 2 below.
7. `docs/sessions/_INDEX.md` — S011 built `vendor_company`/`vendor_team`
   (Session A, this session's only real dependency); S018 built the
   commission ledger + `fee_cleared` derivation + `settle_commission_debt()`
   (Session C); S019 built the scan-time activation branch (Session B).
   `ticket.ticket_type='vendor'` / `provenance_origin='vendor_listing_fee'`
   and `ticket.vendor_team_id` already exist (S019) — this session is what
   makes `vendor_team_id` **real** at issuance (S019 only tested it via
   direct INSERT).

Confirm in one line that you've loaded these and state ZUKA's identity in
your own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run the standard preflight and **report a pass/fail table**: real project
repo at root (not `migmatNails/zukabible`), nine `.claude/agents/` present,
`docs/sessions/_INDEX.md` present, local Postgres reachable directly via
`psql` (WSL2 `supabase` CLI shim is broken on this machine — a non-zero exit
on an unreachable DB is a DB problem, not your code; probe first):

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c 'SELECT 1' \
  >/dev/null 2>&1 && echo "DB reachable" || echo "DB DOWN — start it before any suite/migration"
```

Then establish **task-specific ground truth**:
```bash
# vendor_category/vendor_credential_fee/vendor_terms_* must NOT yet exist:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\dt public.vendor_category public.vendor_credential_fee public.vendor_terms_template public.vendor_terms_acceptance"
# register_vendor_credential() must NOT yet exist:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\df public.register_vendor_credential"
# confirm ticket.vendor_team_id + the CHECK updates from S019 are live:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\d public.ticket" | grep -i "vendor_team_id\|ticket_type"
# confirm initiate_ticket_purchase()'s real signature before wrapping it:
grep -n "FUNCTION public.initiate_ticket_purchase" supabase/migrations/*.sql
# next free test-suite number:
ls supabase/tests/s0*.sql   # expect highest = s016 → you write s017
```
Report the preflight table + a one-paragraph ground-truth summary. Only on
all-pass (or the founder's explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Vendor Session D — organiser vendor setup: `vendor_category`,
`vendor_credential_fee` (category × trackability-tier pricing), the terms
template/acceptance pair, and `register_vendor_credential()` wrapping
`initiate_ticket_purchase()` so a vendor credential is issued through the
**existing, unchanged** payment rail.

**Why it matters / what it unblocks:** Sessions A/B/C built the *mechanism*
(company/team, activation, the debt ledger) on fixtures inserted directly by
tests. This session is what makes a real vendor credential exist outside a
test file — an organiser can define what a vendor pays and on what terms, and
a vendor can actually acquire a credential. It's the last piece before
Session F (attendee-facing `vendor_feed()` + a vendor console) has anything
real to show.

**Mandatory plan-gate items — state findings, get the founder's ruling,
before writing any schema (do not silently pick):**

1. **The accrual-vs-prepay money-model question (the standing "B-vs-D"
   open item).** Design §4 says Route A's commission is "baked into the
   vendor-ticket *price*" and flows through `initiate_ticket_purchase()` →
   `confirm_ticket_payment()` **unchanged** — i.e., the vendor pays for their
   credential upfront, exactly like an attendee ticket. But S018's
   `commission_debt_ledger` models a **separate, ongoing debt** (`accrual`/
   `settlement` entries, a running balance, `fee_cleared` as a lock) that
   Ch 3G frames as "not extending more vendor credit until settled." These
   are two different money shapes: a one-time prepaid fee vs. a recurring
   debt. Investigate and state clearly: does `register_vendor_credential()`
   ever write a `commission_debt_ledger` **accrual** at all? If Route A's fee
   is fully prepaid at purchase, is the ledger/lock mechanism actually
   Route-B-only (or a future recurring-commission feature not yet
   scheduled), and Route-A vendors simply always have `fee_cleared = true`
   unless a *different, not-yet-designed* charge (e.g., a per-gathering
   platform cut beyond the credential price) creates an accrual? Read Design
   §4 and the underlying `CONCEPT_In_Event_Vendor_Marketplace.md` Ch 3G/Ch 9
   again with this question explicit, and present your reading before coding
   anything that writes to `commission_debt_ledger`.
2. **Blocked-vendor reactivation ownership (founder-sharpened at S019's
   confirmation).** A vendor blocked at scan (S019) stays `CHECKED_IN` with
   no `vendor_presence` row and no re-scan path — Ch 3G's "instant unlock, no
   appeal queue" currently isn't true once a vendor has been blocked once.
   Decide, and state clearly: does **this session** extend
   `settle_commission_debt()` to also reactivate (create/flip LIVE) any
   blocked `vendor_presence` row for that company in the same transaction as
   the settlement, or is that explicitly **out of scope here** and handed to
   Session F as a console-driven re-activate/toggle? Either answer is fine —
   silence is not. If deferred, it must be re-logged in this session's own
   §6 with the same or sharper framing, not dropped.
3. **R018-F1 (PSP-amount assert)** — resolve this **only if** item 1's
   answer means a real Flutterwave webhook will call `settle_commission_debt()`
   as part of this session's build. If item 1 concludes Route A never
   accrues (and thus never settles via this session), state that R018-F1
   remains owed to whichever future session first wires a real settlement
   webhook, and do not fabricate a webhook here just to close it.

**Once the above are ruled on, exact scope (grounded in Design §5/§7 SESSION D):**
1. `vendor_category` — the platform checklist (Ch 3F/3H); minimum viable
   columns per Design §5 (name, active flag, ordering).
2. `vendor_credential_fee` — category × trackability-tier pricing (shape
   proposed in Design §5, not verbatim in the concept doc — verify against
   the concept doc's Ch 3H pricing table before finalizing columns).
3. `vendor_terms_template` / `vendor_terms_acceptance` (Ch 3F) — a vendor
   must accept current terms before a credential is issued; acceptance is
   itself a timestamped record (append-friendly, not necessarily
   append-only — decide and state which, and why).
4. `register_vendor_credential()` — wraps `initiate_ticket_purchase()`:
   resolves the organiser's `vendor_category`/`vendor_credential_fee` into a
   `gathering_tier` price, requires a prior `vendor_terms_acceptance`,
   creates the `ticket_type='vendor'` row with `vendor_team_id` populated
   (making S019's link real for the first time outside a test), and
   initiates the existing PaymentIntent flow. **Do not build a second
   payment code path** — if `initiate_ticket_purchase()`'s real signature
   doesn't cleanly accept everything needed, say so and propose the minimal
   extension rather than duplicating its logic.
5. Tests (`s017_…`; hard-fail from the start, mirror S018/S019): credential
   issuance end-to-end (terms acceptance required, correct price resolved,
   ticket row created with `vendor_team_id` set, real PaymentIntent
   initiated); terms-not-accepted rejection; category/fee CRUD grant hygiene
   and RLS; whatever plan-gate items 1-3 above concluded, tested explicitly.

**Explicitly OUT of scope (do NOT touch this session):**
- **`vendor_feed()`, `vendor_status_toggle()`, the vendor console** —
  Session F.
- **`menu_template`, `vendor_menu_item`** — Session E.
- **Route B (poster-based activation)** — external dependency, not
  scheduled (unchanged from B/C's scoping).
- **`vendor_company.reputation`** — still inert (R011-F1), do not touch.
- **The `check_in_ticket()` scan path itself** — S019 already extended it;
  this session only makes its inputs (`vendor_team_id`, a real credential)
  real. Do not re-touch the function body.
- Any new dependency / stack change (ADR first — propose, don't add).

**Relevant Bible volume(s) / ADRs:** Vol 14 Ch1/Ch11/Ch15. ADR-015
(append-only events — new events this session emits, e.g.
`VendorCredentialIssued`/`VendorTermsAccepted`, registered same-commit).
ADR-021 (no added scan-path latency — N/A here, this session doesn't touch
the scan path). Design: `DESIGN_Vendor_Marketplace.md §1/§4/§5/§7 SESSION D`.
Known-traps to verify: **#1** (REVOKE EXECUTE on any new SECURITY DEFINER
function), **#2** (`current_user` ≠ caller), **#3** (event-before-raise if
any domain event is emitted), **#5** (forward-only).

> Scope discipline: the deliverable is category/fee/terms entities +
> `register_vendor_credential()` + their tests + the three plan-gate rulings
> above, stated explicitly. If you find E/F-shaped work, log it for a future
> session (§6) — do not absorb it. One session, one task.

---

## 3 · EXECUTION RULES (how to do the work)

- **PLAN-GATE (mandatory — `touches_money: true`).** Before writing any code:
  present findings + a recommendation for plan-gate items 1-3 above; state
  the `register_vendor_credential()` schema and exactly how it calls
  `initiate_ticket_purchase()` (wrap vs. minimal extension); state the
  DRL/CRL implication (none). **Then wait for the founder's go-ahead.**
- **Run the money gates — not optional.** Per `CLAUDE.md` routing
  (payment-adjacent ticketing domain): **`zuka-legal`** confirms the
  vendor-fee-via-ticket-price path stays non-aggregator (Design §4's NPS
  analysis already covers the *design*; confirm the *implementation*
  matches it) and that `vendor_terms_acceptance` genuinely captures consent
  (SOUL red line 8, no dark patterns) — and, if plan-gate item 1 concludes
  an accrual IS written here, that the accrual's money-posture reasoning
  still holds. **`zuka-security`** audits grant hygiene on every new
  SECURITY DEFINER function and RLS on the four new tables.
  **`zuka-backend`** leads the build; **`zuka-tester`** proves the
  invariants; **`zuka-reviewer`** checks ADR-015 conformance + Design
  fidelity; **`zuka-reality-checker`** confirms Session-D-only scope (no
  E/F creep, no silent accrual-model invention beyond what the plan-gate
  ruled).
- **Research before building.** Verify `initiate_ticket_purchase()`'s real
  current signature and `gathering_tier` shape against the live migrations
  before wrapping either — do not invent.
- **Honour the constitutional rules:** money in integer minor-unit UGX, no
  new payment integration, forward-only migrations, SECURITY DEFINER REVOKE
  hygiene, no raw PII in any event payload.
- **Own uncertainty.** If the accrual-vs-prepay question (item 1) doesn't
  resolve cleanly from the design doc, say so plainly and propose the
  narrowest schema that doesn't foreclose either answer — do not guess
  silently on a money-model question.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] **Plan-gate items 1-3 resolved and founder-confirmed** before any code
      — the accrual-vs-prepay reading stated explicitly; blocked-vendor
      reactivation ownership decided (this session or explicitly handed to
      F); R018-F1 addressed or explicitly re-deferred with reasoning.
- [ ] **`vendor_category`/`vendor_credential_fee`/`vendor_terms_template`/
      `vendor_terms_acceptance` exist** — schema matches Design §5 (or a
      stated, reasoned deviation); RLS decided and tested.
- [ ] **`register_vendor_credential()` correct** — wraps
      `initiate_ticket_purchase()` (no duplicated payment logic); requires
      prior terms acceptance; resolves the correct fee; creates the
      `ticket_type='vendor'` row with `vendor_team_id` populated; a real
      PaymentIntent is initiated. All tested, hard-fail.
- [ ] **No new payment integration** — confirmed by diff: the existing
      Flutterwave Edge Function / `confirm_ticket_payment()` path is reused
      unchanged.
- [ ] **Tests enforce, not narrate** — `s017` hard-fails on every invariant
      above; full **S004–s017 sweep green**.
- [ ] **No out-of-scope files** — `vendor_feed`, `vendor_status_toggle`,
      `menu_template`, `check_in_ticket`, `reputation` untouched (git diff
      confirms).
- [ ] Forward-only, committed (no AI trailer). No locked-stack drift; no
      secrets.
- [ ] Relevant Bible volumes accurate (new events registered Vol 14 Ch15
      same-commit, or none if plan-gate concludes none are needed yet).

### 4a · Standing DoD — the surface guards (apply the ones this task triggers)

- [ ] **Gates ran** — name each + verdict. **Mandatory:** `zuka-legal` +
      `zuka-security`. Plus `zuka-backend`, `zuka-tester`, `zuka-reviewer`,
      `zuka-reality-checker`. Or the founder waives each by name.
- [ ] **Tests enforce, not narrate** — hard-fail, re-runnable; chain sweep
      green.
- [ ] **Privileged functions are locked** — every new SECURITY DEFINER
      function REVOKEd from PUBLIC, identity bound correctly, anon-denied
      tests shipped.
- [ ] **Money settles cleanly** — state where the vendor's fee money goes
      (Flutterwave, same as ticket revenue) and confirm the non-aggregator
      posture holds at the implementation level, not just in the design doc.
- [ ] **No raw PII in the immutable store** — any new event payload carries
      IDs by reference only.

Present this checklist filled in. **Do not claim done with unchecked boxes.**
If blocked, mark `BLOCKED` and say precisely what's needed.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

0. **Finalize-or-it-didn't-happen (blocking):** (a) committed forward-only,
   no AI trailer, atomic (schema + function + any Bible registry edit + the
   test, one commit — R018's same-commit convention); (b) recorded —
   front-matter `status: DONE` + filled §4/§4a + §7 appended into this file;
   (c) indexed — a build-session row in `docs/sessions/_INDEX.md`.
1. Show the completed §4 + §4a checklist.
2. Give a 4-6 line summary: the four new entities, `register_vendor_credential()`,
   how the three plan-gate items resolved, and confirmation that a real
   vendor credential can now be issued end-to-end.
3. **Ask the founder to confirm conclusion explicitly.** Wait for "confirmed"
   (or "blocked"/"more work"). Do **not** write the next-session prompt
   until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm)

Once confirmed: finalize this record to
`docs/sessions/archive/S020-2026-07-05-vendor-organiser-setup.md`; append a
build row + tick this backlog line + carry forward whichever of items 1-3
were deferred + any new discovered work to `docs/sessions/_INDEX.md`; write
the S021 prompt from `docs/sessions/_TEMPLATE.md` — natural candidates:
**Session E** (menu templates, parallel-safe), **Session F** (vendor_feed +
console — the natural sequel once D exists, and where blocked-vendor
reactivation lands if D deferred it), or the standing **dblink/pg_background
concurrency harness** (R018-F2/R010-F2, still owed, now blocking honest
verification of every money/lock path across four sessions);
`session_id`=S021, `parent_session`=S020, `date`=today; refresh
`docs/sessions/NEXT.md`; commit.

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S020 — <status>
Did:        <one line>
Changed:    <files/areas>
Commit:     <sha>
Next:       SESSION S021 — "<slug>"  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated · R020 owed
Watch-outs: <esp. how the accrual-vs-prepay question resolved, and who owns
            blocked-vendor reactivation>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*

---

# ═══════════ SESSION RESULTS — S020 DONE (founder-confirmed 2026-07-06) ═══════════

**Commit (code, atomic):** `442431f` — `feat(vendor): S020 organiser vendor setup + register_vendor_credential (Route A)`
(2 migrations + `s017` + Vol 14 Ch15 registry append, one commit — R018 same-commit convention).

## §4 — Definition of Done (filled)
- [x] **Plan-gate items 1–3 resolved & founder-confirmed before code** — item 1: `register_vendor_credential()` READS `vendor_company.fee_cleared` to block acquisition when locked, writes **no** `commission_debt_ledger` accrual (accrual = Phase-2 order fee; verified by absence + test [4]). item 2: blocked-vendor reactivation **deferred to Session F** (re-logged). item 3: R018-F1 (PSP-amount assert) **stays owed** to the future settlement-webhook session — D wires none.
- [x] **Four tables exist** — `vendor_category`, `vendor_credential_fee`, `vendor_terms_template`, `vendor_terms_acceptance`; schema per Design §5; RLS + explicit REVOKE, tested.
- [x] **`register_vendor_credential()` correct** — wraps `initiate_ticket_purchase()` unchanged (no duplicated payment logic), requires prior organiser-bound terms acceptance, resolves the vendor-tier price, creates `ticket_type='vendor'` + `vendor_team_id`, initiates a real PaymentIntent. Hard-fail tested.
- [x] **No new payment integration** — diff confirms the existing Flutterwave / `confirm_ticket_payment` path is reused unchanged.
- [x] **Tests enforce** — `s017`: **20 hard-fail assertions (26 `RAISE EXCEPTION`, 0 NOTICE-as-FAIL sinks)**; teeth proven (exit 3); **full S004–s017 sweep 14/14 green**; migrations apply clean from scratch.
- [x] **No out-of-scope files** — `vendor_feed`/`vendor_status_toggle`/`menu_template`/`check_in_ticket`/`reputation` untouched (git diff).
- [x] **Forward-only, committed, no AI trailer** — `442431f`.
- [x] **Bible accurate** — `VendorTermsAccepted` in Vol 14 Ch15, same commit.

## §4a — Standing DoD (filled)
- [x] **All 6 gates ran** — `zuka-legal` PASS · `zuka-security` PASS-WITH-FIXES · `zuka-reviewer` PASS · `zuka-reality-checker` SHIP · `zuka-tester` PASS (20/20; added coverage [10]–[13]) · `zuka-backend` CONCERNS. **Consent-binding MED (security-F1/backend-C1) fixed** · **version-race LOW (C3) fixed** · **TOCTOU double-issue MED (security-F2/backend-C2) DEFERRED with reason** (a partial-unique index would reject S019's committed `s016` fixture, verified `s016:143-146,203-210`; exploit bounded).
- [x] **Privileged functions locked** — 3 new SECURITY DEFINER fns REVOKE PUBLIC/anon, GRANT authenticated; anon EXECUTE denied ([12b]).
- [x] **Money settles cleanly** — vendor credential fee → Flutterwave, Zuka's own B2B charge; non-aggregator confirmed at implementation (zuka-legal). See forward-flag below.
- [x] **No raw PII in the immutable store** — `VendorTermsAccepted` payload carries IDs by reference only.

## Deferred / carried (logged in `_INDEX.md` backlog)
1. **TOCTOU double-issue DB backstop** → dblink/pg_background concurrency-harness session (must reconcile `s016`'s two-credential fixture under real concurrency tooling).
2. **Blocked-vendor reactivation** → Session F (fee-settle → flip blocked `vendor_presence` LIVE; only reachable once Phase-2 order-fee accruals exist).
3. **Crosswalk production write-path** — `register_vendor_credential()` reads `gathering_tier.vendor_category_id` but nothing populates it through the app yet (`create_vendor_tier` / extend `create_tier`). "End-to-end" today is via a **seeded** vendor tier; the organiser-designates-a-vendor-tier flow is **not wired**. Follow-on (Session F or a tier-admin session).
4. **anon-`SELECT` REVOKE** on the 4 tables — defense-in-depth (RLS already default-denies anon reads, proven [12a]); lands with its own test (would turn [12a] into a permission error).
5. **NON-AGGREGATOR POSTURE (to counsel, not a footnote):** the vendor fee is a real `ticket` row (`ticket_type='vendor'`) riding the ticket rail. Framing that must survive: *"vendor credential fees are Zuka's B2B revenue, not organiser ticket revenue, despite sharing the ticket table — any future settlement/payout MUST exclude `ticket_type='vendor'` or Zuka is routing vendor money like an aggregator."*
6. **DPPA** — `vendor_terms_acceptance` + `VendorTermsAccepted` retain `person_id`; log the append-only ↔ erasure tension in the DPPA register (standing posture).

## §7 — Hand-off
```
SESSION S020 — DONE
Did:        Vendor Session D — organiser vendor setup (4 tables + crosswalk) +
            register_vendor_credential() wrapping the existing payment rail (Route A).
Changed:    supabase/migrations/20260706100000_vendor_organiser_setup.sql,
            20260706100001_fn_vendor_organiser_setup.sql,
            supabase/tests/s017_vendor_organiser_setup.sql,
            docs/architecture/bible-v4/14_Ticketing_Commerce.md (Vol 14 Ch15)
Commit:     442431f (code) + docs-finalize commit
Next:       SESSION S021 — sequencing chosen by founder (Session E menu templates ·
            Session F vendor feed+console · dblink concurrency harness · S021-DRAFT
            vendor-order-fulfilment[gated on E]) → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated · R020 owed
Watch-outs: (1) register writes NO accrual — Route A prepaid; accrual is Phase-2.
            (2) blocked-vendor reactivation owned by Session F.
            (3) crosswalk write-path not wired — end-to-end is via a seeded tier.
            (4) counsel framing (backlog #5): settlement MUST exclude ticket_type='vendor'.
```
