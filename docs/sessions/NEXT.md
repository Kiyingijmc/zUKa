---
session_id:    "S031"
date:          "2026-07-13"            # authored; run when the founder promotes it
slug:          "settlement-recovery-gathering-terminal-guard"
parent_session: "RS030"                # RS030-F1 (MED) — the one finding of the S030
                                       # review; founder-confirmed scheduling 2026-07-13
status:        "PLANNED"
task_domain:   "payment_rails"         # routing: careful + freeze payments surface ·
                                       # zuka-security + zuka-legal LEAD (not just gate)
touches_money: true
touches_trust_or_identity: false
drl_impact:    "none"                  # MVP payment path; no new intelligence
touches_dormant_capability: "none"     # the CANCELLED-refund machinery (Vol 14 Rule 3)
                                       # stays dormant — this guard only ROUTES to the
                                       # existing human queue, it builds no refund flow
model_intent:  "opus-4.8"              # money-path touch; byte-minimal but gated
next_prompt_mode: "founder-directed"
---

# ZUKA — Session S031 · recovery guard: no resurrection into a dead Gathering

> Paste into a fresh session. One session, one task — **the smallest money
> session in the chain; keep it that way.**
> **§0:** Load `docs/sessions/_CONTEXT_CAPSULE.md`. Then
> `docs/session-reviews/RS030.md` §RS030-F1 — this session closes that MED
> finding, and the finding text IS the design intent.
> **WORKTREE (mandatory, _TEMPLATE §1a):** `git worktree add
> .claude/worktrees/S031 -b session/S031`; ff-only merge back at the gate.
> **MONEY GATES (CLAUDE.md §6 + payment_rails routing):** `zuka-security` and
> `zuka-legal` review the PLAN before code and the DIFF before merge — both,
> mandatory, no waiver (S030 set the standard: gates on plan AND diff). Scope
> is one branch in one function; the gates should be fast — run them anyway.

## 1 · PREFLIGHT
- Worktree entered; DB reachable (capsule env; warm-up `SELECT 1` first —
  cold psql hangs ~2 min on this box).
- Ground truth (read, don't recall):
  - `20260713100001_fn_confirm_ticket_payment_expired_recovery.sql:212-316` —
    the recovery branch this session edits. **The gap (RS030-F1):** it checks
    tier capacity but never reads `gathering.status` — a verified-successful
    late webhook resurrects a ticket to ISSUED even when the Gathering is
    ENDED/CLOSED/CANCELLED. Buyer paid, ticket dead, no human flagged
    (pre-S030 this delivery RAISEd loud; S030 made it a silent success into a
    useless state). The REFUND_QUEUED machinery S030 built is the correct
    route and is simply not taken.
  - `20260630130002_gathering.sql:45` — the status list:
    `DRAFT/PUBLISHED/ACTIVE/LIVE/ENDED/CLOSED/CANCELLED`.
  - `pg_get_functiondef('public.confirm_ticket_payment'::regproc)` — **the
    LIVE body is the byte-preservation baseline, never a migration file**
    (trap-9 corollary; S030 paid to learn this — its first cut dropped the
    S012 qr rotation by rebuilding from a cited historical file).
- Suite numbering: re-derive at runtime (`tests/README.md` provenance table is
  the authority); the new sections extend `s027` (same capability, same suite).
- Concurrency harness available (`s018_concurrency/`) — see plan-gate Q3 on
  whether a new scenario is warranted.

## 2 · THE ONE TASK — RS030-F1: gathering-terminal recovery routing

**Plan-gate first (money session — state recommendation per item, then WAIT
for the founder's ruling):**
1. **Guard placement & precedence.** Recommend: in the EXPIRED+successful
   recovery path, AFTER the HIGH-1 replay guard and the MISMATCH integrity
   guard (both byte-unchanged), BEFORE the tier-capacity block — if
   `gathering.status IN ('ENDED','CLOSED','CANCELLED')` → route to
   REFUND_QUEUED with `reason='gathering_terminal_at_recovery'`, capacity
   untouched, no tier lock taken (a dead gathering's room is irrelevant;
   gathering-terminal takes precedence over tier-full as the recorded reason).
   Read the status under the already-held ticket lock; decide at the gate
   whether the gathering row needs its own lock (recommend NO — the
   organiser-side status TOCTOU is the RS028-F4 advisory class: worst case a
   just-ended gathering resurrects a usable-seconds-ago ticket; the guard is
   a routing improvement, not a serialization invariant).
2. **Event grammar.** Recommend: NO new event type and NO Ch15 edit —
   `PaidTicketRefundQueued` already carries `reason` as a payload field
   (`tier_full_at_recovery` / `tier_missing_at_recovery`); this adds a third
   value. Payload-value addition ≠ registry change (ADR-015 clean). Confirm.
3. **Concurrency scope.** Recommend: NO new s018 scenario — the guard is a
   pure pre-capacity routing read; the last-slot race proof (s018_12) is
   untouched and must stay green as the non-regression. Confirm.
4. **Bundled template ratification (founder option).** RS030 proposed the
   `_TEMPLATE §4a` trap-9 corollary (byte-preservation proves against
   `pg_get_functiondef` of the LIVE fn, never a cited historical file).
   One paragraph, process-only. Rule at the gate: bundle it into this
   session's commit (RS029-remediation precedent) or hold it separate.

**Once ruled, exact scope:**
1. **One forward-only replacement migration** for `confirm_ticket_payment`:
   the gathering-terminal branch per ruling 1. Everything else — including
   `:97`, the idempotent set, HIGH-1, MISMATCH, A1 NULL-tier, tier-gone, both
   event grammars — **byte-preserved, proven by diff against
   `pg_get_functiondef` of the LIVE function** (trap-9 corollary, applied not
   just proposed). Events LAST; no RAISE after any INSERT (trap 3). Grants
   re-stated (REVOKE PUBLIC/anon/authenticated + GRANT service_role — trap 1).
2. **Tests — extend `s027` (hard-fail, RAISE EXCEPTION only):**
   · ENDED gathering + room in tier → REFUND_QUEUED with
     `reason='gathering_terminal_at_recovery'`, capacity untouched, flag
     payload human-executable (the S030 [2] payload assertions re-applied)
   · CANCELLED same · CLOSED same (one parameterized section is fine)
   · precedence: ENDED + tier-full → reason is `gathering_terminal…`, not
     `tier_full…`
   · LIVE/ACTIVE gathering recovery still resurrects (non-regression of [1])
   · replay after the new routing → no-op (the A2 set already covers it —
     assert it anyway)
   · full s027 re-run green + `s018_12` green + full sweep (SQL + concurrency).
3. **No client change:** `my_tickets` already shows REFUND_QUEUED to its
   owner; the RPC contract §5 copy already covers the "refund pending" render.
   Confirm zero client-surface diff.

**OUT of scope:** any auto-refund execution (human queue only — ADR-014 +
frozen wallet) · the CANCELLED-gathering bulk-refund machinery (Vol 14 Rule 3 —
dormant; this guard handles ONE late webhook, not cancellation flows) ·
Flutterwave refund API · Edge Function changes (it branches only on MISMATCH;
new routing returns REFUND_QUEUED which it already logs+200s) · RS030-F2
(refund-amount attestation — recorded by-design, reconciliation surface later)
· any DRAFT/PUBLISHED handling (a not-yet-live gathering is not terminal;
resurrection there is correct and stays).

## 3 · EXECUTION RULES
Worktree + explicit-path staging (concurrent sessions are active on this
repo — re-check HEAD before merge; a plain `commit`/`--amend` sweeps other
sessions' staged files, S030-review incident 2026-07-13). `zuka-backend`
builds; `zuka-security` + `zuka-legal` lead the gates (plan AND diff);
`zuka-tester` (the new s027 sections + sweep); `zuka-reviewer` (byte-
preservation vs LIVE fn, forward-only, no registry drift);
`zuka-reality-checker` (the OUT-of-scope line above is the creep boundary —
especially no Rule-3 machinery). Money invariant: no funds move; this session
only ROUTES an already-verified payment to the existing human queue.

## 4 · DoD
- [ ] Plan-gate ruled (placement/precedence · event grammar · concurrency
      scope · §4a bundling) + founder-confirmed BEFORE code
- [ ] Guard live; byte-preservation proven by diff vs `pg_get_functiondef` of
      the LIVE fn (recorded in the migration header); ACL re-verified
- [ ] s027 extended sections green + [1]–[15] non-regression + s018_12 green +
      full sweep green (SQL + concurrency)
- [ ] `zuka-security` + `zuka-legal` sign-offs recorded in-session (plan AND
      diff)
- [ ] RS030-F1 marked CLOSED in `docs/session-reviews/RS030.md` (disposition
      line, same-commit as finalize)
- [ ] Worktree merged ff-only; explicit-path commits; no AI trailer;
      finalized (DONE + archive/S031-*.md + _INDEX row in ONE commit)

## 5 · CLOSE
Fill DoD → 4-line summary (what routing changed, what stayed byte-identical,
RS030-F1 closed) → founder confirms DONE → **stop** (founder-directed next).
Hand-off per template §7 incl. `context: <model> · <~% window> · escalations: <n>`.
