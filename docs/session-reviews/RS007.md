---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R007"
date:           "2026-07-03"
slug:           "review-of-S007"
parent_session: "S007"
status:         "DONE"
task_domain:    "meta_review"
touches_money:  true              # audits the ticket payment loop (read-only)
touches_trust_or_identity: false
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "S007"
requested_target: "S007"          # debt-queue head after R006 closed S006
resume_of:      "none"
# ─────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · **R007** · target **S007**
### payments-flutterwave (webhook + RPCs + Edge Functions) · reviewed 2026-07-03

Two-pass (correctness, then adversarial). Money path → maximum scrutiny; the
known-trap #3 fix the session claims is verified against the source.

---

## Executive verdict

**PASS with a MEDIUM (money-posture)** · Constitutional conformance: **CONCERNS** · Confidence: **CONFIRMED**.

S007 is the **best-engineered session in the chain**. The webhook does everything a
payment webhook should: constant-time `verif-hash` compare, signature checked against
the **raw body before parsing**, an independent **server-to-server verify call**
(defense-in-depth against Flutterwave v3's weak static-secret webhook auth), it feeds
the *verified* values (not the webhook body) to the RPC, never logs the PII-bearing
body, and **fails loudly (5xx + retry)** on an unparseable `charge.completed` instead
of silently acking. `initiate_ticket_purchase` derives price **server-side** from
`gathering_tier` (closing S004's caller-supplied-price hole), is `auth.uid()`-bound,
and correctly `REVOKE … FROM PUBLIC, anon`. `confirm_ticket_payment` is idempotent on
`tx_ref`, `REVOKE … FROM PUBLIC, anon, authenticated; GRANT service_role` (webhook-only),
and **its trap-#3 fix is real** — I verified the mismatch path emits `PaymentIntentFailed`
then `RETURN … 'MISMATCH'` with **no exception**, so the fraud-signal event commits
(the previous "INSERT event then RAISE rolls it back" bug is genuinely gone). The
session's own `zuka-security` pass (1 HIGH + 4 MED + 3 LOW, all fixed) was effective.
Verified against `3cdcc62`.

The one thing that *isn't* addressed is where the ticket money **goes**:
`initiate-flutterwave-payment` posts each purchase to `/v3/payments` under ZUKA's own
secret key with **no subaccount / no split** — so ticket revenue collects into ZUKA's
Flutterwave account. That is the payment-**aggregator** posture the NPS Act money rule
exists to avoid, and no session or review has flagged it.

**The one thing to do next:** make an explicit ticket-money-flow decision **before any
real ticket money flows** — route organiser funds directly via Flutterwave subaccounts/
splits (ZUKA takes only its fee), reviewed by `zuka-legal` + `zuka-security` + an ADR (F1).

---

## Findings register (most-severe first)

### F1 · MEDIUM (HIGH-conformance) · lens A (money posture / NPS Act) · CONFIRMED-at-code — ticket revenue collects into ZUKA's account (aggregator posture)
- **Evidence:** `functions/initiate-flutterwave-payment/index.ts` posts to
  `https://api.flutterwave.com/v3/payments` with `Authorization: Bearer ${FLW_SECRET_KEY}`,
  body `{ tx_ref, amount: ticket.price_ugx, currency: "UGX", … meta:{ticket_id} }` —
  **no `subaccounts`, no split configuration.** Funds therefore settle to ZUKA's
  Flutterwave account, and organisers would be paid out by ZUKA later.
- **Why it matters:** CLAUDE.md §5 / §Hard-Constraints — *"ZUKA is not a payment
  aggregator … vendor order money is vendor-direct."* Collecting third-party (organiser)
  ticket revenue into ZUKA's account and settling onward is the same money-transmission
  posture, under Uganda's **NPS Act 2020**. The rule is stated for vendor orders but the
  legal exposure is identical for ticket sales.
- **Failure scenario:** ZUKA operates as an unlicensed payment aggregator/holder of
  third-party funds the moment real ticket money flows — a regulatory + trust risk, not
  a runtime bug.
- **Confidence:** CONFIRMED that the code collects into ZUKA's account; the *legal*
  conclusion is for qualified Ugandan counsel (CLAUDE.md §8).
- **Fix:** route via Flutterwave **subaccounts** so organiser funds go organiser-direct,
  ZUKA taking a fee via split; decide explicitly and record an ADR. Domain =
  `payment_rails` → `zuka-security` + `zuka-legal` gate (per the routing table).
- **needs-ADR?** **Yes** — candidate **ADR-026** "Ticket-payment settlement & NPS-Act posture."

### F2 · MEDIUM · lens D (efficiency) · CONFIRMED — payment lookups full-scan `ticket` (no `tx_ref` index)
- **Evidence:** `confirm_ticket_payment` locates the ticket via
  `WHERE t.attributes->>'tx_ref' = p_tx_ref` (`…180002:83`), and `expire_pending_tickets`
  reads the same JSONB expression. `git grep` finds **no** index on
  `((attributes->>'tx_ref'))`. `tx_ref` is stored inside `attributes` JSONB, not a column.
- **Failure scenario:** every Flutterwave webhook confirmation does a **sequential scan
  of the entire `ticket` table** — on the payments hot path, this degrades linearly with
  ticket volume (and Flutterwave retries multiply it). There is also no DB-level
  uniqueness guaranteeing one ticket per `tx_ref`.
- **Fix:** `CREATE INDEX ticket_tx_ref_idx ON public.ticket ((attributes->>'tx_ref'));`
  — better, promote `tx_ref` to a real `TEXT UNIQUE` column (index + one-ticket-per-tx_ref
  invariant in one move).
- **needs-ADR?** No.

### F3 · LOW · lens B · CONFIRMED — webhook status mapping collapses non-successful → failed
- **Evidence:** `functions/flutterwave-webhook/index.ts` —
  `p_status: verifiedData.status === "successful" ? "successful" : "failed"`.
- **Failure scenario:** if the verify call ever returns `pending` (or any non-terminal
  status) for a `charge.completed`, the ticket is marked **FAILED** and its tier capacity
  released — a premature terminal transition on a live payment. Unlikely (charge.completed
  is meant to be terminal) but the mapping is lossy.
- **Fix:** map explicitly (`successful` → issue; `failed`/`cancelled` → fail; anything
  else → hold PAYMENT_PENDING + alert, don't auto-fail).
- **needs-ADR?** No.

### F4 · MEDIUM · lens F · CONFIRMED (carries R005-F1) — s007 test still largely NOTICE-only
- **Evidence:** `s007_payments_flutterwave.sql` has **1** `RAISE EXCEPTION` and **36**
  `[FAIL]` notices (HEAD). Marginally better than s005/s006 (which had 0) but the payment
  security assertions are overwhelmingly non-enforcing — a regression in, say, the
  webhook-only REVOKE or idempotency would print `[FAIL]` and exit 0.
- **Fix:** the shared hard-fail `_assert` include (carried from R005 lens H), applied to
  the money path first given the stakes.
- **needs-ADR?** No.

### F5 · ADVISORY · positive — what S007 did exceptionally well (the model to copy)
- **Webhook auth done right:** constant-time compare · raw-body-before-parse · independent
  server-to-server verify · verified-values-to-RPC · no-PII-logging · loud-fail (5xx+retry)
  on unparseable `charge.completed` instead of silent-ack.
- **Server-side pricing** (`gathering_tier`) closes S004's caller-supplied-price hole.
- **Grant hygiene perfected:** `initiate` `REVOKE FROM PUBLIC, anon`; `confirm`
  `REVOKE FROM PUBLIC, anon, authenticated` + explicit `GRANT service_role` (chose explicit
  over the fragile implicit default — exactly right); `issue_ticket` deprecated & revoked
  from all client roles (closes R004's direct-issue path).
- **Trap-#3 fix verified:** mismatch → emit event + `RETURN 'MISMATCH'`, no exception →
  the fraud signal survives. ADR-014 honoured (mismatch held for human review, not
  auto-transitioned).
- **Idempotent** confirm on `tx_ref`; atomic tier capacity reserve via `FOR UPDATE`.

### F6 · ADVISORY · CONFIRMED (tracked go-live gate) — Flutterwave field names unverified vs live sandbox
- The webhook parser is built from Flutterwave's *documented* v3 shape, **not** a captured
  sandbox event (no creds in the build env), and says so **loudly** in both files. Defended
  (parse-fail → 5xx retry; the verify call re-checks). This is honest, but it is a real
  **pre-production gate**: validate `data.status/tx_ref/id/amount/currency` against a real
  sandbox `charge.completed` before go-live. Track it as a launch blocker.

### F7 · ADVISORY · RECURRING — event-registry lag + AI co-author trailer
- `PaymentIntentVerified`/`PaymentIntentFailed` were not in the Vol 14 Ch15 registry at
  S007 (self-flagged; some registered later at `d6f4cc8`/S010). Same lag class as
  S005/S006. Plus the recurring AI `Co-Authored-By` trailer. Cited, not re-litigated.

---

## Prompt-hardening (lens G)

Archive is a session record. The template line worth adding, given F1: a session in the
`payment_rails` / money domain must answer, in its DoD, **"where does the money settle,
and does that keep ZUKA out of aggregator status?"** — an explicit money-flow statement,
not just "payment works." That question would have surfaced F1 at build time.

---

## Tooling / agent / skill / framework optimization (lens H)

- **`zuka-security` was excellent here** (found+fixed the trap-#3 rollback bug, the
  silent-ack, PII-in-logs, the implicit-service_role fragility) — its best pass in the
  chain. The gap is **`zuka-legal`**: the money *routing*/NPS-Act posture (F1) is a legal
  question that the security pass isn't scoped to catch. The `payment_rails` routing entry
  pairs `zuka-security` + `zuka-legal` — the **legal** half appears not to have run on the
  settlement question. Ensure both fire on money sessions.
- **`zuka-tester`** still mostly NOTICE-only (F4).
- **Ranked:** (1) `zuka-legal` money-flow/NPS review on any payment session; (2) shared
  hard-fail test include on the money path; (3) `tx_ref` as an indexed/unique column.

---

## Innovation register (lens J) — DRL/phase-tagged

**Harden-now (no DRL gate):**
- F2 — index/promote `tx_ref`; F3 — explicit status mapping; F4 — hard-fail the s007 test.
- F6 — sandbox-verify the webhook field names (go-live gate).

**Decide-before-real-money (legal-gated, not DRL):**
- F1 — ticket settlement via subaccounts/splits; ADR-026 + `zuka-legal`. This is the
  single most consequential open item in the money loop.

**Innovate-when-ready (post-MVP):**
- Move to Flutterwave **v4 HMAC** webhooks once the Uganda track record supports it — a
  per-payload signature is stronger than v3's static shared secret (the server-to-server
  verify currently compensates). Logged; not now.

## Durable docs authored

**None new.** F1 is best captured as **ADR-026** (a decision), not a concept doc; the rest
are code fixes. Declined per the low-value-doc guardrail.

## ADRs this implies

- **ADR-026 (candidate)** — ticket-payment settlement & NPS-Act posture (from F1). High
  priority: gates real ticket money.
- (Carried) ADR-024 (tooling), ADR-025 (event-store PII).

---

## Coverage statement (every lens A–J run)

| Lens | Result |
|---|---|
| A · Constitutional conformance | **CONCERNS** — ADR-015 Outbox/append-only honoured, ADR-014 human-in-loop on mismatch honoured, but the NPS-Act money posture is unaddressed (F1). |
| B · Correctness & logic | **PASS w/ F3** — idempotent, atomic capacity, trap-#3 fixed; one lossy status mapping. |
| C · Security & data-trust | **PASS (strong)** — signature+verify defense-in-depth, grant hygiene perfected, no PII logging; the only C-adjacent gap is F2 (perf) / F6 (field verification). |
| D · Architecture & stack fit | **PASS w/ F2** — Supabase+Edge-native, forward-only; missing the `tx_ref` index. |
| E · Scope & readiness | **PASS** — money loop closed; issue_ticket deprecated; deferrals flagged. |
| F · Testing & verification | **CONCERNS** — F4 mostly NOTICE-only on the money path. |
| G · Prompt quality | **N/A→note** — money-flow DoD line proposed. |
| H · Tooling/agent/framework | **KEY** — zuka-legal must run on money sessions (F1 slipped the security-only lens). |
| I · Reality & Africa-first | **PASS** — `mobilemoneyuganda` payment option, UGX integer, redirect fallback; MoMo-first is correct. |
| J · Innovation & forward advice | **DONE** — v4 HMAC + subaccounts logged. |

## Review-debt reconciliation

- S007 **was** the head of the debt queue after R006 closed S006. No waiver used.
- **Remaining debt, oldest-first:** S008, S009, S010, S011 — then S012.
- **Carry-forward for R008+:** (a) F1 ticket-settlement/NPS posture (biggest open item);
  (b) NOTICE-only tests (s005/s006 = 0 exceptions, s007 = 1 — check if S008+ improved);
  (c) still-open R004-F3 (DRAFT visibility), R006-F1/F2 (scanner PIN).

## Definition-of-Done checklist

- [x] Executive verdict + constitutional PASS/CONCERNS/FAIL + single next action.
- [x] Findings register (F1–F7): severity, lens, `file:line`/sha, scenario, fix, needs-ADR.
- [x] Prompt-hardening — money-flow DoD line proposed (record, not prompt).
- [x] Tooling optimization report (lens H), ranked — zuka-legal gap.
- [x] Innovation register, DRL/legal-tagged.
- [x] Durable docs — assessed; F1 → ADR-026 (decision, not concept); rationale given.
- [x] ADRs implied — ADR-026 candidate (+ carried).
- [x] Coverage statement (A–J), two-pass adversarial.
- [x] Review-debt reconciliation + carry-forwards for R008.
- [x] RESUME STATE — n/a (single sitting).

---

*R007 · subordinate to SOUL.md and ZukaBibleV4 · flags and proposes; people and
ADRs decide. Two-pass complete; every finding anchors to a sha or `file:line`.*
