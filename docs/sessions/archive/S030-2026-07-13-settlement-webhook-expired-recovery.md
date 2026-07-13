---
session_id:    "S030"
date:          "2026-07-13"           # authored + shipped same day
slug:          "settlement-webhook-expired-recovery"
parent_session: "RS029"
status:        "DONE"                 # code 7d8bc14 (ff-merged) + this finalize
task_domain:   "payment_rails"
touches_money: true                   # payment-confirmation surface + commission
                                      # settlement proof; NO funds move
touches_trust_or_identity: false
drl_impact:    "none"
touches_dormant_capability: "none"
model_intent:  "opus-4.8"             # ran on Fable 5 (founder-promoted session)
next_prompt_mode: "founder-directed"
---

# ZUKA — Session S030 · settlement webhook: EXPIRED recovery + PSP-amount assert (ARCHIVED — DONE)

Closes the **paid-ticket-lost class** (RS029-F1 = R009-F2 half-2): a
verified-successful Flutterwave webhook that arrives after the TTL sweep has
expired the ticket no longer errors forever — it resurrects the ticket if the
tier has room, or queues it for a **human** refund if it doesn't. Also closes
**R018-F1** (settlement now requires PSP proof) and the RS020-era
**vendor-table REVOKE-retrofit** hygiene item. Worktree-isolated
(`session/S030`), rebased over the concurrent F004B finalize, ff-only merged.

## Rulings (plan-gate, founder 2026-07-13) — verbatim from DRAFT

> RULING — S030 Plan-Gate (settlement webhook: EXPIRED recovery + PSP-amount assert)
> Reviewed pre-flight per _REVIEW_TEMPLATE (PLANNED-target branch), Fable 5, 2026-07-13.
> Every plan claim was verified against repo ground truth before ruling; evidence cited inline.
>
> ── ① Resurrection semantics — APPROVED, with three adjustments (A1–A2 required, A2c optional) ──
>
> Approved as recommended: integrity guard FIRST (MISMATCH flag-don't-transition, compared
> against frozen ticket.price_ugx — never a tier re-read); then ticket→tier FOR UPDATE lock
> order (consistent with the sweep and the failed-branch; no deadlock cycle — confirmed:
> every path locks ticket before touching tier); room → tickets_sold+1, ticket → ISSUED,
> events last; tier full → REFUND_QUEUED (new CHECK value, forward-only DROP/ADD superset —
> precedent confirmed: S023 20260708110000:50, also 20260705110000, 20260711100000) + flag
> event, no auto-refund (ADR-014, wallet frozen); EXPIRED+failed → idempotent no-op with no
> capacity touch (slot already released by the sweep at 20260702100000:92-96); all other
> statuses keep the :97 RAISE byte-for-byte.
>
> Both security fold-ins ACCEPTED:
> - HIGH-1 resurrection replay guard: refuse (fail-loud RAISE, same class as :97) if a
>   PaymentIntentVerified event already exists for the ticket. Grounded: EXPIRED is
>   spec-overloaded with gift-window lapse (20260630130003_ticket.sql:50) and a gift-expired
>   ticket was paid once and still carries its original tx_ref. No gift code exists yet in
>   migrations, so this is defence-in-depth against a SPECIFIED future path — cheap now
>   (domain_events_aggregate_idx exists, 20260630120001:65), a landmine later. Accepted.
> - Tier-gone edge (v_tier_id non-null, tier row missing) → REFUND_QUEUED, never silent. Accepted.
>
> A1 (REQUIRED — plan omission): the v_tier_id IS NULL case must be explicit. Both the sweep
> and the failed-branch guard it (IF v_tier_id IS NOT NULL). On recovery, NULL tier = no
> capacity constraint → straight to the room path (no tier lock, no increment). Unstated, it
> falls into the tier-gone edge and wrongly refund-queues a ticket that has room by definition.
> Add a test for it.
>
> A2 (REQUIRED): the :92 terminal no-op set gains REFUND_QUEUED (replay after queueing =
> no-op, already_processed=true) AND REFUNDED — REFUNDED becomes reachable via S030's own
> queue, and a late replay against it would otherwise RAISE false 5xx alerts. Same one-line
> edit.
> A2c (OPTIONAL, reviewer recommends include): add CHECKED_IN to the same set. Pre-existing
> gap, but real in Kampala door-sales: buy at door → ISSUED → check in minutes later →
> Flutterwave duplicate delivery inside its 3×30-min retry window → :97 RAISE → false alert.
> The line is already being edited; rule in or out explicitly.
>
> my_tickets scope question — RULED: IN SCOPE for S030. Rationale: REFUND_QUEUED is created
> by S030; shipping a state invisible to its own owner ("I paid and it vanished",
> 20260711110002:88) from day one of the state's existence contradicts the legal condition
> that the queue is a tracked payable — the person owed the money must be able to see it is
> owed. The diff is one line in a read-only owner-scoped RPC + one line in
> ZUKA_FLUTTER_RPC_CONTRACT.md §5 (the doc hook RS029 remediation just created); it does not
> dilute the money review. Conditions: own migration, byte-faithful otherwise; one
> owner-visibility hard-fail test; Flutter rendering stays F-track.
>
> NEW SCOPE RULING (the plan's one real gap) — the queue needs a disciplined dequeue:
> nothing writes REFUNDED today (grep: only the CHECK at 20260630130003:58). Without it, the
> legal SLA can only be honoured by raw service_role UPDATE, which bypasses the Event Store
> (ADR-015 violation by runbook). RULED IN: a minimal mark_ticket_refund_executed(p_ticket_id,
> p_refund_ref TEXT) — service_role-only (REVOKE PUBLIC/anon/authenticated + explicit GRANT,
> trap 1), REFUND_QUEUED → REFUNDED only, emits TicketRefundExecuted v1 (register with the
> other two), NO capacity touch (slot already released at the sweep — per the legal fold-in),
> idempotent on REFUNDED. ~30 lines, same hazard class, completes the payable lifecycle S030
> opens. ADR-014 intact: the human decides and acts on Flutterwave; this RPC only records it.
>
> ── ② Event grammar — APPROVED ──
>
> TicketResurrected v1 + PaidTicketRefundQueued v1 (+ TicketRefundExecuted v1 per the ruling
> above), Ch15 Master Event Registry registered same-commit (S009 founder-instruction
> precedent, 20260702100000:14-16 — record the Vol 14 diff in the session doc). Room path
> emits PaymentIntentVerified + TicketPurchased + TicketResurrected — security's undercount
> ruling CONFIRMED against code: TicketPurchased is emitted only in the successful branch
> (20260630180002:162) and never fired for a pre-webhook-expired ticket, so omitting it would
> silently undercount real paid tickets in every downstream consumer. TicketPurchased payload
> mirrors :163-168 (provenance_origin='purchase'); TicketResurrected carries
> resurrected_from='EXPIRED'. Full path: PaymentIntentVerified + PaidTicketRefundQueued.
> Legal payload conditions accepted: flw_transaction_id, amount_ugx, currency, timestamp,
> reason — plus ticket_id, tx_ref, gathering_id, tier_id so the human executes the refund
> without guesswork. Vocabulary: never credit/balance/wallet. Events last in tx; no RAISE
> after INSERT on any new path (trap 3 clean).
>
> ── ③ R018-F1 placement — APPROVED, with one refinement (A3) ──
>
> Inside settle_commission_debt, guarding all future callers. 3-arg overload
> (p_vendor_company_id, p_payment_ref TEXT, p_amount_ugx BIGINT); assert p_amount_ugx ≥
> outstanding — under-payment REJECTED fail-loud (the current 1-arg at 20260705100001:157-216
> would have cleared it — that is the teeth test); still settles the FULL outstanding
> (Ch3G no-partial), records payment_ref on the settlement row (nullable column, forward-only);
> over-payment allowed — settle outstanding, record ref, excess is PSP-side human
> reconciliation (say so in the session doc). Old 1-arg → hard-fail deprecation stub
> (issue_ticket pattern confirmed, 20260630180003:64). Both signatures REVOKE'd + explicit
> service_role GRANT — the new signature is a fresh auto-grant surface (trap 1).
> HIGH-2 ACCEPTED: global single-column partial UNIQUE(payment_ref) (WHERE payment_ref IS NOT
> NULL) — composite with company would let one PSP payment clear two companies' debts.
> A3 (REQUIRED): define the race-loss semantics explicitly. Two same-ref calls racing → loser
> hits unique_violation. Catch it, re-read the winning row: same company → return idempotent
> no-op; different company → re-raise (integrity signal, never swallowed). The index stays
> the backstop; the catch just stops normal PSP-retry races surfacing as false 5xx alerts.
>
> ── ④ REVOKE retrofit — APPROVED, including the gathering/gathering_tier expansion ──
>
> Grounded and necessary: 20260710130000 did FORCE-RLS + function grants only — no
> table-level REVOKEs — and TRUNCATE/TRIGGER/REFERENCES are RLS-IMMUNE (RLS gates DML, not
> these), so FORCE RLS does not cover this hazard class. Retrofit the six tables
> (vendor_company, vendor_team, vendor_team_member, commission_debt_ledger, gathering,
> gathering_tier) to the house pattern (vendor_order precedent, 20260710100000:199). SELECT
> grants byte-untouched (RS020-F5 convention). ACL teeth via has_table_privilege in the suite
> (verify effective ACL, never migration text — trap 1 discipline).
>
> [Tests, legal conditions, Edge-Function no-change, and PROCEED TO BUILD sections of the
> DRAFT implemented in full; DRAFT consumed into this archive.]

**Build-session ruling on A2c: IN** (reviewer-recommended; door-sale duplicate
delivery is a real Kampala scenario; single literal in an existing IN-list).
Confirmed bounded by `zuka-reality-checker` at the diff gate. Founder may veto
forward.

## What shipped (commit 7d8bc14, 13 files, +2121/−10)

1. `20260713100000` — ticket CHECK superset: **REFUND_QUEUED**.
2. `20260713100001` — `confirm_ticket_payment` replacement: EXPIRED-recovery
   branch (failed→no-op · replay guard · frozen-price MISMATCH · A1 NULL-tier
   · tier FOR UPDATE → room/full/gone), idempotent set + REFUND_QUEUED/
   REFUNDED/CHECKED_IN (A2/A2c), events last everywhere, **qr rotation on both
   ISSUED paths** (see In-session finding).
3. `20260713100002` — ledger `payment_ref` + global partial UNIQUE + 3-arg
   `settle_commission_debt` (R018-F1 assert + A3 catch) + 1-arg hard-fail stub.
4. `20260713100003` — `mark_ticket_refund_executed` (the sanctioned dequeue;
   emits TicketRefundExecuted; no capacity touch).
5. `20260713100004` — `my_tickets` + REFUND_QUEUED (owner-visible payable);
   contract §5 documents the render state ("refund", never
   credit/balance/wallet).
6. `20260713100005` — REVOKE TRUNCATE/TRIGGER/REFERENCES retrofit, six tables.
7. Vol 14 Ch15: `TicketResurrected · PaidTicketRefundQueued ·
   TicketRefundExecuted` registered same-commit. Tests/README: s027 row,
   next-free → s028.

## In-session finding (trap 9 made real)

The first cut of `20260713100001` was rebuilt from the S007 file the session
spec cited for the `:97` guard — and silently **dropped the S012 qr_token
rotation** (the live body was `20260703100000 §3`, not S007). Caught by
`s012 [1]` in the full sweep before any gate; fixed by restoring rotation on
the normal ISSUED path and adding it to the resurrection path (resurrection IS
an issuance; rotating also kills any pre-expiry QR capture). Final body
diff-verified against `pg_get_functiondef` of the live parent — the only
non-comment change outside the new branch is the ruled idempotent-set line.
**Lesson: byte-preservation is proven against the LIVE function
(pg_get_functiondef), never against whichever historical file a header
cites.** s027 [1] now carries a rotation regression guard.

## Verification

- **s027** — 16 hard-fail sections, 70 RAISE EXCEPTION asserts, zero
  NOTICE-sinks: recovery-with-room (capacity conserved + qr rotated) ·
  tier-full → REFUND_QUEUED + human-executable flag payload · EXPIRED+failed
  no-double-release + zero events · already-paid resurrection REFUSED ·
  MISMATCH-on-recovery flag-don't-transition · A1 NULL-tier · tier-gone
  reason · A2/A2c replays event-free · dequeue happy/idempotent/guards ·
  owner-visible + non-owner-invisible · R018-F1 (under-payment REJECTED,
  cross-company fail-loud, replay idempotent, over-payment bounded, 1-arg
  dead) · 36 retrofit ACL checks + all fn ACLs via has_*_privilege ·
  non-regression PENDING→ISSUED.
- **Teeth proven twice by deliberate break:** settle assert stripped →
  `[13b]` "under-payment CLEARED THE DEBT" (the exact R018-F1 exploit);
  capacity re-take stripped → `[1]` "capacity not conserved". Restored,
  re-green.
- **s018_12** (new, registered in run_all.sh): recovery vs live claim racing
  for the LAST slot — [12a] real-RPC serialization on the tier lock
  (commit-free) · [12b] recovery loses → REFUND_QUEUED, no overcommit ·
  [12c] live claim loses → sold-out abort · [12d] TEETH: tier FOR UPDATE
  stripped → stale-read mis-issue, tickets_sold=2 past capacity 1 · restore
  verified from the migration file. Store pristine (domain_events unchanged).
- **Full sweep GREEN: 24 SQL suites + 12 concurrency proofs.** s015
  reconciled to the 3-arg settle (S021/s016 precedent, intents preserved).

## Gates (all six ran; diff gates on commit e023b82/7d8bc14)

| Gate | Plan | Diff |
|---|---|---|
| zuka-security | PASS-WITH-CHANGES (0C/2H/3M/2L — all folded in) | **PASS** 0 blocking; 2 LOW by-design notes (below) |
| zuka-legal | PASS-WITH-CONDITIONS | **PASS-WITH-CONDITIONS** — code conditions all MET; SLA sentence = doc obligation (below) |
| zuka-reviewer | — | **PASS** (ADR-015/014, forward-only, laws 1/7/13, trap 9 honesty) |
| zuka-tester | — | **PASS, 0 defects** (independently re-ran s027 + s018_12 + s015; DB pristine) |
| zuka-reality-checker | — | **SHIP** (diff = ruled scope exactly; proofs untouched) |

Security LOW notes (runbook items, not defects): (1) an over-payment against
an already-cleared company returns a no-op without recording the ref — the
human-reconciliation runbook should know such refs leave no ledger trace
(optional future `overpayment_noted` row); (2) a REFUND_QUEUED ticket keeps a
non-null qr_token — unscannable (`check_in_ticket` requires ISSUED), client
renders no QR in the refund-pending state.

## Legal conditions carried (go-live dependencies for counsel — Vol 23)

- **Refund SLA (founder sets N before real buyers):** "A `REFUND_QUEUED`
  ticket's Flutterwave refund must be executed and recorded via
  `mark_ticket_refund_executed` within **N hours** of
  `PaidTicketRefundQueued.queued_at`. The queue is monitored by selecting
  tickets in status `REFUND_QUEUED`; any whose `queued_at` exceeds N hours is
  an SLA breach and must be escalated for manual execution." The code makes
  this measurable (`queued_at`/`executed_at` on the events); N converts
  "money held indefinitely" into "tracked payable with a committed discharge
  window". The queue is a payable pending execution — money sits with
  Flutterwave; ZUKA never holds it (non-aggregator, NPS Act 2020).
- Published consumer refund term naming the oversell-race full-refund case.
- DPPA retention basis for unsettled refund records vs erasure requests.
- ADR-025 (EventStore PII posture) ratification before growth.
- `REFUNDED` transitions never decrement tickets_sold (standing invariant,
  enforced + tested).

## Carries / discovered work

- **Appendix D (Master Event Registry) is a stale pre-S009 snapshot** — zero
  post-S009 events present (zuka-legal LOW). Not an S030 miss (the live
  same-commit registry has always been Vol 14 Ch15); needs a one-shot full
  reconcile vs Ch15, mechanical docs task.
- Production wiring note (security): the webhook Edge Function treats any
  non-MISMATCH RPC success as 200 — verified in-session against
  `flutterwave-webhook/index.ts:156-167` (REFUND_QUEUED → 200, no retry
  loop; the replay-guard RAISE → loud 500, intended).
- Future consumers key revenue off `TicketPurchased`, never
  `PaymentIntentVerified` (reviewer note — the refund-queued path
  deliberately emits only the latter).

## DoD

- [x] Plan-gate ruled (①–④ + A1–A3 + my_tickets IN + dequeue RPC IN) BEFORE code
- [x] EXPIRED-recovery live; non-ruled behavior byte-preserved (diff-verified
      vs the LIVE parent; s007/s009/s012 green); events registered same-commit;
      ACLs effective-verified
- [x] R018-F1 assert live with teeth (under-payment cannot clear debt — proven
      by deliberate break)
- [x] REVOKE retrofit applied + ACL-verified (36 checks)
- [x] s027 green with teeth ×2 + s018_12 last-slot proof (incl. lock-strip
      teeth) + full sweep green (24 SQL + 12 concurrency)
- [x] zuka-security + zuka-legal diff sign-offs recorded (+ reviewer, tester,
      reality-checker)
- [x] Worktree merged ff-only (rebased over concurrent F004B); explicit-path
      commits; no AI trailer; finalized (DONE + archive + _INDEX in ONE commit)

Capsule traps swept: 1 (all fns REVOKE'd + effective-ACL asserted incl. fresh
3-arg surface) · 2 (no current_user; GRANT boundary = identity) · 3 (events
last; no RAISE after INSERT) · 4 (alias-qualified vs OUT-params) · 5 (every
assert RAISE EXCEPTION; teeth ×3 by deliberate break) · 7 (no anon surface;
my_tickets authenticated + LIMIT 100). RS030 owed (post-build, per ruling —
deliberately NOT created here).

## Hand-off (§7)

```
SESSION S030 — DONE
Did:        EXPIRED-recovery closes the paid-ticket-lost class (resurrect-or-
            human-refund-queue, race-proven); R018-F1 PSP proof assert;
            REFUND_QUEUED lifecycle + dequeue; 6-table REVOKE retrofit
Changed:    6 migrations 20260713100000–100005 · s027 + s018_12 + s015
            reconcile · Vol 14 Ch15 · RPC contract §5 · tests/README
Next:       founder-directed (no NEXT.md authored — three tracks open:
            S/F/NDS; RS030 review owed first)
Audit:      docs/sessions/_INDEX.md updated · review owed: RS030
Watch-outs: founder to set refund-SLA N before real buyers · Appendix D
            registry reconcile owed · revenue consumers key off
            TicketPurchased · byte-preservation = pg_get_functiondef of the
            LIVE fn, never a historical file
context:    Fable 5 · ~60% window · escalations: 0
```
