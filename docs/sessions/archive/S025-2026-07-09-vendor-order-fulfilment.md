---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S025"              # PROMOTED 2026-07-09 from the resequenced draft.
                                   # Chain: S021 harness → S022 E → S023 F → S024
                                   # crosswalk [ALL DONE] → S025 THIS. Predecessors landed.
date:          "2026-07-09"
slug:          "vendor-order-fulfilment"
parent_session: "S024"             # crosswalk-write-path (DONE, commit cba53ba)
status:        "DONE"              # DRAFT → PLANNED → IN_PROGRESS → DONE | BLOCKED  (finalized 2026-07-10)
task_domain:   "ticketing"         # Phase-2 vendor ORDER fulfilment (order state
                                   # machine + fulfilment scan + forgiving fee accrual)
touches_money: true                # the COLLECTED signal drives a commission_debt_ledger
                                   # accrual (B2B software fee). Zuka stays BLIND to the
                                   # buyer→vendor money (vendor-direct MoMo). → PLAN-GATE
touches_trust_or_identity: false
drl_impact:    "none"              # order state + a fulfilment scan; no intelligence/
                                   # prediction/reputation (reviews are Phase 3, dormant)
touches_dormant_capability: "none" # Phase-2 vendor-marketplace work; §9B design of record
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S025 · 2026-07-09 · "vendor-order-fulfilment" (Vendor **Session H**, Phase 2)

> **ACTIVE prompt — promoted 2026-07-09 from the resequenced draft.** The
> founder-fixed chain is now fully landed up to here: **S021 concurrency-harness
> [DONE] → S022 Session E (menu templates) [DONE] → S023 Session F (vendor feed +
> console) [DONE] → S024 crosswalk write-path [DONE, `cba53ba`] → S025 THIS
> (order-fulfilment).** The two gates this session rested on are DISCHARGED: the
> hard **Session-E dependency** (`menu_template`/`vendor_menu_item` — nothing to
> order from otherwise) shipped in S022, and the soft **concurrency-harness**
> dependency (this is the FIRST path to WRITE a `commission_debt_ledger` accrual,
> and R018-F1's PSP-amount assert comes due here) shipped in S021 —
> `supabase/tests/s018_concurrency/` is available; **reuse it to prove the accrual
> under contention** (project memory). Re-verify both at PREFLIGHT before relying.
>
> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: written from the **2026-07-06 Settlement-brain-dump triage** (decision
> record: `docs/superpowers/specs/2026-07-06-settlement-triage-phase2-fulfilment-design.md`),
> which absorbed the pasted "Settlement Capability" proposal into
> `CONCEPT_In_Event_Vendor_Marketplace.md` **§9B** as the *payment-blind order
> fulfilment* mechanic. This session builds that backend (schema + RPCs + the
> fulfilment scan capability + tests). The Flutter UI is a separate F-series build.
>
> **This is a MONEY-DOMAIN session** (`touches_money: true`): §3's plan-gate is
> **mandatory** — even though Zuka never touches the buyer→vendor money. The money
> angle is the *B2B fee accrual* the `COLLECTED` signal drives into S018's
> `commission_debt_ledger`, and the standing NPS-Act posture that Zuka stays a
> software/discovery platform, not an aggregator. `zuka-legal` + `zuka-security`
> are **not optional** (same scrutiny as S007/S018/S020).
>
> **Framework (reach-for):** **SOLVE** (constrained schema problem: the append-only
> order state machine + fulfilment capability) for the build shape; **PACT** for the
> money-blindness / fee-base reasoning below.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala, Uganda;
solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, **red line 4 (non-aggregator money posture — THE
   lens here: Zuka is BLIND to the vendor-direct money; there is NO `PAID` state)**,
   red line 8 (no dark patterns), red line 1 (trust never a number — reviews are
   Phase 3, do not touch).
2. `CLAUDE.md` — operating contract (locked stack, routing table, WSL2 watch-out,
   §5 money posture / NPS Act 2020, ADR-015 append-only).
3. `docs/superpowers/specs/2026-07-06-settlement-triage-phase2-fulfilment-design.md`
   — **the design of record for this session.** Read all of §3 (the mechanism):
   money posture (§3.1), entities (§3.2), the state machine (§3.3), the
   vendor-scans-buyer confirmation (§3.4), offline split (§3.5), fee base &
   anti-gaming (§3.6), reuse map (§3.7). §5 lists the open questions this session's
   plan-gate must rule on.
4. `docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md` — **§9B** (the same design,
   in the concept), **Ch 9** (money — Zuka never sits in the buyer→vendor flow, even
   via a split; the forgiving tiered fee is a success-based B2B software charge),
   **Ch 3H** (the trackability spectrum — the anti-gaming answer; a vendor pushing
   sales off-app is classified untrackable and pays the per-category surcharge),
   **Ch 8** (phase boundaries — you are building Phase 2, not Phase 3), **Ch 3G**
   (the in-flight-order rule + commission lock).
5. `docs/concepts/CONCEPT_Scanner_Pro_Capability_Model.md` — the capability model
   the new `FULFILMENT` capability extends (Entry/Vendor/Security → +Fulfilment).
6. `docs/concepts/CONCEPT_Smart_Bucket_Reconciliation.md` — the order token lives in
   the buyer's Smart Bucket alongside their entry ticket; do not build a new store.
7. `docs/session-reviews/RS018.md` (R018) — **R018-F1** (the PSP-amount assert
   for `settle_commission_debt()`) resurfaces here in a *sharpened* form: because
   Zuka is blind to the money, the fee accrual keys off the **in-app listed order
   value**, not any confirmed PSP amount — state clearly how `COLLECTED` writes an
   accrual and why keying off listed value (a software charge on tracked volume)
   keeps the non-aggregator argument intact.
8. `docs/sessions/_INDEX.md` — confirm the spine this reuses: S002 (domain_events),
   S011 (vendor_company/team), S012/S013 (offline scanner manifest + `offline_scan_log`
   + rotating QR), S018 (commission ledger + `settle_commission_debt()`), S019
   (scan-time activation branch of `check_in_ticket`), and **Session E** (menu
   entities — the hard dependency).

Confirm in one line that you've loaded these and state ZUKA's identity + the single
sharpest constraint of this session (Zuka is blind to the money; no `PAID` state)
in your own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Standard preflight + report a pass/fail table: real project repo at root (not
`migmatNails/zukabible`), nine `.claude/agents/` present, `docs/sessions/_INDEX.md`
present, local Postgres reachable directly via `psql` (WSL2 `supabase` CLI shim is
broken on this machine — probe first):

```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c 'SELECT 1' \
  >/dev/null 2>&1 && echo "DB reachable" || echo "DB DOWN — start it before any suite/migration"
```

**Task-specific ground truth — the E-dependency is a HARD GATE:**
```bash
# HARD DEPENDENCY: menu entities (Session E) MUST exist — nothing to order from otherwise:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\dt public.menu_template public.vendor_menu_item"
#   → if these do NOT exist, STOP. This session is BLOCKED. Session E runs first.
# vendor_order + its event-projection must NOT yet exist:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\dt public.vendor_order"
# the FULFILMENT scanner capability must NOT yet exist:
grep -rn "FULFILMENT" supabase/migrations/*.sql
# confirm the reuse surfaces are live:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\df public.settle_commission_debt public.check_in_ticket"
grep -n "offline_scan_log\|FUNCTION public.download_scanner_manifest" supabase/migrations/*.sql
# next free test-suite number:
ls supabase/tests/s0*.sql
```
Report the preflight table + a one-paragraph ground-truth summary. **If menu
entities are absent, mark BLOCKED and stop** — do not stub them. Only on all-pass
(or the founder's explicit waiver of a specific line) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Phase-2 Vendor Order Fulfilment (backend) — an event-sourced
`vendor_order` state machine (`PLACED → PREPARING → READY → COLLECTED`,
+ `REJECTED/CANCELLED/EXPIRED`), a new Scanner Pro `FULFILMENT` capability by which
a vendor scans the buyer's order QR to confirm handover, and a forgiving,
decoupled fee accrual driven by the `COLLECTED` signal.

**Why it matters / what it unblocks:** this is the "last meter" of vendor commerce —
the moment a buyer actually gets what they ordered — and the single on-platform
signal Zuka can trust while blind to the money. It gives Session F's console/feed a
real order lifecycle to render, and it turns the S018 ledger's fee accrual from a
credential-only mechanic into a per-order one.

**Mandatory plan-gate items — state findings, get the founder's ruling, before
writing any schema (do not silently pick):**

1. **Money-blindness posture + fee base (the core NPS-Act call).** Confirm the
   design's stance holds at the implementation level: the buyer pays the vendor's
   own MoMo **directly**, Zuka never initiates or splits that payment, and the
   `vendor_order` has **no `PAID` state**. The forgiving fee accrues on the
   **in-app listed order value** (Σ menu items × listed price), not on any real or
   confirmed amount. State exactly *when* an accrual is written (on `COLLECTED`
   only?) and confirm with `zuka-legal` that a software charge on tracked-volume,
   collected via the S018 lock, is not an aggregator posture. This is the sharpened
   R018-F1 — resolve it here for the order path.
2. **State-machine policy edges.** Rule on: (a) the `EXPIRED` window — how long a
   `READY` order waits uncollected before it lapses (and whether lapse is `pg_cron`
   like S009's expiry sweep, or lazy-on-read); (b) whether the buyer may `CANCEL`
   once the order is `PREPARING` (design recommends **no** — cancel only while
   `PLACED`); (c) whether an `EXPIRED`/`REJECTED` order accrues any fee (design: no
   — only `COLLECTED`).
3. **Fee/confirmation decoupling (hold the line).** Confirm the hybrid decision:
   the fulfilment scan exists for correctness/fraud/the Phase-3 review anchor, and
   the fee must **not** be architected to hang on a perfect per-order scan. State
   how a lost/never-scanned collection is handled (the order can lapse to `EXPIRED`
   without punishing the vendor; the fee simply doesn't accrue for it).

**Once ruled on, exact scope (grounded in the design record §3 / §9B):**
1. `vendor_order` — **event-sourced per ADR-015**: transitions append to
   `domain_events` (register `VendorOrderPlaced/Preparing/Ready/Collected/
   Rejected/Cancelled/Expired` in Vol 14 Ch15 same-commit); the `vendor_order` row
   is a **projection**, never an in-place mutation of prior state. Money in integer
   minor-unit UGX. Line items reference Session E's `vendor_menu_item`.
2. The **transition RPCs** — vendor-side (`accept`/start→`PREPARING`,
   →`READY`, `reject`), buyer-side (`place`, `cancel` while `PLACED`), and the
   fulfilment confirmation. Each enforces the legal transitions and the plan-gate
   policy edges; each SECURITY DEFINER function REVOKEd from PUBLIC (trap #1),
   caller identity via `auth.uid()` not `current_user` (trap #2), event-before-raise
   (trap #3), forward-only (trap #5).
3. The **`FULFILMENT` scanner capability** — vendor scans the buyer's order QR →
   `READY → COLLECTED`. **Reuse the Scanner Pro / S012-S013 spine**: the offline
   manifest, rotating/signed QR, and `offline_scan_log`; the collection scan **must
   verify + record offline** and sync the `COLLECTED` event when signal returns. Do
   NOT build a second scanner or a new offline log. Bound to the vendor + gathering
   session scope (contextual blindness, like the entry scan).
4. The **fee accrual** — on `COLLECTED`, write a `commission_debt_ledger` accrual of
   the forgiving-tier amount on the listed order value (Tier-0 free per Ch 9),
   collected via the existing `settle_commission_debt()` / activation-lock path. No
   new payment integration; Zuka moves no buyer→vendor money.
5. Tests (`s0NN_…`; hard-fail from the start, mirror S018/S019/S020): the full
   lifecycle happy path; every illegal transition rejected; `CANCELLED`-while-
   `PREPARING` rejected (per plan-gate 2b); offline `COLLECTED` verified + synced;
   accrual written on `COLLECTED` only and NOT on `EXPIRED`/`REJECTED`; grant
   hygiene + RLS on `vendor_order`; the "no `PAID` state" invariant asserted.

**Explicitly OUT of scope (do NOT touch this session):**
- **Reviews / returns / ratings** — Phase 3, dormant (SOUL red line 1). The
  `COLLECTED` event is merely the *anchor* they'll later hang on; build no review.
- **Queue-length / prep-time estimates** — Phase 3.
- **Table/seat delivery** — its own future concept; fulfilment is collect-at-stall.
- **The Flutter UI (attendee ordering screen, vendor console)** — Session F-series.
- **`menu_template` / `vendor_menu_item`** — Session E owns these; you only reference.
- **Any ZUKA-mediated money movement, wallet, or Flutterwave split for orders** —
  forbidden (NPS Act). If you find yourself initiating a buyer payment, STOP.
- **`vendor_company.reputation`** — inert (R011-F1), do not touch.
- Any new dependency / stack change (ADR first — propose, don't add).

**Relevant Bible volume(s) / ADRs:** Vol 14 Ch11 (Payments — the vendor-direct
posture), Ch15 (event registry — the new order events). **ADR-015** (append-only —
the order is event-sourced; the row is a projection). **ADR-021** (no added
scan-path latency — the fulfilment scan is a new capability; keep it within the
existing manifest/offline budget). Design of record: the 2026-07-06 spec + §9B.
Known-traps to verify: **#1** (REVOKE EXECUTE), **#2** (`current_user` ≠ caller),
**#3** (event-before-raise), **#5** (forward-only).

> Scope discipline: the deliverable is the `vendor_order` state machine + transition
> RPCs + the `FULFILMENT` capability + the `COLLECTED`-driven accrual + tests + the
> three plan-gate rulings. If you find E/F-shaped or Phase-3 work, log it (§6) — do
> not absorb it. One session, one task.

---

## 3 · EXECUTION RULES (how to do the work)

- **PLAN-GATE (mandatory — `touches_money: true`).** Before any code: present
  findings + a recommendation for plan-gate items 1-3; state the `vendor_order`
  schema, the transition RPC set + exactly how `COLLECTED` reuses the S012-S013
  offline scan spine, and how the accrual calls into S018 (wrap, don't duplicate);
  state the DRL/CRL implication (none). **Then wait for the founder's go-ahead.**
- **Run the money gates — not optional.** Per `CLAUDE.md` routing:
  **`zuka-legal`** confirms the vendor-direct / no-`PAID`-state / listed-value-fee
  posture is non-aggregator at the *implementation* level (not just the design) and
  that DPPA-2019 obligations on `vendor_order` personal+transactional data are met
  (reconcile with `CONCEPT_EventStore_PII_Erasure.md` — IDs by reference in event
  payloads). **`zuka-security`** audits grant hygiene on every new SECURITY DEFINER
  function, RLS on `vendor_order`, and the offline-scan trust boundary (a forged
  order QR must not confirm a foreign order — mirror the R012 N1 gathering-binding
  lesson). **`zuka-backend`** leads the build; **`zuka-tester`** proves the
  invariants (incl. offline sync + accrual-only-on-COLLECTED); **`zuka-reviewer`**
  checks ADR-015 conformance (projection, not mutation) + design fidelity;
  **`zuka-reality-checker`** confirms Phase-2-only scope (no Phase-3 reviews, no
  E/F creep, no money-movement invention).
- **Research before building.** Verify Session E's `vendor_menu_item` shape,
  `settle_commission_debt()`'s real signature, and the S013 offline-scan/manifest
  contract against live migrations before wiring — do not invent.
- **Honour the constitutional rules:** money integer minor-unit UGX; append-only
  events (projection row, event-before-raise); **no `PAID` state, ever**; reuse the
  S013 offline spine (no second scanner/log); SECURITY DEFINER REVOKE hygiene; no
  raw PII in any event payload.
- **Own uncertainty.** If the accrual/decoupling reasoning (items 1/3) doesn't
  resolve cleanly, say so and propose the narrowest schema that keeps the fee
  independent of a perfect scan — do not silently couple revenue to confirmation.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] **Plan-gate items 1-3 resolved and founder-confirmed** before any code —
      money-blindness/fee-base stated; `EXPIRED` window + cancel-from-`PREPARING`
      + no-fee-on-lapse decided; fee/confirmation decoupling held explicitly.
- [ ] **`vendor_order` is event-sourced** — transitions append to `domain_events`;
      the row is a projection (a test proves no illegal in-place state jump); new
      events registered Vol 14 Ch15 same-commit.
- [ ] **No `PAID` state** — asserted by test; no code path initiates or splits a
      buyer payment (git diff confirms; no Flutterwave order call).
- [ ] **`FULFILMENT` capability correct** — vendor scans buyer's order QR →
      `COLLECTED`; **works offline** (verify + record via the S013 spine, syncs
      later); bound to vendor+gathering scope; a forged/foreign order QR is rejected.
- [ ] **Fee accrues on `COLLECTED` only** — forgiving-tier amount on listed order
      value into `commission_debt_ledger`; NOT on `EXPIRED`/`REJECTED`/`CANCELLED`;
      reuses `settle_commission_debt()` path, no new payment integration. Tested.
- [ ] **Tests enforce, not narrate** — `s0NN` hard-fails on every invariant above;
      full **S004–s0NN sweep green**.
- [ ] **No out-of-scope files** — menus, Flutter UI, reviews, `check_in_ticket`
      body, `reputation` untouched (git diff confirms).
- [ ] Forward-only, committed atomically (schema + RPCs + event registry + test, one
      commit; no AI trailer). No locked-stack drift; no secrets.

### 4a · Standing DoD — the surface guards (apply the ones this task triggers)

- [ ] **Gates ran** — name each + verdict. **Mandatory:** `zuka-legal` +
      `zuka-security`. Plus `zuka-backend`, `zuka-tester`, `zuka-reviewer`,
      `zuka-reality-checker`. Or the founder waives each by name.
- [ ] **Tests enforce, not narrate** — hard-fail, re-runnable; chain sweep green.
- [ ] **Privileged functions are locked** — every new SECURITY DEFINER function
      REVOKEd from PUBLIC, identity bound via `auth.uid()`, anon-denied tests shipped.
- [ ] **Money settles cleanly** — state that Zuka moves NO buyer→vendor money; the
      only money surface is the B2B fee accrual, and the non-aggregator posture holds
      at the implementation level.
- [ ] **No raw PII in the immutable store** — order event payloads carry IDs by
      reference only.
- [ ] **Offline path proven** — the collection scan verifies + records offline and
      syncs the `COLLECTED` event; a foreign-order forge is rejected (R012 lesson).

Present this checklist filled in. **Do not claim done with unchecked boxes.** If
blocked (esp. the E-dependency), mark `BLOCKED` and say precisely what's needed.

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

0. **Finalize-or-it-didn't-happen (blocking):** (a) committed forward-only, no AI
   trailer, atomic (schema + RPCs + Bible registry edit + test, one commit); (b)
   recorded — front-matter `status: DONE` + filled §4/§4a + a §7 hand-off appended;
   (c) indexed — a build-session row in `docs/sessions/_INDEX.md`.
1. Show the completed §4 + §4a checklist.
2. Give a 4-6 line summary: the `vendor_order` machine, the `FULFILMENT` capability,
   how the three plan-gate items resolved, and confirmation that a real order can go
   `PLACED → … → COLLECTED` offline with a clean, decoupled fee accrual.
3. **Ask the founder to confirm conclusion explicitly.** Wait for "confirmed" (or
   "blocked"/"more work"). Do **not** write the next-session prompt until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm)

Once confirmed: finalize this record to
`docs/sessions/archive/S025-2026-07-09-vendor-order-fulfilment.md`; append a build
row + carry forward any deferred items to `docs/sessions/_INDEX.md`; write the S026
prompt from `docs/sessions/_TEMPLATE.md`. The founder-fixed vendor chain (S021→S025)
ENDS with this session — S026 is a genuinely open choice; natural candidates: a
**Flutter F-series** vendor build (attendee ordering screen / vendor console — now
that a real order lifecycle exists to render, and where the Phase-3 review anchor
will eventually attach), the **Scanner-Pro enforcement-boundary** S-track candidate
(`authorized_kinds` session scope, `_INDEX` backlog), or a **vendor rate-authoring**
session (the in-app `vendor_credential_fee` write S024 logged) — **ask the founder
which priority; do not assume.** `session_id`=S026, `parent_session`=S025,
`date`=today; refresh `docs/sessions/NEXT.md`; commit.

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S025 — <status>
Did:        <one line>
Changed:    <files/areas>
Commit:     <sha>
Next:       SESSION S026 — "<slug>"  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated · RS025 owed
Watch-outs: <esp. how the money-blindness/fee-base ruled, the EXPIRED window, and
            that the fee stayed decoupled from the scan>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*

---
---

# ✅ FINALIZED — S025 DONE (2026-07-10)

## §4 / §4a — Definition of Done (all met)
- Plan-gate items 1–3 resolved + founder-confirmed before any code (fee inert at launch T=∞/R=0;
  EXPIRED 4h `pg_cron` sweep; cancel only while PLACED; no fee on lapse; fee/confirmation decoupled).
- `vendor_order` event-sourced (7 `VendorOrder*` events, Vol 14 Ch15 same-commit); row is a
  projection written only by SECURITY DEFINER RPCs; illegal state jumps rejected.
- **No `PAID` state** (status CHECK omits it; tested). Fee accrues on `COLLECTED` only, off the in-app
  **listed** value, as a direct `commission_debt_ledger` `'accrual'` INSERT (NOT `settle_commission_debt`).
- FULFILMENT scan (`collect_vendor_order`) online + team/gathering-bound (R012-N1); forged QR rejected.
  Offline manifest **waived/re-scoped** to the next session; only the online scan + `p_scanned_at`
  verify-shape shipped.
- Required additions G1 (no PII in payloads), G2 (order token = Smart-Bucket reference, no new store),
  G3 (`listed_value = Σ` server-computed), G4 (offline-COLLECTED-supersedes-EXPIRED), G5 (raise-safety) —
  all landed and tested.
- Tests: `s023` 17 assertion groups hard-fail, teeth exit 3; full **s004–s023 sweep 20/20**;
  concurrency **8/8** (incl. new `s018_08`). Grant hygiene verified by effective ACL.

## Gates (all ran)
- `zuka-backend` = build. `zuka-tester` = discharged inline (suites authored + proven).
- `zuka-legal` PASS (NPS-Act non-aggregator posture holds at implementation level) + CONCERNS→**B-1 fixed**
  (reject-reason constrained to a code allowlist — no free-text PII into the immutable store).
- `zuka-security` PASS-WITH-FIXES (0 Crit/0 High) → **SEC-MED fixed** (`collect` rejects `scanned_at < ready_at`).
- `zuka-reviewer` CONCERNS → **REV-1 resolved** (projection-rebuild fold contract documented: fold by
  `recorded_at`, not backdated `occurred_at`; `superseded_expiry` marker).
- `zuka-reality-checker` SHIP (Phase-2 only; offline held; fee inert; three sacred proofs untouched).

## Carries → RS025 (non-blocking)
- **HIGH — gates FUTURE fee activation only (not this inert build):** qualified-counsel review of the
  %-of-listed-value fee characterization + EFRIS/VAT before `rate_bps` is ever set > 0.
- Offline session (next link): must feed `collect_vendor_order` via a **signed, window-bounded
  attestation**, not a bare `p_scanned_at` arg; reuse `offline_scan_log` + ADR-023 QR; entry-scan
  byte-untouched (ADR-021); no `authorized_kinds` dependency.
- REV-1 standing constraint: any future projection-rebuild MUST fold `VendorOrder` by `recorded_at`
  (or emit a compensating reversal on supersede).
- SEC-LOW: confirm Cloudflare edge per-Person velocity on `/place` before a live gathering (optional
  in-DB per-(buyer,team) open-PLACED cap).
- Advisories: the two 4h TTL values (`collect` `c_ttl` + `expire_vendor_orders` default 240) must stay
  in sync (cross-ref comment added); tier-boundary undercount under concurrent collects (inert at launch,
  benign rounding); reality-checker keep-note — the tiering `SUM` is dead code until a rate is seeded
  (defensible keep; could defer to the vendor-rate-authoring session).
- Launch-checklist: `vendor_order_fee_policy` ships inert; seed real numbers only after counsel.
- Naming: suite is `s023_*` (next-free-number) while the session is S025 (repo convention).
- `run_all.sh`: the `s018_08` registration line is a working-tree edit **not** included in this commit
  (F003's `s018_07` line is entangled in the same file); a follow-up / F003 finalize commits `run_all.sh`.

## §7 · HAND-OFF SUMMARY
```
SESSION S025 — DONE
Did:        Phase-2 vendor order fulfilment — event-sourced vendor_order state machine
            (PLACED→PREPARING→READY→COLLECTED + REJECTED/CANCELLED/EXPIRED), the online
            FULFILMENT scan (collect_vendor_order), and a forgiving COLLECTED-driven fee
            accrual shipped INERT. ZUKA blind to buyer→vendor money; no PAID state.
Changed:    supabase/migrations/20260710100000_vendor_order.sql
            supabase/migrations/20260710100001_fn_vendor_order.sql
            supabase/migrations/20260710100002_schedule_expire_vendor_orders_cron.sql
            docs/architecture/bible-v4/14_Ticketing_Commerce.md (Ch15 +7 VendorOrder* events)
            supabase/tests/s023_vendor_order_fulfilment.sql (17 groups, teeth exit 3)
            supabase/tests/s018_concurrency/s018_08_vendor_order_accrual_race.sh (+ run_all.sh line, uncommitted)
Next:       SESSION S026 — founder to pick priority (offline fulfilment manifest / Flutter vendor UI /
            Scanner-Pro authorized_kinds / vendor rate-authoring). NEXT.md refreshed on that pick.
Audit:      docs/sessions/_INDEX.md updated · RS025 owed
Watch-outs: accrual off LISTED value, direct commission_debt_ledger 'accrual' INSERT (NOT
            settle_commission_debt), INERT at launch; EXPIRED = 4h pg_cron sweep; offline-COLLECTED-
            supersedes-EXPIRED via p_scanned_at ∈ (ready_at, ready_at+4h]; fee stayed DECOUPLED from
            the scan (unscanned → EXPIRED, no fee, no penalty). OFFLINE manifest DEFERRED to next session.
```
