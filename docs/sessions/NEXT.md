---
session_id:    "S032"
date:          "2026-07-13"            # authored; run when the founder promotes it
slug:          "settlement-inflight-gathering-terminal-guard"
parent_session: "RS031"                # RS031 → the S032 candidate build (the
                                       # PAYMENT_PENDING→ISSUED hole + RS031-F1
                                       # comment repair + the drift assert)
status:        "PLANNED"
task_domain:   "payment_rails"         # routing: careful + freeze payments surface ·
                                       # zuka-security + zuka-legal LEAD (not just gate)
touches_money: true
touches_trust_or_identity: false
drl_impact:    "none"                  # MVP payment path; no new intelligence
touches_dormant_capability: "none"     # routes to the EXISTING human refund queue;
                                       # builds no refund flow (ADR-014, wallet frozen)
model_intent:  "opus-4.8"              # money-path touch; byte-minimal but gated
next_prompt_mode: "founder-directed"
---

# ZUKA — Session S032 · in-flight guard: no ISSUE into a dead Gathering

> Paste into a fresh session. One session, one task — **a sibling of S031, NOT a
> copy of it. The differences are the whole point; do not paste S031's branch.**
> **§0:** Load `docs/sessions/_CONTEXT_CAPSULE.md`. Then
> `docs/session-reviews/RS031.md` — this session builds the S032 candidate that
> review names: the in-flight `PAYMENT_PENDING→ISSUED` hole (RS031's **"Next
> build: S032"** item, `:396` — an unnumbered carry, NOT a numbered finding).
> **RS031-F1 (comment repair) and the drift-assert innovation are folded in as
> founder options; RS031-F4 is the reason the MISMATCH case is OUT of scope
> here, not a build item.** S031's own archive
> (`archive/S031-2026-07-13-settlement-recovery-gathering-terminal-guard.md`) is
> the pattern; the recovery-path branch it added is the model, not the code.
> **WORKTREE (mandatory, _TEMPLATE §1a):** `git worktree add
> .claude/worktrees/S032 -b session/S032`; ff-only merge back at the gate.
> **MONEY GATES (CLAUDE.md §6 + payment_rails routing):** `zuka-security` and
> `zuka-legal` review the PLAN before code and the DIFF before merge — both,
> mandatory, no waiver (S030/S031 set the standard: gates on plan AND diff).

## 1 · PREFLIGHT
- Worktree entered; DB reachable (capsule env; warm-up `SELECT 1` first —
  cold psql hangs ~2 min on this box).
- Ground truth (read the LIVE function, don't recall — the file below is only
  the current head; the truth is `pg_get_functiondef`):
  - **The LIVE body** =
    `20260713110000_fn_confirm_ticket_payment_gathering_terminal_guard.sql`
    (S031's output — the current head of the `confirm_ticket_payment` lineage).
    **The gap this session closes** (the in-flight hole S030 scoped out and S031
    parked as the S032 carry — RS031's "Next build" item / the S031-diff
    `zuka-security` MED; **NOT** RS031-F4, which is the separate MISMATCH
    go-live carry): the normal `PAYMENT_PENDING → ISSUED` path (`:451-491`)
    transitions a verified-successful payment straight to ISSUED **with no
    `gathering.status` read at all.** A gathering that ENDs or is CANCELLED
    while a MoMo confirm is in flight issues a **paid ticket into a dead
    gathering, unflagged** — and this is the path **every single purchase**
    travels, not the rare TTL-swept recovery path S031 guarded.
  - **Why this is NOT a copy of S031** (the load-bearing difference — internalise
    it before writing a line):
    · On S031's **EXPIRED-recovery** path the sweep had **already released** the
      capacity slot, so its terminal route left capacity untouched.
    · On **this** `PAYMENT_PENDING` path the ticket **still HOLDS its reserved
      slot** from `initiate_ticket_purchase`. The successful branch keeps it
      (ISSUED consumes the reservation); the **failed** branch releases it
      (`:501`, `GREATEST(tickets_sold-1,0)`). So terminal-routing here must
      make a capacity decision S031 never faced — see plan-gate Q1.
    · S031's terminal route **fell into an existing shared refund block**. This
      path **has no refund block to fall into** — the refund emitters live
      inside the EXPIRED branch. So this session must *add* refund-routing to a
      path that has none — see plan-gate Q2. (This is precisely why it is its
      own session with its own gates, not a one-line paste.)
  - `20260630130002_gathering.sql:45` — status list
    `DRAFT/PUBLISHED/ACTIVE/LIVE/ENDED/CLOSED/CANCELLED`. Terminal =
    `ENDED/CLOSED/CANCELLED`. `DRAFT/PUBLISHED/ACTIVE/LIVE` are NOT terminal —
    a not-yet-live gathering issuing a paid ticket is correct and stays (the
    S031 `[20]` boundary; keep the equivalent boundary test here).
  - `20260630130003_ticket.sql:26` — `gathering_id` is `NOT NULL REFERENCES
    gathering(id) ON DELETE RESTRICT`, so `v_gathering_status` can never be NULL
    (the RS031 NULL-LOW is dead here too; cite the FK, don't re-litigate).
  - **Byte-preservation baseline is the LIVE fn, never a migration file**
    (_TEMPLATE §4a, trap-9 corollary — S031 proved this binds harnesses too;
    RS031 mechanically re-verified the S031 diff was exactly 2 hunks). Derive
    the new body **from** `prosrc` of the live function; diff live-before vs
    live-after; show only the intended hunks.
- Suite numbering: re-derive at runtime (`tests/README.md` provenance table is
  the authority); the new sections extend `s027` (same capability, same suite).

## 2 · THE ONE TASK — close the in-flight terminal-gathering hole (RS031 → "Next build: S032"; NOT RS031-F4)

**Plan-gate first (money session — state a recommendation per item, then WAIT
for the founder's ruling; nothing is built before the ruling):**

1. **Reserved-slot decision (the genuine new question — S031 never faced it).**
   When a `PAYMENT_PENDING` verified-successful payment lands on a **terminal**
   gathering and routes to REFUND_QUEUED, the ticket still holds its reserved
   tier slot. **Recommend: RELEASE it** (`tickets_sold = GREATEST(...-1,0)`,
   mirroring the failed-branch at `:501`), under the tier `FOR UPDATE` this
   function already uses (ticket→tier order, no new lock class). Rationale: the
   buyer is not getting this ticket; holding a phantom reservation on a — dead —
   tier is stale state, and releasing keeps `tickets_sold` honest for any
   post-mortem/report consumer. Confirm, or rule "leave it" (dead gathering ⇒
   capacity moot) — either is defensible; the ruling is recorded.

2. **Emitter placement (RS031 ruling ① lesson — single emitter, no drift).**
   This path has no shared refund block. **Recommend: add the refund emit
   INLINE on the `PAYMENT_PENDING` terminal branch, byte-identical to the
   EXPIRED path's refund emit** (`PaymentIntentVerified` + `PaidTicketRefundQueued`,
   NO `TicketPurchased` — the ticket was never purchased into a live gathering,
   mirroring S031's full/refund path). Do **NOT** hoist a shared block across
   the two structurally-separate paths: the byte-preservation cost of that
   refactor outweighs the DRY win, and RS031's lesson is minimal anchored diffs
   are the safe ones. Accept the second, verbatim emitter; prove it identical.
   Confirm, or rule "hoist a shared block."

3. **`reason` value.** Recommend a **distinct** value
   `reason='gathering_terminal_at_payment'` (vs S031's
   `gathering_terminal_at_recovery`) so the refund queue can tell the in-flight
   case from the late-recovery case — same event type, third→fourth payload
   value, ADR-015 clean (Ch15 registers types not reasons — RS031 confirmed).
   Confirm.

4. **Precedence.** Recommend UNCHANGED: `replay(HIGH-1)` is EXPIRED-only;
   on the `PAYMENT_PENDING` path the order is `MISMATCH > gathering-terminal >
   issue`. MISMATCH stays ahead deliberately (RS031-F4): a wrong-amount payment
   into a dead gathering must still flag MISMATCH and NOT queue a refund for a
   sum we do not trust — that buyer is covered by the MISMATCH alert stream, a
   go-live-owner concern, **explicitly OUT of scope here** (do not try to route
   MISMATCH into the refund queue). Confirm.

5. **Bundle RS031-F1 comment repair (founder option).** This session
   regenerates the body from live `prosrc` anyway, so the fix is free.
   **Recommend: bundle it.** In the regenerated body, replace the S031 overclaim
   *"…arms the HIGH-1 replay guard above…"* (currently in the LIVE body, the
   artifact §4a says to trust) with the migration header's precise formulation
   (payment-layer truth + single-emitter non-drift; HIGH-1 is **unreachable**
   once routed — `REFUND_QUEUED` ∈ idempotent no-op set). Retitle `s027[19]`
   from "replay guard armed" to "replay short-circuits in the idempotent set
   (NOT HIGH-1)". Rule: bundle into this session's commit or hold separate.

6. **Drift assert (founder option — RS031 innovation #1, the highest-value
   carry).** A standing check that live `prosrc` of every replaced function
   matches the newest migration that defines it — today's `s018_12` harness
   revert would have been caught **instantly and loudly** instead of by a gate
   hashing `prosrc` on a hunch. **Recommend: fold a minimal form into CI** (the
   clean-apply grant-truth oracle already runs there) THIS session, since S032
   is the session that re-proves the harness fix held. If folded in, it lands in
   its **OWN commit**, never the money migration — the money diff gate reviews
   money and nothing else (S031 ruling ④, same reason the docs stayed separate).
   Rule: fold in now (own commit), or schedule as its own tooling session (it is
   not itself money code).

**Once ruled, exact scope:**
1. **One forward-only replacement migration** for `confirm_ticket_payment`,
   derived from the LIVE `prosrc`: the `PAYMENT_PENDING` terminal-gathering
   branch per rulings 1–4. **Everything else byte-preserved, proven by diff
   against `pg_get_functiondef`/`prosrc` of the LIVE function** (trap-9
   corollary; record BEFORE/AFTER `md5(prosrc)` in the header, reproducible in
   one query — the RS031-LOW standard). The S031 EXPIRED branch, HIGH-1,
   MISMATCH, A1, tier-gone, both existing event grammars — untouched. Events
   LAST; no RAISE after any INSERT (trap 3). Grants re-stated (REVOKE
   PUBLIC/anon/authenticated + GRANT service_role — trap 1). Bundle ruling-5's
   comment repair into the same regenerated body.
2. **Tests — extend `s027` (hard-fail, `RAISE EXCEPTION` only; cite traps by
   NAME not number — RS031-F2):**
   · ENDED gathering + in-flight `PAYMENT_PENDING` successful → REFUND_QUEUED
     with `reason='gathering_terminal_at_payment'`, slot released-or-held per
     ruling 1, flag payload human-executable (S030 [2] payload assertions)
   · CANCELLED same · CLOSED same (one parameterized section)
   · precedence: MISMATCH amount into an ENDED gathering → status `MISMATCH`,
     NO refund queued (RS031-F4 boundary — proves we did NOT over-route)
   · **BOUNDARY non-regression:** LIVE/ACTIVE/PUBLISHED gathering + in-flight
     successful → still ISSUED (the S031 `[20]` class, on this path)
   · capacity assertion matching ruling 1 (released ⇒ `tickets_sold` decremented;
     held ⇒ unchanged) — read back from the row, never inferred
   · retitle + re-assert `s027[19]` per ruling 5
   · full `s027` re-run green + `s018_12` green + full sweep (SQL + concurrency);
     state the **file count**, not an S-range (R017-F1).
3. **No client change:** `my_tickets` already surfaces REFUND_QUEUED to its
   owner (contract §5 copy covers "refund pending"). Confirm zero client diff.

**OUT of scope:** the MISMATCH-into-dead-gathering routing (RS031-F4 — correct
precedence; a go-live-owner concern, not code) · any auto-refund execution
(human queue only — ADR-014 + frozen wallet) · the CANCELLED-gathering
bulk-refund machinery (Vol 14 Rule 3 — dormant) · Flutterwave refund API ·
Edge Function changes (it branches only on MISMATCH; REFUND_QUEUED it already
logs+200s) · the GO-LIVE-BLOCKING carries (named refund-queue owner + window N ·
same owner covers the MISMATCH stream · SMS-first buyer notification) — those
bind go-live, not this merge; restate them in the session doc, build none.

## 3 · EXECUTION RULES
Worktree + explicit-path staging (concurrent sessions are active — re-check
HEAD before merge; a plain `commit`/`--amend` sweeps other sessions' staged
files, the S030/S031 incident). **RS031's harness lesson is live:** any test
that mutates `confirm_ticket_payment` must snapshot the **LIVE** body and
restore from that snapshot (md5-verified), never re-apply a migration file —
verify `s018_12` still obeys this before trusting a green sweep. `zuka-backend`
builds; `zuka-security` + `zuka-legal` lead the gates (plan AND diff);
`zuka-tester` (new s027 sections + sweep); `zuka-reviewer` (byte-preservation
vs LIVE fn, forward-only, no registry drift, and that ruling-5's comment repair
actually landed in the BODY not just the header — the RS031-F1 defect);
`zuka-reality-checker` (the OUT-of-scope line is the creep boundary). Money
invariant: no funds move; this session only ROUTES an already-verified payment
to the existing human queue.

## 4 · DoD
- [ ] Plan-gate ruled (slot-release · emitter placement · reason value ·
      precedence · F1 bundling · drift-assert) + founder-confirmed BEFORE code
- [ ] Guard live on the `PAYMENT_PENDING` path; byte-preservation proven by
      diff vs `pg_get_functiondef`/`prosrc` of the LIVE fn with reproducible
      BEFORE/AFTER `md5(prosrc)` in the header; ACL re-verified via
      `has_function_privilege` (anon=f/auth=f/service_role=t)
- [ ] RS031-F1 comment overclaim repaired in the LIVE body **and** the `s027[19]`
      title (or explicitly held separate per ruling 5)
- [ ] s027 extended sections green + non-regression + `s018_12` green + full
      sweep green (state the file count) — traps cited by NAME (RS031-F2)
- [ ] Drift assert folded into CI (or scheduled as its own session per ruling 6)
- [ ] `zuka-security` + `zuka-legal` sign-offs recorded in-session (plan AND diff)
- [ ] The in-flight hole marked closed in `docs/session-reviews/RS031.md`
      (disposition line on the "Next build: S032" item — the `PAYMENT_PENDING`
      path is now guarded). **RS031-F4 is NOT closed here** — it is the separate
      MISMATCH go-live carry and stays open on the ledger.
- [ ] Worktree merged ff-only; explicit-path commits; no AI trailer;
      finalized (DONE + archive/S032-*.md + _INDEX row in ONE commit — §4a(d))

## 5 · CLOSE
Fill DoD → 4-line summary (what routing changed on the PAYMENT_PENDING path,
what stayed byte-identical, RS031-F1 repaired, the in-flight hole closed) →
founder confirms DONE → **stop** (founder-directed next). Hand-off per template
§7 incl. `context: <model> · <~% window> · escalations: <n>`.
