---
session_id:    "S030"
date:          "2026-07-13"            # authored; run when the founder promotes it
slug:          "settlement-webhook-expired-recovery"
parent_session: "RS029"                # F1 (R009-F2 half-2) — the deferred money build;
                                       # also discharges R018-F1 (RS018) and the
                                       # vendor-table REVOKE-retrofit hygiene carry
status:        "DONE"                  # ran 2026-07-13 — record of truth:
                                       # archive/S030-2026-07-13-settlement-
                                       # webhook-expired-recovery.md (+_INDEX);
                                       # next prompt is founder-directed
task_domain:   "payment_rails"         # routing: careful + freeze payments surface ·
                                       # zuka-security + zuka-legal LEAD (not just gate)
touches_money: true
touches_trust_or_identity: false
drl_impact:    "none"                  # MVP payment path; no new intelligence
touches_dormant_capability: "none"
model_intent:  "opus-4.8"              # money-path state machine + concurrency
                                       # (fable-bible 06 §1: complex build, security-
                                       # sensitive surface)
next_prompt_mode: "founder-directed"
---

# ZUKA — Session S030 · settlement webhook: EXPIRED recovery + PSP-amount assert

> Paste into a fresh session. One session, one task.
> **§0:** Load `docs/sessions/_CONTEXT_CAPSULE.md`. Then
> `docs/fable-bible/03_API_CONSTITUTION.md` (laws 1–3, 6, 7 bind) and the
> RS018 R018-F1 finding (`docs/session-reviews/RS018.md` §R018-F1) — this
> session finally pays that MED forward-guard.
> **WORKTREE (mandatory, _TEMPLATE §1a):** `git worktree add
> .claude/worktrees/S030 -b session/S030`; ff-only merge back at the gate.
> **MONEY GATES (CLAUDE.md §6 + payment_rails routing):** `zuka-security` and
> `zuka-legal` review the PLAN before code and the DIFF before merge — both,
> mandatory, no waiver. NPS-Act lens: nothing here may move ZUKA toward
> aggregator posture; recovery re-issues a ticket or routes to refund/failure —
> it never touches vendor-direct order money.

## 1 · PREFLIGHT
- Worktree entered; DB reachable (capsule env; warm-up `SELECT 1` — cold psql
  hangs ~2 min on this box, warm first).
- Ground truth (read, don't recall):
  - `20260630180002_fn_confirm_ticket_payment.sql` — the `:97` guard: any
    status other than PAYMENT_PENDING (except the ISSUED/FAILED idempotent
    return at `:92`) hard-RAISEs. **This is the gap:** a verified-successful
    webhook for a ticket already swept `EXPIRED` errors forever; the paid
    ticket is lost. Note the in-function MISMATCH posture (`:106-113`) — the
    house pattern for "flag, don't auto-transition" (ADR-014).
  - `20260702100000_fn_expire_pending_tickets.sql` — what the sweep does to
    the row and to capacity when it expires (recovery must exactly invert it).
  - `20260711110000_schedule_expire_pending_tickets_ttl_90.sql` — TTL is
    already 90 min (R009-F2 half-1, DONE). This session is **half-2 only**.
  - `20260705100001_fn_commission_debt_ledger.sql:157-216` —
    `settle_commission_debt()` clears debt on being called, asserting no PSP
    amount (R018-F1). The webhook caller must assert confirmed amount ≥
    outstanding (or the function gains the assert — decide at plan-gate).
- Suite numbering: re-derive at runtime (`ls supabase/tests/s0*.sql`) — next
  free was `s027` at authoring (tests/README provenance table is the
  authority; suite headers self-mislabel).
- Concurrency harness: reuse `supabase/tests/s018_concurrency/` (two-psql,
  deterministic barrier — S021 pattern).

## 2 · THE ONE TASK — the paid-ticket-lost class, closed honestly

**Plan-gate first (money session: state findings + recommendation per item,
then WAIT for the founder's ruling — these are genuine design decisions):**
1. **Resurrection semantics.** Webhook `successful` arrives for an EXPIRED
   ticket: re-reserve capacity under the same tier-row `FOR UPDATE` the rest
   of the engine uses. If the tier still has room → resurrect to ISSUED. If
   the tier is now full → **never silently drop a paid ticket**: route to the
   failure/refund path. Recommend: mark a distinct terminal/queue state and
   emit an event that flags it for HUMAN refund action (ADR-014: systems
   flag, people act; a wallet/auto-refund is frozen per NPS posture) —
   confirm with `zuka-legal`.
2. **Event grammar.** New event type (e.g. `TicketResurrected` /
   `PaidTicketRefundQueued`) vs existing types with provenance payload —
   check Vol 14 Ch 15's existing grammar, register same-commit (ADR-015).
3. **R018-F1 placement.** PSP-amount assert in the webhook caller vs inside
   `settle_commission_debt()` itself. RS018 allows either; inside the
   function is tamper-proof against future callers — recommend that, as a
   forward-only replacement migration.
4. **Vendor-table REVOKE-retrofit hygiene** (RS029 queued settlement item):
   enumerate the vendor-side tables/functions that predate the current
   REVOKE discipline; propose the minimal retrofit migration. Small,
   mechanical — confirm scope so it doesn't creep.

**Once ruled, exact scope:**
1. **EXPIRED-recovery branch in `confirm_ticket_payment`** (forward-only
   replacement migration): on `p_status='successful'` + `v_status='EXPIRED'`,
   re-check capacity under the tier `FOR UPDATE`; room → ISSUED (+ event,
   LAST write, no RAISE after — trap 3); full → the ruled refund-queue state
   (+ flag event). `p_status='failed'` + EXPIRED stays idempotent-terminal.
   All other statuses keep the `:97` RAISE byte-for-byte.
2. **R018-F1 assert** per ruling — settle path refuses to clear debt without
   proof the confirmed PSP amount covers the outstanding.
3. **Vendor REVOKE-retrofit migration** per ruled scope.
4. **Tests — next-free suite, hard-fail:** EXPIRED+successful with room →
   ISSUED, capacity conserved (exactly one slot re-taken) · EXPIRED+successful
   tier-full → refund-queue state + flag event, NEVER a silent drop ·
   EXPIRED+failed → terminal, no event storm · idempotent replay of the
   recovery webhook · settle with amount < outstanding → REJECTED (teeth:
   old function would have cleared it) · REVOKE retrofit ACL-verified via
   `has_function_privilege`. **Concurrency:** recovery vs a live claim/intent
   racing for the LAST slot → exactly one wins, loser routed correctly
   (harness; teeth via lock strip). Full SQL sweep + concurrency green.

**OUT of scope:** any auto-refund execution (human queue only — ADR-014 +
frozen wallet) · Flutterwave refund API integration · client/Flutter surface ·
webhook transport/Edge Function changes (the SQL contract only, unless the
plan-gate finds the webhook caller must pass the PSP amount through — then the
minimal Edge Function diff is in, with `zuka-security` on it) · any
generalization of resurrection beyond the ticket path.

## 3 · EXECUTION RULES
Worktree + explicit-path staging. `zuka-backend` builds; `zuka-security` +
`zuka-legal` lead the gates (plan AND diff); `zuka-tester` (teeth + the
last-slot race); `zuka-reviewer` (ADR-015 registry same-commit, forward-only,
no drift); `zuka-reality-checker` (no refund-automation creep). Capsule traps
1–5, 7 all fire on this scope — sweep them in the DoD. Money invariant: no
funds move in this session; recovery re-issues or flags — it never pays out.

## 4 · DoD
- [ ] Plan-gate ruled (resurrection · event grammar · R018-F1 placement ·
      retrofit scope) + founder-confirmed BEFORE code
- [ ] EXPIRED-recovery live; `:97` behavior for all other statuses byte-same;
      event registered same-commit; ACL unchanged and verified
- [ ] R018-F1 assert live with teeth (under-payment cannot clear debt)
- [ ] REVOKE retrofit applied + ACL-verified
- [ ] New suite green with teeth + last-slot concurrency proof + full sweep
      green (SQL + concurrency)
- [ ] `zuka-security` + `zuka-legal` sign-offs recorded in-session
- [ ] Worktree merged ff-only; explicit-path commits; no AI trailer;
      finalized (DONE + archive/S030-*.md + _INDEX row in ONE commit — RS028
      hardening: archive and index travel together)

## 5 · CLOSE
Fill DoD → 4-line summary (the recovery semantics, the race proof, what debt
this pays: RS029-F1 = R009-F2 half-2 closed, R018-F1 closed, retrofit done) →
founder confirms DONE → **stop** (founder-directed next). Hand-off per
template §7 incl. `context: <model> · <~% window> · escalations: <n>`.
