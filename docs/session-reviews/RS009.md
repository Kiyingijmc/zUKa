---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R009"
date:           "2026-07-03"
slug:           "review-of-S009"
parent_session: "S009"
status:         "DONE"
task_domain:    "meta_review"
touches_money:  true              # audits the payment-pending expiry / capacity-release sweep
touches_trust_or_identity: false
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "S009"
requested_target: "S009"          # debt-queue head after R008 closed S008
resume_of:      "none"
# ─────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · **R009** · target **S009**
### payment-expiry-sweep (expire_pending_tickets + pg_cron) · reviewed 2026-07-03

Two-pass — with extra scrutiny, because S009 **ran no zuka-\* subagent gates**
(self-flagged). The audit tests whether that process gap let a real bug through.

---

## Executive verdict

**PASS with concerns** · Constitutional conformance: **CONCERNS** · Confidence: **CONFIRMED**.

The engineering *reasoning* in S009 is top-tier. `expire_pending_tickets` is
`SECURITY DEFINER` with the correct `REVOKE … FROM PUBLIC, anon, authenticated`
(cron/superuser bypasses grants), releases tier capacity with a `GREATEST(...,0)`
floor and status guards that provably prevent double-release, and the header carries
a genuinely excellent **ADR-014 argument** for why letting an unconsummated
`PAYMENT_PENDING` reservation lapse is a shopping-cart timeout, not a human-only
revocation. The FOR UPDATE race analysis vs `confirm_ticket_payment` is correct.
`PaymentIntentExpired` was registered in the Vol 14 Ch15 event registry **in the same
commit** — the event-registry lag from S005–S007 finally closed. Verified against `ea78e12`.

But S009's defining feature — **it invoked none of the routing table's mandated gates**
(`zuka-backend`/`zuka-tester` for ticketing, `zuka-security` for money + capacity-release +
financial-state-transition) — is not cosmetic. The audit finds exactly the class of bug
those gates exist to catch: the sweep's **30-minute TTL is shorter than the realistic
Ugandan mobile-money confirmation + webhook-delivery window**, so a buyer who *has paid*
can have their ticket expired out from under them, with money collected and no ticket and
no recovery path. The "race safety empirically proven" claim, meanwhile, rests on a
**NOTICE-only** test assertion that cannot fail CI.

**The one thing to do next:** raise the expiry TTL to cover the payment provider's real
confirmation+retry window (≥60–90 min) **and** give `confirm_ticket_payment` an
`EXPIRED → re-issue/refund` recovery path — then run it through `zuka-security` (F1+F2).

---

## Findings register (most-severe first)

### F1 · MEDIUM · lens H/process · CONFIRMED — no mandated subagent gates ran on a money/state-transition session
- **Evidence:** the S009 record (`archive/S009-…md:105-115`) states plainly that
  **no** `zuka-backend`/`zuka-reviewer`/`zuka-security`/`zuka-tester` gate ran; only a
  founder plan-gate. CLAUDE.md's routing table mandates `zuka-backend`+`zuka-tester` for
  `ticketing` and `zuka-security` for `payment_rails` (money + capacity release +
  financial state transition) — this session is all three.
- **Failure scenario:** the formal adversarial/security review that would normally probe
  a money-timing edge simply didn't happen — and F2 below is precisely such an edge that
  survived. (S010 later *closed* this process gap by actually invoking all three gates.)
- **Fix:** treat "did the routing-table gates for this domain run?" as a hard
  Definition-of-Done checkbox (ties to the `_TEMPLATE.md` change tracked since R001-F2).
- **needs-ADR?** No.

### F2 · MEDIUM · lens A/I · CONFIRMED — 30-min expiry TTL < real mobile-money confirmation window → paid tickets can be expired
- **Evidence:** the cron job runs `SELECT public.expire_pending_tickets();` **with no
  argument** (`…cron.sql`), so `p_ttl_minutes` defaults to **30**, sweeping every 5 min.
  Any `PAYMENT_PENDING` ticket older than 30 min is set `EXPIRED` and its capacity released.
  S007's own note: Flutterwave retries webhook deliveries "up to 3× at 30-minute intervals"
  (delivery can lag ~90 min), and Uganda MoMo confirmation (user approves a USSD/push prompt
  on a phone, over 3G) is not instant.
- **Failure scenario:** a buyer completes MoMo payment but the confirming webhook is
  processed after the 30-min cutoff (slow approval, network lag, or a retried delivery after
  a transient endpoint error). The sweep has already set the ticket `EXPIRED`;
  `confirm_ticket_payment`'s `status <> 'PAYMENT_PENDING'` guard then **raises** — money is
  collected, no ticket exists, the webhook 5xx-loops, and only manual reconciliation
  resolves it. The migration flags the "late webhook after sweep" as an accepted *race*
  residual, but framing it as TTL-vs-payment-latency shows it is broader and squarely
  Africa-first.
- **Fix:** set TTL ≥ the provider's realistic confirmation+retry window (e.g.
  `expire_pending_tickets(90)`); and give `confirm_ticket_payment` an `EXPIRED` recovery
  branch (re-issue if paid, else refund) instead of a hard raise. Route via `zuka-security`.
- **needs-ADR?** No (parameter + recovery-path fix).

### F3 · MEDIUM · lens F · CONFIRMED (carries R005-F1) — the "race safety proven" claim rests on a NOTICE-only test
- **Evidence:** `s009_payment_expiry_sweep.sql` has **0** `RAISE EXCEPTION` and 15 `[FAIL]`
  notices (HEAD). The header advertises "Race safety (proven, not just asserted — see s009
  test's race assertion)", but that assertion, like the rest, only `RAISE NOTICE '[FAIL]'` —
  a genuine race regression would print `[FAIL]` and the run would exit 0.
- **Failure scenario:** the money-critical concurrency guarantee has a test that cannot
  fail — "proven" overstates what a NOTICE-only assertion establishes.
- **Fix:** shared hard-fail `_assert` include (carried R005 lens H), applied to the race
  assertion first.
- **needs-ADR?** No.

### F4 · LOW · lens D (operational) · CONFIRMED — unbatched sweep holds row locks for the whole run
- **Evidence:** `FOR v_ticket IN SELECT … FOR UPDATE LOOP` with no `LIMIT` — one
  transaction locks and processes every matching row.
- **Failure scenario:** at scale (a spike of abandoned checkouts) the sweep is one large
  transaction holding many row locks; fine at MVP density, coarse later.
- **Fix:** batch (`LIMIT N` per run, loop until empty) so each transaction is bounded.
- **needs-ADR?** No.

### F5 · ADVISORY · lens B · CONFIRMED — `EXPIRED` status semantic overload
- Reusing `EXPIRED` for both gift-window lapse and payment-pending lapse is a
  **well-argued, founder-confirmed** decision (the two are distinguished by
  `PaymentIntentExpired` vs `TicketGiftExpired` in the event stream). Caveat worth
  recording: any consumer reading `ticket.status = 'EXPIRED'` **alone** (an analytics
  count, a UI badge) cannot tell the two causes apart without joining the event stream —
  keep that in mind when such a reader is built.

### F6 · ADVISORY · positive — what S009 did notably well
- Correct `REVOKE … FROM PUBLIC`; sound FOR UPDATE re-check race reasoning; double-release
  provably prevented (status guards + `GREATEST` floor); **excellent ADR-014 constitutional
  argument**; `PaymentIntentExpired` registered same-commit (event-registry lag finally
  closed); and **honest self-disclosure** of the missing gates and the residual race — the
  session hid nothing.

### F7 · ADVISORY · RECURRING — AI `Co-Authored-By` trailer (R001-F4). Cited, not re-litigated.

---

## Prompt-hardening (lens G)

Archive is a session record. Two template lines this session argues for: (1) **"the
domain's routing-table gates MUST have run (name them + verdict), or the founder explicitly
waives each"** — a DoD checkbox that would make F1 impossible to skip silently; (2) for any
timed/TTL mechanism on a payment, **"state the TTL and justify it against the payment
provider's real confirmation+retry window"** — which surfaces F2 at design time.

## Tooling / agent / skill / framework optimization (lens H)

- **The gates that didn't run are the finding** (F1). This review is itself the evidence for
  *why* they matter: an unreviewed money-timing bug (F2) survived. The `zuka-security`
  money-flow lens (also the gap in R007-F1) would have been the natural catch.
- **`zuka-tester`** — even had it run, the NOTICE-only pattern (F3) would have blunted it;
  the shared hard-fail include is the structural fix.
- **Ranked:** (1) gate-ran DoD checkbox; (2) TTL-vs-provider-window design rule;
  (3) shared hard-fail test include.

## Innovation register (lens J) — DRL/phase-tagged

**Harden-now:** F2 (TTL + EXPIRED recovery path), F3 (hard-fail the race test), F4 (batch the sweep).
**Innovate-when-ready (post-MVP):**
- A **reconciliation report** over `PaymentIntentExpired` vs late `PaymentIntentVerified`
  for the same `tx_ref` — surfaces "paid but expired" cases automatically for human
  resolution (the operational backstop to F2). DRL-agnostic; build with the settlement
  work (ADR-026).

## Durable docs authored
**None new.** F2 is a parameter+recovery fix; the reconciliation idea attaches to ADR-026's
settlement work, not a standalone concept. Declined per the low-value-doc guardrail.

## ADRs this implies
- (Carried) ADR-024, ADR-025, ADR-026. F2's recovery path is design work under ADR-026's
  umbrella (payment lifecycle), not a new ADR.

---

## Coverage statement (every lens A–J run)

| Lens | Result |
|---|---|
| A · Constitutional conformance | **CONCERNS** — ADR-014/015 honoured excellently; but F2 is a money-integrity edge (paid-but-expired). |
| B · Correctness & logic | **PASS w/ F5** — double-release prevented, race reasoning sound; EXPIRED overload is a documented decision. |
| C · Security & data-trust | **PASS** — grant hygiene correct; no client surface; not the concern here. |
| D · Architecture & stack fit | **PASS w/ F4** — pg_cron (locked scheduler), index-backed status filter; unbatched sweep is the one coarse edge. |
| E · Scope & readiness | **PASS** — scope held; residual race flagged forward honestly. |
| F · Testing & verification | **CONCERNS** — F3 NOTICE-only; "race proven" overstated. |
| G · Prompt quality | **N/A→note** — gate-ran + TTL-justification DoD lines proposed. |
| H · Tooling/agent/framework | **KEY (F1)** — mandated gates skipped; the bug that survived proves the cost. |
| I · Reality & Africa-first | **CONCERNS** — F2: 30-min TTL is aggressive for Ugandan MoMo confirmation latency. |
| J · Innovation & forward advice | **DONE** — reconciliation-report backstop logged. |

## Review-debt reconciliation

- S009 **was** the head of the debt queue after R008 closed S008. No waiver used.
- **Remaining debt, oldest-first:** S010, S011 — then S012.
- **Carry-forward for R010+:** (a) confirm S010 actually re-invoked all three gates
  (it claims to close S009's process gap) and whether it fixed the NOTICE-only pattern
  broadly or only for s010; (b) F2 TTL/recovery is OPEN; (c) prior open items unchanged
  (R007-F1 settlement, R006-F1 scanner PIN, R004-F3 DRAFT visibility, unbounded anon reads).

## Definition-of-Done checklist

- [x] Executive verdict + constitutional PASS/CONCERNS/FAIL + single next action.
- [x] Findings register (F1–F7): severity, lens, `file:line`/sha, scenario, fix, needs-ADR.
- [x] Prompt-hardening — gate-ran + TTL-justification DoD lines proposed.
- [x] Tooling optimization report (lens H), ranked.
- [x] Innovation register, DRL-tagged.
- [x] Durable docs — assessed; none warranted (rationale given).
- [x] ADRs implied — none new; carried.
- [x] Coverage statement (A–J), two-pass.
- [x] Review-debt reconciliation + carry-forwards for R010.
- [x] RESUME STATE — n/a (single sitting).

---

*R009 · subordinate to SOUL.md and ZukaBibleV4 · flags and proposes; people and
ADRs decide. Two-pass complete; every finding anchors to a sha or `file:line`.*
