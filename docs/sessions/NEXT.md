---
session_id:    "S007"
date:          "2026-06-30"
slug:          "payments-flutterwave"
parent_session: "S006"
status:        "PLANNED"
task_domain:   "ticketing"
touches_money: true
touches_trust_or_identity: false
drl_impact:    "DRL-0"
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S007 · 2026-06-30 · "payments-flutterwave"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: this prompt was written by session **S006**.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, locked terminology, red lines.
2. `CLAUDE.md` — the operating contract.
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` — the map.
4. `docs/architecture/bible-v4/14_Ticketing_Commerce.md` — Vol 14 Chs 2, 3, 11,
   13 for ticket lifecycle (PAYMENT_PENDING → ISSUED), gathering tiers, and the
   Flutterwave checkout flow (MTN MoMo / Airtel / Visa).
5. `docs/architecture/ZUKA_Infrastructure_Technology_Guide.md` — confirm the
   Supabase-native + Edge Function approach for the payment webhook.

Read `docs/sessions/archive/S006-2026-06-30-scanner-checkin.md` for the
watch-outs section (pgcrypto schema, PUBLIC privilege trap, search_path pattern).

Confirm in one line that you've loaded these and state ZUKA's identity. Then
proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — report pass/fail table; STOP on any fail)

### 1a · Location and repo state
```bash
pwd
git rev-parse --show-toplevel    # must be ~/zuka
git remote -v                    # must NOT be migmatNails/zukabible
ls SOUL.md CLAUDE.md supabase/config.toml >/dev/null 2>&1 && echo "structure OK"
supabase --version
```

### 1b · Local Supabase stack
```bash
SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go supabase status 2>/dev/null || echo "not started"
```
> **WSL2 watch-out (S002–S006):** `supabase start` requires
> `--ignore-health-check` and `SUPABASE_GO_BINARY=/home/kiyingijmc/zuka/supabase-go`.
> Apply migrations via psql directly.

Verify S006 is applied:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT routine_name FROM information_schema.routines WHERE routine_schema='public' ORDER BY routine_name;"
# Expected includes: check_in_ticket, create_scanner_session (S006 additions)

psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
  -c "SELECT relname FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind='r' ORDER BY relname;"
# Expected includes: scanner_session (S006 addition)
```

### 1c · Session directory
```bash
ls docs/sessions/_INDEX.md docs/sessions/archive/S006-2026-06-30-scanner-checkin.md \
  && echo "sessions OK"
```

Report the table. On all-pass (or my explicit waiver), continue.

---

## 2 · THE ONE TASK

**Task title:** Payments integration — gathering_tier table, PAYMENT_PENDING state,
Flutterwave webhook Edge Function, server-side price derivation.

**Why it matters / what it unblocks:**
`issue_ticket` currently issues directly to ISSUED with a caller-supplied price and
no payment verification — a MEDIUM security finding flagged in S004 and S005.
Without this session, ZUKA cannot collect real money for tickets. The 3-tap ticket
proof exists but is functionally a demo (no payment gate). This session closes the
money loop: a person initiates ticket purchase → system creates a PAYMENT_PENDING
ticket → Flutterwave processes MoMo payment → webhook validates signature →
ticket transitions to ISSUED. It also introduces server-side price derivation from
a `gathering_tier` table (Vol 14 Ch2), removing the caller-supplied price
vulnerability.

**Exact scope (testable deliverables):**

> ⚠️ **PLAN-GATE REQUIRED before any code (SOUL.md red line 4 / NPS Act 2020):**
> Because `touches_money: true`, you MUST present the complete plan — affected
> volumes/ADRs, DRL/CRL implications, ZUKA's money posture, and a Flutterwave
> API approach — and wait for explicit founder confirmation before writing any
> SQL or code. Do not skip this gate.

1. **`gathering_tier` table** — `supabase/migrations/<ts>_gathering_tier.sql`
   - Columns: `id UUID PK`, `gathering_id UUID FK→gathering(id)`,
     `tier_name TEXT NOT NULL`, `price_ugx BIGINT NOT NULL CHECK (price_ugx >= 0)`,
     `capacity INT`, `tickets_sold INT NOT NULL DEFAULT 0`,
     `is_active BOOLEAN NOT NULL DEFAULT true`,
     `created_at TIMESTAMPTZ DEFAULT now()`.
   - RLS: authenticated (organiser of the gathering) can SELECT own tiers;
     anon can SELECT active tiers for discoverable gatherings.
   - No client INSERT/UPDATE/DELETE (all through SECURITY DEFINER RPCs).

2. **`initiate_ticket_purchase` RPC** — `supabase/migrations/<ts>_fn_initiate_ticket_purchase.sql`
   - Signature: `initiate_ticket_purchase(p_gathering_id UUID, p_tier_id UUID) RETURNS TABLE (ticket_id UUID, ticket_ref TEXT, amount_ugx BIGINT, flutterwave_payment_link TEXT)`
   - Derives price server-side from `gathering_tier.price_ugx` (NOT caller-supplied).
   - Creates ticket in `PAYMENT_PENDING` state.
   - Emits `PaymentIntentCreated` domain event (Vol 14 Ch15).
   - Calls Flutterwave payment initiation (Standard Checkout API) to get a payment link.
   - Returns the payment link to the client (Flutter opens it in a WebView).
   - Requires `authenticated` (buyer must be logged in).
   - SECURITY DEFINER, SET search_path = public.

3. **Flutterwave webhook Edge Function** — `supabase/functions/flutterwave-webhook/index.ts`
   - Receives Flutterwave payment notification (POST).
   - Validates the webhook signature (HMAC-SHA256 with the Flutterwave secret hash).
   - On `charge.completed` with `status = successful`:
     - Looks up the `PAYMENT_PENDING` ticket by `tx_ref` (stored in `ticket.attributes`).
     - Transitions ticket: `PAYMENT_PENDING → ISSUED`, sets `issued_at = now()`.
     - Emits `PaymentIntentVerified` domain event (Vol 14 Ch15).
     - Emits `TicketPurchased` domain event (Vol 14 Ch15) — this was previously emitted
       by `issue_ticket`; in this new flow it fires after payment confirmation.
   - On failure: emits `PaymentIntentFailed` event; ticket remains PAYMENT_PENDING
     (or transitions to FAILED after max retries — define the policy).
   - Idempotent: second webhook for same tx_ref is a no-op (ticket already ISSUED).

4. **Deprecate old `issue_ticket` direct-to-ISSUED path** — `supabase/migrations/<ts>_fn_deprecate_issue_ticket.sql`
   - Keep `issue_ticket` callable for backward-compat in tests but add a `RAISE WARNING`
     or gate it behind a `p_bypass_payment BOOLEAN` flag (service_role only) for test use.
   - Do NOT delete it — existing tests depend on it. Document the deprecation clearly.
   - Alternatively: add a new `issue_ticket_comp` for `comp` and `staff` provenance origins
     (which legitimately skip payment) and gate `issue_ticket` for authenticated+service_role.

5. **Verification** — `supabase/tests/s007_payments_flutterwave.sql` (or Deno test for Edge Function):
   - `initiate_ticket_purchase` creates PAYMENT_PENDING ticket with server-side price.
   - Caller cannot supply price (no p_price_ugx parameter).
   - Webhook transitions PAYMENT_PENDING → ISSUED.
   - Double webhook (idempotency): second call for same tx_ref is a no-op.
   - Invalid webhook signature → 401, no state change.
   - All three MVP proofs non-regression.

**Explicitly OUT of scope this session:**
- No payout to organiser (post-event settlement).
- No refund flow.
- No Pulse Points earning from ticket purchase.
- No MoMo direct integration code beyond Flutterwave's abstraction.
- No gathering_tier admin UI or RPC for creating tiers (admin-only for now; direct insert OK).
- No Airtel Money specific flow (Flutterwave abstracts it).
- Do not modify `check_in_ticket`, `create_scanner_session`, or `scanner_session`.
- Do not modify `trust_profile`, `seed_trust_profile`, or any trust-related code.
- No wallet code (wallet frozen per SOUL.md red line 4 / NPS Act 2020).

**Relevant Bible volumes / ADRs:**
- Vol 14 Ch2 — Ticket classes & tiers; per-tier pricing
- Vol 14 Ch3 — Ticket lifecycle: AVAILABLE → PAYMENT_PENDING → ISSUED
- Vol 14 Ch10 Rule 2 — Payment verified before ticket issued
- Vol 14 Ch11 — Payments & Checkout; MTN MoMo flow; 3-tap checkout
- Vol 14 Ch15 — Domain events: PaymentIntentCreated, PaymentIntentVerified, TicketPurchased
- ADR-015 — append-only Event Store
- ADR-016 — Supabase-first; Edge Functions for webhook
- SOUL.md red line 4 — ZUKA is NOT a payment aggregator; NPS Act 2020 compliance

> **ZUKA money posture** (SOUL.md red line 4): Payments go through Flutterwave;
> vendor order money is vendor-direct. ZUKA does not hold float. The ZUKA Wallet
> is frozen pending NPS Act 2020 clearance and must NOT be touched this session.

---

## 3 · EXECUTION RULES

- **Plan-gate is mandatory** (touches_money: true). Present full plan and wait for
  confirmation before writing any migration or Edge Function code.
- **Flutterwave API research first.** Read the Flutterwave Standard Checkout and
  webhook docs before designing the Edge Function. Use `zuka-researcher` for sourced
  questions about the Flutterwave Uganda API surface.
- **Webhook signature validation is non-negotiable.** Never skip it — an unsigned
  webhook endpoint is a privilege escalation vulnerability.
- **S006 pgcrypto lesson:** any Edge Function or RPC using crypto must confirm where
  the crypto functions live (`extensions` schema for pgcrypto in SQL).
- **S005/S006 PUBLIC privilege trap:** all new SECURITY DEFINER functions need
  `REVOKE EXECUTE FROM PUBLIC, anon` (not just FROM anon).
- **auth.uid() JWT claim:** reads `request.jwt.claim.sub` on this stack.
- **Forward-only migrations only.**
- **Use `zuka-security`** before committing — especially webhook signature validation
  and the payment-to-ticket transition.
- **Use `zuka-reviewer`** to audit ADR compliance.
- **Use `zuka-tester`** to write and run the verification script.
- **Own uncertainty.** If the Flutterwave webhook payload or signature mechanism is
  ambiguous, say so and flag BLOCKED rather than guessing.

---

## 4 · DEFINITION OF DONE

- [ ] `<ts>_gathering_tier.sql` — table exists; RLS: organiser SELECT own, anon SELECT active for discoverable; no client mutations.
- [ ] `<ts>_fn_initiate_ticket_purchase.sql` — RPC creates PAYMENT_PENDING ticket with server-side price; emits PaymentIntentCreated; REVOKE from PUBLIC+anon; GRANT to authenticated.
- [ ] `supabase/functions/flutterwave-webhook/index.ts` — validates Flutterwave signature; transitions PAYMENT_PENDING→ISSUED on success; idempotent; emits PaymentIntentVerified + TicketPurchased.
- [ ] `issue_ticket` direct-to-ISSUED path clearly deprecated or gated; existing tests still pass.
- [ ] All migrations apply cleanly in order via psql.
- [ ] Verification: PAYMENT_PENDING→ISSUED transition verified; double-webhook idempotency proven; invalid signature rejected.
- [ ] `zuka-security` review: PASS on webhook signature, PAYMENT_PENDING state transition, no wallet code.
- [ ] `zuka-reviewer` audit: PASS on ADR checks; confirms NPS Act 2020 posture respected.
- [ ] Non-regression: all three MVP proofs still pass.
- [ ] No out-of-scope tables or flows introduced (no wallet, no payout, no refund).
- [ ] All migrations committed with clear, forward-only messages.
- [ ] No secrets committed; Flutterwave secret hash in `.env` / Supabase secrets only.

Present the checklist filled in. Do not claim done with unchecked boxes.

---

## 5 · CONCLUSION GATE

Show the checklist, give a 4–6 line summary, and **ask me to confirm conclusion
explicitly.** Wait for "confirmed" / "blocked" / "more work" before writing
the next-session prompt.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

1. Set this file's `status:` to DONE (or BLOCKED); save at
   `docs/sessions/archive/S007-2026-06-30-payments-flutterwave.md`.
2. Append the S007 row to `docs/sessions/_INDEX.md`.
3. Copy `docs/sessions/_TEMPLATE.md` → fill for **S008**, whose task is:
   *"Gathering tier admin + discovery enhancements — `create_tier` RPC so
   organisers can set up ticket pricing, update `discovery_feed` to return tier
   pricing alongside gathering data, and add PostGIS proximity sort to the feed.
   Prove via verification tests that discovery returns tier data and geo-sorted
   results. This unblocks the 3-tap checkout UI needing price data and the
   City Pulse map needing proximity."*
   Set `session_id: S008`, `parent_session: S007`, today's date, tight scope.
   Save as `docs/sessions/archive/S008-<date>-discovery-tiers-geo.md`.
4. `cp` that file to `docs/sessions/NEXT.md`.
5. Commit the session records + next prompt (forward-only, clear message).

---

## 7 · HAND-OFF SUMMARY (print last, then stop)

```
SESSION S007 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       SESSION S008 — "discovery-tiers-geo" → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: <anything S008 must know>
```

Then stop. Do not begin S008 in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
