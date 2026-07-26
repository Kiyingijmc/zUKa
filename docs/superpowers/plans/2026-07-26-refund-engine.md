# ZUKA Refund Engine — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the ZUKA-side refund engine for ADR-026 Alt-A (organiser-direct split) under posture X — buyer always made whole, ZUKA fronts via Flutterwave's main-wallet fallback, the fronted shortfall becomes an organiser→ZUKA receivable on the VS commission-debt rails.

**Architecture:** A trigger-agnostic Postgres state machine over `ticket` + an append-only, penny-balancing `ticket_refund_ledger`; a single `queue_ticket_refund` entry point (T1/T2/T3 call it); reversal via an Outbox-delivered Edge Function (deferred phase); FW-confirmed transitions to `REFUNDED`, anomalies quarantined to `REFUND_HELD`; ZUKA-fronted amounts opened as a receivable via `commission_debt_ledger`/`settle_commission_debt`.

**Tech Stack:** Supabase Postgres (SECURITY DEFINER RPCs, RLS, pgTAP), pgmq + Outbox, Flutterwave (deferred phases), pg_cron.

**Source spec:** `docs/superpowers/specs/2026-07-26-zuka-refund-engine-design.md` (posture X, §15).

## Global Constraints

- Money in **UGX integer minor units** (SOUL). Never floats.
- **Append-only** event store (ADR-015): corrections append; no UPDATE/DELETE on `domain_events`. The refund ledger is append-only too.
- **Revocation is human** (ADR-014): `REFUND_HELD` is resolved by a person, never auto-force-closed.
- **Forward-only migrations.** No rollback migrations.
- **ADR-027 hook order:** commit the pgTAP suite BEFORE the migration; every new fn gets a full `REVOKE … FROM PUBLIC, anon, authenticated` (+ service_role unless it is the grantee); every new table gets `REVOKE ALL … FROM anon, authenticated, service_role` + RLS enable+force default-deny (the auto-grant trap).
- **Amount integrity:** every refund amount is re-derived server-side from the `PaymentIntentVerified` `domain_events` row for the ticket's `tx_ref` — NEVER from client/organiser input.
- **No client money movement:** all money/state fns are `service_role` (or organiser-scoped for *authorise*-only), never buyer-callable.
- **Concurrency:** state transitions take `FOR UPDATE` on the ticket row + `pg_advisory_xact_lock` keyed on the ticket (s018 pattern).
- **Local DB caveat:** never `supabase db reset` on this machine (WSL2 death-spiral); apply migrations + run `.sql` suites directly.

---

## Phase decomposition

| Phase | Scope | Gate |
|---|---|---|
| **R1** | FW-independent core: refund ledger + state machine + `queue_ticket_refund` + `hold_ticket_refund` + ledger-writing settle transition + organiser→ZUKA receivable + pgTAP | build-eligible now (planned in full below) |
| **R2** | Reversal Edge Function (calls FW refund) + Outbox/pgmq exactly-once delivery + settlement-timing routing | **BLOCKED** — needs written FW confirmation of §14 items 1,2,4 + S084 landed |
| **R3** | Trigger wiring: T1 re-plumb `confirm_ticket_payment`; T2 `cancel_gathering` fan-out; T3 `authorise_ticket_refund` | needs R1 + the organiser-facing surfaces (separate sessions) |
| **R4** | Chargeback/dispute webhook ingestion + three-way reconciliation `pg_cron` sweep | **BLOCKED** — needs FW to ENABLE refund+chargeback webhooks + confirm payload shapes (§14 item 3) |

Each phase is its own executable plan. Only **R1** is detailed to bite-sized granularity here; R2–R4 are scoped with their contracts + gates and get their own plan documents once unblocked. R1 produces working, pgTAP-proven software on its own (the reversal result is injected by a `service_role` caller in tests; R2 supplies it in production).

---

## R1 — FW-independent core

### File structure

- `supabase/migrations/<ts>_ticket_status_refund_held.sql` — add `REFUND_HELD` to the ticket status CHECK.
- `supabase/migrations/<ts>_ticket_refund_ledger.sql` — the append-only balancing ledger table.
- `supabase/migrations/<ts>_fn_queue_ticket_refund.sql` — the single entry point.
- `supabase/migrations/<ts>_fn_hold_ticket_refund.sql` — quarantine transition.
- `supabase/migrations/<ts>_fn_settle_ticket_refund.sql` — FW-confirmed → `REFUNDED` + ledger write + organiser→ZUKA receivable (supersedes/extends `mark_ticket_refund_executed`).
- `supabase/tests/<sNNN>_refund_engine_core.sql` — the pgTAP suite (committed FIRST).

Existing objects reused: `ticket` status machine (`REFUND_QUEUED`/`REFUNDED` already exist, `20260713100000`), `domain_events`, `commission_debt_ledger` + `settle_commission_debt` (VS rails), `PaymentIntentVerified` event (amount source).

### Task 1: pgTAP suite skeleton + REFUND_HELD status

**Files:**
- Create: `supabase/tests/<sNNN>_refund_engine_core.sql`
- Create: `supabase/migrations/<ts>_ticket_status_refund_held.sql`

**Interfaces:**
- Produces: ticket status value `REFUND_HELD`.

- [ ] **Step 1: Write the failing test** — assert `REFUND_HELD` is an accepted status.

```sql
-- <sNNN>_refund_engine_core.sql  (BEGIN … ROLLBACK; ON_ERROR_STOP on)
DO $$
BEGIN
    UPDATE public.ticket SET status='REFUND_HELD' WHERE id = (SELECT id FROM public.ticket LIMIT 1);
EXCEPTION WHEN check_violation THEN
    RAISE EXCEPTION '[1] FAIL: REFUND_HELD not an accepted ticket status';
END $$;
```

- [ ] **Step 2: Run it, verify it FAILS** (`REFUND_HELD` rejected by the CHECK).
Run: `psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/<sNNN>_refund_engine_core.sql`
Expected: FAIL `[1]`.

- [ ] **Step 3: Commit the suite first (ADR-027 order).**
```bash
git add supabase/tests/<sNNN>_refund_engine_core.sql && git commit -m "test(refund-engine): R1 core suite skeleton"
```

- [ ] **Step 4: Write the migration** — forward-only CHECK widening (copy the full status list from `20260713100000_ticket_status_refund_queued.sql`, add `'REFUND_HELD'`).

```sql
ALTER TABLE public.ticket DROP CONSTRAINT ticket_status_check;
ALTER TABLE public.ticket ADD CONSTRAINT ticket_status_check CHECK (status IN (
  'AVAILABLE','PAYMENT_PENDING','ISSUED','CHECKED_IN','FAILED','GIFT_INITIATED',
  'GIFT_PENDING','ACCEPTED','REJECTED','EXPIRED','TRANSFERRING',
  'REFUND_QUEUED','REFUNDED','REFUND_HELD','REVOKED'));
```

- [ ] **Step 5: Apply + re-run the suite, verify `[1]` PASSES.** Commit the migration.

### Task 2: `ticket_refund_ledger` (append-only, penny-balancing)

**Files:**
- Modify: `supabase/tests/<sNNN>_refund_engine_core.sql`
- Create: `supabase/migrations/<ts>_ticket_refund_ledger.sql`

**Interfaces:**
- Produces: table `public.ticket_refund_ledger(id, ticket_id, tx_ref, buyer_refunded_ugx, organiser_debited_ugx, zuka_fee_returned_ugx, flutterwave_fee_kept_ugx, zuka_fronted_ugx, refund_ref, recorded_at)`; a `BEFORE INSERT` balance trigger that raises `check_violation` unless `buyer_refunded_ugx = organiser_debited_ugx + zuka_fee_returned_ugx + flutterwave_fee_kept_ugx`.

- [ ] **Step 1: Write failing tests** — (a) an unbalanced row is rejected; (b) a balanced row inserts; (c) no client role can SELECT/INSERT (effective ACL).

```sql
-- [2a] unbalanced rejected
DO $$ BEGIN
  INSERT INTO public.ticket_refund_ledger
    (ticket_id, tx_ref, buyer_refunded_ugx, organiser_debited_ugx, zuka_fee_returned_ugx, flutterwave_fee_kept_ugx, zuka_fronted_ugx, refund_ref)
  VALUES (gen_random_uuid(),'ZKA-T-X',10000, 5000, 1000, 1000, 0,'r1'); -- 7000 != 10000
  RAISE EXCEPTION '[2a] FAIL: unbalanced ledger row accepted';
EXCEPTION WHEN check_violation THEN NULL; END $$;
-- [2c] ACL
DO $$ BEGIN
  IF has_table_privilege('authenticated','public.ticket_refund_ledger','SELECT')
     OR has_table_privilege('anon','public.ticket_refund_ledger','INSERT') THEN
    RAISE EXCEPTION '[2c] FAIL: refund ledger reachable by a client role';
  END IF;
END $$;
```

- [ ] **Step 2: Run, verify FAIL** (table absent). 
- [ ] **Step 3: Write the migration** — table + balance trigger + `REVOKE ALL FROM anon, authenticated, service_role` + RLS enable+force, no policy; index on `(ticket_id)` and `(tx_ref)`. Append-only: no UPDATE/DELETE grant.
- [ ] **Step 4: Apply, re-run, verify `[2a]`/`[2b]`/`[2c]` PASS.**
- [ ] **Step 5: Commit** (suite change committed before the migration, then the migration).

### Task 3: `queue_ticket_refund` (single entry point)

**Files:**
- Modify: `supabase/tests/<sNNN>_refund_engine_core.sql`
- Create: `supabase/migrations/<ts>_fn_queue_ticket_refund.sql`

**Interfaces:**
- Produces: `queue_ticket_refund(p_ticket_id UUID, p_reason TEXT, p_actor TEXT) RETURNS TABLE(ticket_id UUID, status TEXT)`. `SECURITY DEFINER`, `service_role` (T2/T3 callers pass organiser context they already validated). Guards: ticket is `ISSUED` or terminal-race `PAYMENT_PENDING`, not `CHECKED_IN`/already in a refund state → else no-op/raise. `FOR UPDATE` + advisory lock. Sets `REFUND_QUEUED`, emits `PaidTicketRefundQueued` (event LAST, by-reference payload).

- [ ] **Step 1: Write failing tests** — (a) an `ISSUED` ticket → `REFUND_QUEUED` + exactly one `PaidTicketRefundQueued`; (b) a `CHECKED_IN` ticket is refused (`check_violation`); (c) double-call is idempotent (second call sees `REFUND_QUEUED`, writes no second event); (d) `anon`/`authenticated` EXECUTE = false.

```sql
-- [3a]
SET LOCAL ROLE service_role;
DO $$ DECLARE st TEXT; n INT;
BEGIN
  SELECT status INTO st FROM public.queue_ticket_refund('<issued_ticket>','organiser_cancel','svc');
  IF st <> 'REFUND_QUEUED' THEN RAISE EXCEPTION '[3a] FAIL: status=%', st; END IF;
  SELECT count(*) INTO n FROM public.domain_events
   WHERE aggregate_id='<issued_ticket>' AND event_type='PaidTicketRefundQueued';
  IF n <> 1 THEN RAISE EXCEPTION '[3a] FAIL: % queued events', n; END IF;
END $$;
```

- [ ] **Step 2: Run, verify FAIL.**
- [ ] **Step 3: Write the migration** (RPC + full REVOKE/GRANT service_role). Model the guard + event-LAST + lock ordering on `20260714090000_fn_confirm_ticket_payment…terminal_guard.sql`.
- [ ] **Step 4: Apply, re-run, `[3a]`–`[3d]` PASS.**
- [ ] **Step 5: Commit** (suite → migration).

### Task 4: `settle_ticket_refund` — FW-confirmed → REFUNDED + ledger + receivable

**Files:**
- Modify: `supabase/tests/<sNNN>_refund_engine_core.sql`
- Create: `supabase/migrations/<ts>_fn_settle_ticket_refund.sql`

**Interfaces:**
- Consumes: `commission_debt_ledger` + `settle_commission_debt` (VS rails, unchanged); the ticket's charged amount from `PaymentIntentVerified`.
- Produces: `settle_ticket_refund(p_ticket_id UUID, p_refund_ref TEXT, p_organiser_debited_ugx BIGINT, p_zuka_fee_returned_ugx BIGINT, p_flutterwave_fee_kept_ugx BIGINT, p_zuka_fronted_ugx BIGINT) RETURNS TABLE(ticket_id UUID, status TEXT)`. `service_role`. Re-derives `buyer_refunded_ugx` from the event store (NOT a param); requires ticket `REFUND_QUEUED` (`FOR UPDATE` + advisory lock; exactly-once — a second call sees `REFUNDED` and no-ops); writes the balancing `ticket_refund_ledger` row (unbalanced → the trigger raises → caller quarantines via `hold_ticket_refund`); if `p_zuka_fronted_ugx > 0`, opens the organiser→ZUKA receivable via a `commission_debt_ledger` accrual; sets `REFUNDED`; emits `TicketRefundExecuted` (LAST).

- [ ] **Step 1: Write failing tests** — (a) queued ticket + balanced legs → `REFUNDED` + one ledger row + one `TicketRefundExecuted`; (b) `p_zuka_fronted_ugx>0` → a `commission_debt_ledger` accrual of exactly that amount appears for the organiser; (c) amount re-derived from event store: passing legs that don't sum to the *event-store* face → `check_violation` (via the balance trigger), ticket NOT moved to REFUNDED; (d) exactly-once: two concurrent calls → one REFUNDED, one no-op (s018 two-psql harness); (e) a non-`REFUND_QUEUED` ticket is refused.

```sql
-- [4b] fronted → receivable
SET LOCAL ROLE service_role;
DO $$ DECLARE before BIGINT; after BIGINT;
BEGIN
  SELECT COALESCE(SUM(CASE WHEN entry_type='accrual' THEN amount_ugx ELSE -amount_ugx END),0)
    INTO before FROM public.commission_debt_ledger WHERE vendor_company_id='<organiser_receivable_key>';
  PERFORM public.settle_ticket_refund('<queued_ticket>','r-9', 8000, 500, 1500, 8000); -- fronted 8000
  SELECT COALESCE(SUM(CASE WHEN entry_type='accrual' THEN amount_ugx ELSE -amount_ugx END),0)
    INTO after FROM public.commission_debt_ledger WHERE vendor_company_id='<organiser_receivable_key>';
  IF after - before <> 8000 THEN RAISE EXCEPTION '[4b] FAIL: receivable delta=%', after-before; END IF;
END $$;
```

- [ ] **Step 2: Run, verify FAIL.**
- [ ] **Step 3: Write the migration.** NOTE the open design point for R1 review: the receivable key — organiser identity vs the VS `vendor_company` keying — must be reconciled with how organisers map onto the commission-debt rails (organisers are `person`/`gathering.organiser_id`; VS debt is `vendor_company`-keyed). If they don't share a key, R1 adds a thin `organiser_refund_receivable` ledger mirroring the VS shape rather than overloading `commission_debt_ledger`. Resolve at R1 kickoff against the live schema; do not assume.
- [ ] **Step 4: Apply, re-run, `[4a]`–`[4e]` PASS.**
- [ ] **Step 5: Commit.**

### Task 5: `hold_ticket_refund` (REFUND_HELD quarantine)

**Files:**
- Modify: `supabase/tests/<sNNN>_refund_engine_core.sql`
- Create: `supabase/migrations/<ts>_fn_hold_ticket_refund.sql`

**Interfaces:**
- Produces: `hold_ticket_refund(p_ticket_id UUID, p_reason TEXT) RETURNS TABLE(ticket_id UUID, status TEXT)`. `service_role`. Moves any non-terminal refund state → `REFUND_HELD`, emits `TicketRefundHeld` (LAST). No auto-exit — a human resolves (ADR-014); resolution transitions (`REFUND_HELD`→`REFUNDED`/`REFUND_QUEUED`) are a separate human-authorised RPC left to R1 review.

- [ ] **Step 1: Write failing test** — a `REFUND_QUEUED` ticket → `hold_ticket_refund` → `REFUND_HELD` + one `TicketRefundHeld`; `settle_ticket_refund` on a `REFUND_HELD` ticket is refused.
- [ ] **Step 2: Run, verify FAIL.**
- [ ] **Step 3: Write the migration** (RPC + full REVOKE/GRANT service_role).
- [ ] **Step 4: Apply, re-run PASS.**
- [ ] **Step 5: Commit.** Then run the FULL suite + a clean-apply (CI oracle) to confirm no grant drift.

### R1 exit criteria
- `<sNNN>_refund_engine_core.sql` green: `REFUND_HELD` status; ledger balances or rejects; `queue_ticket_refund` guards + idempotent + single event; `settle_ticket_refund` re-derives amount, exactly-once, opens the receivable when fronted; `hold_ticket_refund` quarantine.
- `zuka-security` review (money surface): ACLs (effective, not REVOKE-text), event-store cleanliness, receivable-key correctness, no client money path.
- Dark/unmerged — R1 is inert without R2 (nothing calls `settle_ticket_refund` in production yet) and does not clear the paid flag.

---

## R2 — Reversal Edge Function (BLOCKED: written FW confirmation of §14 items 1,2,4 + S084 landed)

Scope (contracts, not yet bite-sized — the FW request/response shape is UNVERIFIED and must not be fabricated):
- Edge Function `refund-flutterwave-payment` — the ONLY component that calls FW's refund endpoint (RPCs can't do outbound HTTPS). Input: ticket_id + the original `tx_ref`. Reads FW's refund result (which leg FW debited, whether the main-wallet fallback fired = `zuka_fronted`), then calls `settle_ticket_refund` (R1) with the reconciled legs, or `hold_ticket_refund` on ambiguity.
- Delivered via the existing **Outbox + pgmq** pattern for exactly-once even across a crash (design §7.3).
- Settlement-timing-aware routing (§7.1) — narrow window (Uganda MoMo instant); default assume fronting.
- Secret hygiene: `FLW_SECRET_KEY` env-only, never logged/echoed (mirror `initiate-flutterwave-payment`).
- **Un-gate prerequisites:** FW support confirms (1) split-txn refund debit + main-wallet fallback, (2) settlement timing/knob, (4) fee-return + which leg; and v3-vs-v4 endpoint/field names for ZUKA's actual account.

## R3 — Trigger wiring (needs R1; organiser surfaces are separate sessions)

- **T1:** re-plumb the `confirm_ticket_payment` terminal-guard so its existing `REFUND_QUEUED` now expects the R2 engine (not ZUKA-custody discharge). Re-plumb only; the guard already sets the state.
- **T2:** `cancel_gathering` (organiser-bound) fans out one **independent** `queue_ticket_refund` per sold ticket — fault-isolated (design §6.6): one ticket's failure never blocks the others.
- **T3:** `authorise_ticket_refund` (organiser-bound) → per-ticket `queue_ticket_refund`.

## R4 — Chargeback + reconciliation (BLOCKED: FW must ENABLE webhooks + confirm payloads — §14 item 3)

- Ingest FW **refund** and **chargeback** webhooks (distinct events) into `ticket_refund_ledger`; a chargeback on a split txn debits ZUKA's main wallet → reconcile against ZUKA-main-wallet debits, not the organiser leg.
- Three-way `pg_cron` reconciliation: ledger ↔ FW settlement report ↔ `domain_events`; drift → `REFUND_HELD` + alert.
- **Un-gate prerequisite:** FW enables refund+chargeback webhooks for the account and confirms payload field names.

---

## Self-review notes
- **Spec coverage:** §3 state machine → Tasks 1,3,5; §5 ledger → Task 2,4; §6 invariants → exactly-once (4d), amount-integrity (4c), never-lost (queue→settle/hold), no-client-money (ACL tests); §15 posture X receivable → Task 4b; §7 pro-features → R2/R4 (gated); §11 security → REVOKE/RLS every task; §12 testing → the suite.
- **Deferred, not placeholdered:** R2/R4 FW code is *scoped by contract + explicitly gated*, not stubbed with fake values — a deliberate choice under the money-safety discipline, logged here rather than fabricated.
- **Open R1 design point** flagged in Task 4 Step 3 (organiser↔VS receivable keying) — resolve against live schema at kickoff.
