# VS-2 — Vendor Commission Settlement Front-Half (Channel A) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a vendor pay their outstanding commission balance and have ZUKA auto-detect it — wire the missing FRONT half of the commission loop so a "Settle now" payment lands on the already-armed `settle_commission_debt` via the Flutterwave webhook.

**Architecture:** A vendor-fee-settlement *intent* (keyed by a `ZKA-VFS-` tx_ref, server-derived amount) mirrors the existing ticket-purchase pattern. The webhook branches by tx_ref prefix: `ZKA-VFS-*` → a new `complete_vendor_fee_settlement` RPC (which calls `settle_commission_debt`); everything else → the unchanged `confirm_ticket_payment` path. **All routing/settlement logic lives in pgTAP-testable RPCs**; the Deno edge-function and webhook changes are thin glue (Deno is not executable in this environment — see Global Constraints).

**Tech Stack:** Supabase/PostgreSQL forward-only migrations + pgTAP-style `.sql` suites (psql); Deno Edge Functions (Flutterwave v3); Flutterwave hosted checkout.

## Global Constraints

- **DARK BUILD (money-domain, counsel-gated).** Build and test **locally** only. Do **NOT** deploy and do **NOT** merge to main until counsel clearance (`vendor-settlement-counsel-dppa-clearance`, matters CL-NPS-03/04 in the dossier) and a `zuka-security` review. Nothing is client-wired here.
- **Money posture (NPS Act 2020, ADR-026):** a fee-settlement charge collects **ZUKA's own B2B receivable** to ZUKA's main merchant account. It MUST POST to Flutterwave with **no `subaccounts` key**. Never route it to an organiser subaccount. Keep the S068 collection-side vendor-exclusion trip-wire intact.
- **`settle_commission_debt(UUID, TEXT, BIGINT)` is UNCHANGED.** It is the proof-gated terminal: it asserts the confirmed amount ≥ outstanding, records the `payment_ref` (= tx_ref), flips `fee_cleared`, emits `VendorCompanyUnlocked`, and is idempotent/replay-safe on `payment_ref`. Do not modify it.
- **Server-derived amount only.** The settlement amount is computed server-side from `commission_debt_ledger` at initiation and re-checked at completion. Never trust a client-supplied amount (mirrors the ticket flow's server-derived price).
- **tx_ref scheme:** fee-settlement tx_refs are `'ZKA-VFS-' || upper(replace(gen_random_uuid()::text,'-',''))`. Ticket tx_refs are `'ZKA-' || <hex>` (no second `-`), so `startsWith('ZKA-VFS-')` is an unambiguous, collision-free discriminator.
- **Supabase default-ACL trap (VS-1 lesson):** a new table gets client grants at CREATE even with no GRANT written; RLS does not remove the privilege. Every new table here MUST `REVOKE ALL … FROM anon, authenticated` in the same migration. Every new function MUST `REVOKE EXECUTE … FROM PUBLIC, anon, authenticated, service_role` then `GRANT` only the intended role. Assert effective ACLs in the suite. See `project_supabase_auto_grant`.
- **ADR-027 pre-commit hook:** a new function needs either a test on disk or a full REVOKE at commit time — **commit the pgTAP suite before/with the RPC migration**. A hook-rejected commit leaves files staged; run `git status --short` before any amend. See `project_zuka_migration_hook_test_or_revoke`.
- **Deno is NOT installed here and CI runs no Deno tests** (`ci-runs-no-deno-tests-github` open). The edge-function + webhook `.ts` changes **cannot be executed or unit-run locally**. They are kept thin; a Deno **static-source trip-wire** (the S068 pattern) guards them, and the CI-Deno gap is registered. All real logic is in the RPCs, pgTAP-proven.
- **Forward-only migrations.** No rollback files.
- **Scope:** Channel A only ("Settle now"). Channel B (bundle credential-fee + balance in one charge) is DEFERRED to VS-2b — its one-tx_ref-two-obligations idempotency is a separate `zuka-security` item (spec §3.2, open-Q1).

---

### Task 0: Pre-flight — collision check + worktree

**Files:** none (setup)

- [ ] **Step 1: Confirm free slots**

Run:
```bash
cd /home/kiyingijmc/zuka
ls supabase/tests/ | grep -oE '^s[0-9]+' | sort -u | tail -3
ls supabase/migrations/ | tail -3
git branch -a | grep -E 'session/(VS|S08|F03)' ; ls .claude/worktrees/ 2>/dev/null
```
This plan uses migration prefix `20260724120000..1` and suite `s081` — bump if the check shows either taken (parallel sessions are active). Keep the two migration files contiguous.

- [ ] **Step 2: Worktree**

```bash
git worktree add .claude/worktrees/VS-2 -b session/VS-2
```
Record the base commit (`git -C .claude/worktrees/VS-2 rev-parse HEAD`) for the review diff. Do all work in the worktree; use `git -C .claude/worktrees/VS-2 …`.

---

### Task 1: Settlement-intent table + owner-bound initiation RPC

**Files:**
- Create: `supabase/migrations/20260724120000_vendor_fee_settlement_intent.sql`

**Interfaces:**
- Consumes: `vendor_company(id, owner_person_id)`, `person(id, auth_user_id)`, `commission_debt_ledger(vendor_company_id, entry_type, amount_ugx)`, `_vendor_company_ids_owned_by_caller()`.
- Produces: table `vendor_fee_settlement_intent`; RPC `initiate_vendor_fee_settlement(p_company_id UUID) RETURNS TABLE(tx_ref TEXT, amount_ugx BIGINT)`.

- [ ] **Step 1: Write the migration**

Create `supabase/migrations/20260724120000_vendor_fee_settlement_intent.sql`:
```sql
-- Migration: vendor_fee_settlement_intent
-- Session: VS-2 (vendor-commission-settle-fronthalf) — Channel A.
-- Parent: latest at build time.
--
-- Capability: the ZUKA-side registry for a "Settle now" commission payment.
--   Mirrors the ticket-purchase pattern (a PAYMENT_PENDING row + a server-minted
--   tx_ref) but for ZUKA's OWN B2B receivable — the commission_debt_ledger
--   balance. The webhook resolves a ZKA-VFS-* tx_ref against this table and calls
--   settle_commission_debt (next migration's complete_* RPC). Money posture:
--   records ZUKA<-vendor B2B settlement only; never buyer->vendor money.
-- Authority: spec 2026-07-23-vendor-commission-settlement-antidodge-design.md §3.2
--   (Channel A). ADR-026 (no subaccounts on ZUKA's own receivable). ADR-015.
-- Forward-only. No rollback migration.

CREATE TABLE IF NOT EXISTS public.vendor_fee_settlement_intent (
    tx_ref            TEXT        NOT NULL,
    vendor_company_id UUID        NOT NULL REFERENCES public.vendor_company(id) ON DELETE RESTRICT,
    amount_ugx        BIGINT      NOT NULL,
    status            TEXT        NOT NULL DEFAULT 'PENDING',
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    settled_at        TIMESTAMPTZ,
    CONSTRAINT vendor_fee_settlement_intent_pkey PRIMARY KEY (tx_ref),
    CONSTRAINT vendor_fee_settlement_intent_status_chk
        CHECK (status IN ('PENDING', 'SETTLED', 'FAILED')),
    CONSTRAINT vendor_fee_settlement_intent_amount_chk CHECK (amount_ugx > 0),
    CONSTRAINT vendor_fee_settlement_intent_txref_prefix_chk
        CHECK (tx_ref LIKE 'ZKA-VFS-%')
);

CREATE INDEX vendor_fee_settlement_intent_company_idx
    ON public.vendor_fee_settlement_intent (vendor_company_id);

-- Default-ACL trap (VS-1 lesson): revoke the auto-granted client privileges.
REVOKE ALL ON TABLE public.vendor_fee_settlement_intent FROM anon, authenticated;

ALTER TABLE public.vendor_fee_settlement_intent ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_fee_settlement_intent FORCE  ROW LEVEL SECURITY;

-- Owner-only read (defense-in-depth; no client grant, reads go via the edge fn
-- as service_role). Mirrors commission_debt_ledger's owner-only posture.
CREATE POLICY vendor_fee_settlement_intent_select_owner
    ON public.vendor_fee_settlement_intent
    FOR SELECT TO authenticated
    USING (vendor_company_id IN (SELECT public._vendor_company_ids_owned_by_caller()));

-- Initiation RPC: owner-bound, server-derives the outstanding balance, mints the
-- ZKA-VFS- tx_ref, records a PENDING intent. Client calls this (like
-- initiate_ticket_purchase), then hands the tx_ref to the edge function.
CREATE OR REPLACE FUNCTION public.initiate_vendor_fee_settlement(
    p_company_id UUID
)
RETURNS TABLE (tx_ref TEXT, amount_ugx BIGINT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_person_id     UUID;
    v_outstanding   BIGINT;
    v_tx_ref        TEXT;
BEGIN
    SELECT p.id INTO v_person_id
      FROM public.person p WHERE p.auth_user_id = auth.uid();
    IF NOT FOUND THEN
        RAISE EXCEPTION 'no Person for caller' USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Owner binding + serialize against concurrent settle/accrual.
    PERFORM 1 FROM public.vendor_company vc
      WHERE vc.id = p_company_id AND vc.owner_person_id = v_person_id
      FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'caller does not own vendor_company %', p_company_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT COALESCE(SUM(CASE WHEN cdl.entry_type = 'accrual'
                             THEN cdl.amount_ugx ELSE -cdl.amount_ugx END), 0)
      INTO v_outstanding
      FROM public.commission_debt_ledger cdl
     WHERE cdl.vendor_company_id = p_company_id;

    IF v_outstanding <= 0 THEN
        RAISE EXCEPTION 'no outstanding commission balance to settle for %', p_company_id
            USING ERRCODE = 'no_data_found';
    END IF;

    v_tx_ref := 'ZKA-VFS-' || upper(replace(gen_random_uuid()::text, '-', ''));

    INSERT INTO public.vendor_fee_settlement_intent (tx_ref, vendor_company_id, amount_ugx)
    VALUES (v_tx_ref, p_company_id, v_outstanding);

    RETURN QUERY SELECT v_tx_ref, v_outstanding;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.initiate_vendor_fee_settlement(UUID)
    FROM PUBLIC, anon, service_role;
GRANT  EXECUTE ON FUNCTION public.initiate_vendor_fee_settlement(UUID)
    TO authenticated;
```

- [ ] **Step 2: Apply + smoke test**

```bash
DB="postgresql://postgres:postgres@127.0.0.1:54322/postgres"
psql "$DB" -tAc 'SELECT 1' >/dev/null
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/migrations/20260724120000_vendor_fee_settlement_intent.sql
psql "$DB" -c "SELECT has_table_privilege('authenticated','public.vendor_fee_settlement_intent','SELECT') AS leaked;"
```
Expected: applies clean; `leaked = f`.

- [ ] **Step 3: Commit** (the suite in Task 4 must exist before the RPC-bearing migration in Task 2 commits — this table migration's only function is `initiate_vendor_fee_settlement`, which is authenticated-facing, so the hook needs its test. Commit order: Task 4 suite lands first. See Task 4 note.)

Defer the commit of this file until after the Task 4 suite file exists on disk, then:
```bash
git add supabase/migrations/20260724120000_vendor_fee_settlement_intent.sql
git commit -m "feat(VS-2): vendor_fee_settlement_intent table + owner-bound initiate RPC"
```

---

### Task 2: Completion RPC (the webhook's settlement target)

**Files:**
- Create: `supabase/migrations/20260724120001_fn_complete_vendor_fee_settlement.sql`

**Interfaces:**
- Consumes: `vendor_fee_settlement_intent`, `settle_commission_debt(UUID, TEXT, BIGINT)`.
- Produces: `complete_vendor_fee_settlement(p_tx_ref TEXT, p_flw_tx_id TEXT, p_status TEXT, p_amount_ugx BIGINT, p_currency TEXT) RETURNS TABLE(status TEXT)` — returns one of `SETTLED | MISMATCH | FAILED | NOT_FOUND`.

- [ ] **Step 1: Write the migration**

Create `supabase/migrations/20260724120001_fn_complete_vendor_fee_settlement.sql`:
```sql
-- Migration: fn_complete_vendor_fee_settlement
-- Session: VS-2 (Channel A). Parent: 20260724120000_vendor_fee_settlement_intent.sql
--
-- The webhook's settlement target for a ZKA-VFS-* tx_ref. Encapsulates ALL
-- routing/verification/settlement logic in the DB (pgTAP-testable) so the Deno
-- webhook change stays a one-line RPC swap (Deno is not executable in CI/local).
-- Mirrors confirm_ticket_payment's return contract (SETTLED/MISMATCH/FAILED).
-- service_role-only (the webhook calls it with the service-role client).
-- Idempotent: settle_commission_debt is replay-safe on payment_ref (=tx_ref),
-- and an already-SETTLED intent short-circuits.
-- Authority: spec §3.2 Channel A. settle_commission_debt UNCHANGED (R018-F1 proof).
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.complete_vendor_fee_settlement(
    p_tx_ref     TEXT,
    p_flw_tx_id  TEXT,
    p_status     TEXT,
    p_amount_ugx BIGINT,
    p_currency   TEXT
)
RETURNS TABLE (status TEXT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_company_id  UUID;
    v_expected    BIGINT;
    v_intent_stat TEXT;
BEGIN
    SELECT vfsi.vendor_company_id, vfsi.amount_ugx, vfsi.status
      INTO v_company_id, v_expected, v_intent_stat
      FROM public.vendor_fee_settlement_intent vfsi
     WHERE vfsi.tx_ref = p_tx_ref
     FOR UPDATE;

    IF NOT FOUND THEN
        RETURN QUERY SELECT 'NOT_FOUND'::TEXT;
        RETURN;
    END IF;

    -- Idempotent replay of an already-completed settlement.
    IF v_intent_stat = 'SETTLED' THEN
        RETURN QUERY SELECT 'SETTLED'::TEXT;
        RETURN;
    END IF;

    -- Provider says not successful, or wrong currency → record FAILED, no settle.
    IF p_status <> 'successful' OR p_currency <> 'UGX' THEN
        UPDATE public.vendor_fee_settlement_intent
           SET status = 'FAILED'
         WHERE tx_ref = p_tx_ref AND status = 'PENDING';
        RETURN QUERY SELECT 'FAILED'::TEXT;
        RETURN;
    END IF;

    -- The paid amount must equal the amount we quoted at initiation. A mismatch
    -- is held (not settled) for human review — money may have moved (ADR-014).
    IF p_amount_ugx <> v_expected THEN
        RETURN QUERY SELECT 'MISMATCH'::TEXT;
        RETURN;
    END IF;

    -- Settle. settle_commission_debt asserts p_amount_ugx >= CURRENT outstanding;
    -- if the balance grew since initiation it raises check_violation → we hold
    -- (MISMATCH) rather than clear a now-insufficient payment. Never settles on
    -- proof failure. Replay-safe on payment_ref.
    BEGIN
        PERFORM public.settle_commission_debt(v_company_id, p_tx_ref, p_amount_ugx);
    EXCEPTION WHEN check_violation THEN
        RETURN QUERY SELECT 'MISMATCH'::TEXT;
        RETURN;
    END;

    UPDATE public.vendor_fee_settlement_intent
       SET status = 'SETTLED', settled_at = now()
     WHERE tx_ref = p_tx_ref;

    RETURN QUERY SELECT 'SETTLED'::TEXT;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.complete_vendor_fee_settlement(TEXT, TEXT, TEXT, BIGINT, TEXT)
    FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.complete_vendor_fee_settlement(TEXT, TEXT, TEXT, BIGINT, TEXT)
    TO service_role;
```

- [ ] **Step 2: Apply + verify ACL**

```bash
DB="postgresql://postgres:postgres@127.0.0.1:54322/postgres"
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/migrations/20260724120001_fn_complete_vendor_fee_settlement.sql
psql "$DB" -tAc "SELECT has_function_privilege('anon','public.complete_vendor_fee_settlement(text,text,text,bigint,text)','EXECUTE') AS anon,
 has_function_privilege('authenticated','public.complete_vendor_fee_settlement(text,text,text,bigint,text)','EXECUTE') AS auth,
 has_function_privilege('service_role','public.complete_vendor_fee_settlement(text,text,text,bigint,text)','EXECUTE') AS svc;"
```
Expected: `anon=f auth=f svc=t`.

- [ ] **Step 3: Commit** (after the Task 4 suite exists on disk — the hook needs the test for this service_role RPC too):
```bash
git add supabase/migrations/20260724120001_fn_complete_vendor_fee_settlement.sql
git commit -m "feat(VS-2): complete_vendor_fee_settlement RPC — webhook target routing to settle_commission_debt"
```

---

### Task 3: Edge function — `initiate-vendor-fee-payment` (Deno, not locally executable)

**Files:**
- Create: `supabase/functions/initiate-vendor-fee-payment/index.ts`
- Modify: `supabase/config.toml` (add the function's `verify_jwt = true` block)

**Interfaces:**
- Consumes: `vendor_fee_settlement_intent` (via service_role), Flutterwave `/v3/payments`.
- Produces: `POST { company_id }` → `{ link, tx_ref }` (hosted checkout URL for the vendor's outstanding balance).

- [ ] **Step 1: Write the edge function**

Start from `supabase/functions/initiate-flutterwave-payment/index.ts` (same auth/verify/POST shape) and adapt: instead of a `ticket_id`, the client posts `{ company_id }`; the function (a) verifies the caller owns the company, (b) calls `initiate_vendor_fee_settlement(company_id)` via service_role to mint the intent + get the server-derived amount + tx_ref, (c) POSTs to Flutterwave with **no `subaccounts` key** and `meta.purpose = 'vendor_fee_settlement'`. Create `supabase/functions/initiate-vendor-fee-payment/index.ts`:
```ts
// Edge Function: initiate-vendor-fee-payment
// Session: VS-2 (vendor-commission-settle-fronthalf) — Channel A "Settle now".
//
// Collects ZUKA's OWN B2B receivable (the vendor's outstanding commission
// balance) to ZUKA's main merchant account. ADR-026: this charge carries NO
// `subaccounts` key — it must NOT route to an organiser subaccount. Mirrors
// initiate-flutterwave-payment (auth, ownership re-check, Flutterwave v3 POST),
// but keyed to a vendor_fee_settlement_intent, not a ticket.
// verify_jwt = true (config.toml). DARK until counsel + zuka-security clear.
import { createClient } from "jsr:@supabase/supabase-js@2";

const FLW_SECRET_KEY = Deno.env.get("FLW_SECRET_KEY");
const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const FLW_CHECKOUT_REDIRECT_URL =
  Deno.env.get("FLW_CHECKOUT_REDIRECT_URL") ?? "https://zuka.app/checkout/return";

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "method_not_allowed" }), { status: 405 });
  }
  if (!FLW_SECRET_KEY) {
    console.error("FLW_SECRET_KEY not configured");
    return new Response(JSON.stringify({ error: "server_misconfigured" }), { status: 500 });
  }
  const bearerToken = req.headers.get("Authorization")?.replace(/^Bearer\s+/i, "");
  if (!bearerToken) {
    return new Response(JSON.stringify({ error: "unauthenticated" }), { status: 401 });
  }

  let company_id: string;
  try {
    const body = await req.json();
    company_id = body.company_id;
    if (!company_id) throw new Error("missing company_id");
  } catch {
    return new Response(JSON.stringify({ error: "invalid_request_body" }), { status: 400 });
  }

  const admin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);
  const { data: userData, error: userErr } = await admin.auth.getUser(bearerToken);
  if (userErr || !userData?.user) {
    return new Response(JSON.stringify({ error: "unauthenticated" }), { status: 401 });
  }
  const { data: personRow, error: personErr } = await admin
    .from("person").select("id").eq("auth_user_id", userData.user.id).single();
  if (personErr || !personRow) {
    return new Response(JSON.stringify({ error: "no_person_record" }), { status: 403 });
  }

  // Defense-in-depth ownership re-check (the RPC also owner-binds via auth.uid,
  // but the service_role client here has no auth.uid — verify explicitly).
  const { data: company, error: companyErr } = await admin
    .from("vendor_company").select("id, owner_person_id").eq("id", company_id).maybeSingle();
  if (companyErr || !company) {
    return new Response(JSON.stringify({ error: "company_not_found" }), { status: 404 });
  }
  if (company.owner_person_id !== personRow.id) {
    return new Response(JSON.stringify({ error: "forbidden" }), { status: 403 });
  }

  // Mint the intent + server-derived amount via a user-scoped call so the RPC's
  // own auth.uid owner-check also holds (belt-and-suspenders with the check above).
  const userClient = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
    global: { headers: { Authorization: `Bearer ${bearerToken}` } },
  });
  const { data: initRows, error: initErr } = await userClient
    .rpc("initiate_vendor_fee_settlement", { p_company_id: company_id });
  if (initErr) {
    console.error(`initiate_vendor_fee_settlement failed company=${company_id}: ${initErr.message}`);
    return new Response(JSON.stringify({ error: "cannot_initiate_settlement" }), { status: 409 });
  }
  const init = Array.isArray(initRows) ? initRows[0] : initRows;
  const tx_ref = init?.tx_ref;
  const amount = init?.amount_ugx;
  if (!tx_ref || !amount) {
    return new Response(JSON.stringify({ error: "no_outstanding_balance" }), { status: 409 });
  }

  const email = userData.user.email ?? `${personRow.id}@zuka.app`;
  const phone = userData.user.phone ?? "";

  // NO `subaccounts` key — ZUKA's own B2B receivable (ADR-026). The S068
  // collection-side trip-wire forbids attaching an organiser subaccount here.
  const flwRes = await fetch("https://api.flutterwave.com/v3/payments", {
    method: "POST",
    headers: { Authorization: `Bearer ${FLW_SECRET_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      tx_ref,
      amount,
      currency: "UGX",
      redirect_url: FLW_CHECKOUT_REDIRECT_URL,
      customer: { email, phonenumber: phone, name: email },
      payment_options: "mobilemoneyuganda,card",
      meta: { purpose: "vendor_fee_settlement", vendor_company_id: company_id, tx_ref },
    }),
  });
  if (!flwRes.ok) {
    console.error(`Flutterwave /v3/payments failed: status=${flwRes.status} tx_ref=${tx_ref}`);
    return new Response(JSON.stringify({ error: "flutterwave_request_failed" }), { status: 502 });
  }
  const flwJson = await flwRes.json();
  const link = flwJson?.data?.link;
  if (!link) {
    console.error(`Flutterwave response missing data.link tx_ref=${tx_ref}`);
    return new Response(JSON.stringify({ error: "flutterwave_unexpected_response" }), { status: 502 });
  }
  return new Response(JSON.stringify({ link, tx_ref }), {
    status: 200, headers: { "Content-Type": "application/json" },
  });
});
```

- [ ] **Step 2: Register the function in `supabase/config.toml`**

After the `[functions.initiate-flutterwave-payment]` block, add:
```toml
[functions.initiate-vendor-fee-payment]
verify_jwt = true
```

- [ ] **Step 3: Commit** (no local execution possible — Deno absent):
```bash
git add supabase/functions/initiate-vendor-fee-payment/index.ts supabase/config.toml
git commit -m "feat(VS-2): initiate-vendor-fee-payment edge fn (no-subaccounts, ZUKA B2B receivable)"
```

---

### Task 4: pgTAP suite — the executable teeth (write BEFORE committing Tasks 1–2)

**Files:**
- Create: `supabase/tests/s081_vendor_fee_settlement.sql`

**Interfaces:** consumes everything in Tasks 1–2 plus `commission_debt_ledger`, `vendor_company`, `person`, `settle_commission_debt`.

- [ ] **Step 1: Write the suite** (demo-skeptic — every assertion `RAISE`s on failure; auth via `SET LOCAL "request.jwt.claim.sub"` + `SET LOCAL ROLE`)

Create `supabase/tests/s081_vendor_fee_settlement.sql`:
```sql
-- =====================================================================
-- S081 (vendor-fee-settlement / VS-2 Channel A) — verification suite
-- Run: psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s081_vendor_fee_settlement.sql
-- Posture: demo-skeptic — assertions RAISE on failure.
-- Assertions:
--   [1] initiate: owner gets a ZKA-VFS- tx_ref + amount == outstanding balance.
--   [2] initiate: rejects when balance <= 0 (nothing to settle).
--   [3] initiate: non-owner rejected (insufficient_privilege).
--   [4] complete: SETTLED flips fee_cleared true + records payment_ref = tx_ref.
--   [5] complete: replay (2nd webhook, same tx_ref) → SETTLED no-op (idempotent).
--   [6] complete: wrong amount → MISMATCH, intent NOT settled, debt untouched.
--   [7] complete: p_status<>'successful' → FAILED, no settle.
--   [8] complete: unknown tx_ref → NOT_FOUND.
--   [9] complete: balance grew after initiate → settle assert trips → MISMATCH.
--   [10] ACL: initiate = authenticated only; complete = service_role only;
--        base table SELECT not granted to anon/authenticated.
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;

INSERT INTO auth.users (id) VALUES
  ('00000000-0000-0000-0000-000000000081'),
  ('00000000-0000-0000-0000-0000000000c1') ON CONFLICT (id) DO NOTHING;
INSERT INTO public.person (id, auth_user_id, display_name, consent_data_processing) VALUES
  ('a0000000-0000-0000-0000-000000000081','00000000-0000-0000-0000-000000000081','Owner81',true),
  ('c0000000-0000-0000-0000-0000000000c1','00000000-0000-0000-0000-0000000000c1','Other81',true)
  ON CONFLICT (id) DO NOTHING;
INSERT INTO public.vendor_company (id, name, owner_person_id) VALUES
  ('d0000000-0000-0000-0000-000000000081','Debtor Co 81','a0000000-0000-0000-0000-000000000081')
  ON CONFLICT (id) DO NOTHING;
-- Accrue a 5000 UGX debt (direct insert — same as the S018 trigger path).
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES ('d0000000-0000-0000-0000-000000000081','accrual',5000);

-- [1][3] initiate as owner / non-owner
SET LOCAL "request.jwt.claim.sub" TO '00000000-0000-0000-0000-000000000081';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ref TEXT; v_amt BIGINT;
BEGIN
    SELECT tx_ref, amount_ugx INTO v_ref, v_amt
      FROM public.initiate_vendor_fee_settlement('d0000000-0000-0000-0000-000000000081');
    IF v_ref NOT LIKE 'ZKA-VFS-%' THEN RAISE EXCEPTION '[1] FAIL: bad tx_ref %', v_ref; END IF;
    IF v_amt <> 5000 THEN RAISE EXCEPTION '[1] FAIL: amount %, expected 5000', v_amt; END IF;
    PERFORM set_config('s081.ref', v_ref, true);
END $$;
RESET ROLE;

SET LOCAL "request.jwt.claim.sub" TO '00000000-0000-0000-0000-0000000000c1';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    BEGIN
        PERFORM public.initiate_vendor_fee_settlement('d0000000-0000-0000-0000-000000000081');
        RAISE EXCEPTION '[3] FAIL: non-owner initiated a settlement';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

-- [4] complete as service_role → SETTLED + fee_cleared true
SET LOCAL ROLE service_role;
DO $$
DECLARE v_ref TEXT := current_setting('s081.ref', true); v_stat TEXT;
BEGIN
    SELECT status INTO v_stat FROM public.complete_vendor_fee_settlement(
        v_ref, 'FLW-TX-1', 'successful', 5000, 'UGX');
    IF v_stat <> 'SETTLED' THEN RAISE EXCEPTION '[4] FAIL: status %, expected SETTLED', v_stat; END IF;
    -- [5] replay
    SELECT status INTO v_stat FROM public.complete_vendor_fee_settlement(
        v_ref, 'FLW-TX-1', 'successful', 5000, 'UGX');
    IF v_stat <> 'SETTLED' THEN RAISE EXCEPTION '[5] FAIL: replay status %, expected SETTLED', v_stat; END IF;
END $$;
RESET ROLE;
DO $$
BEGIN
    IF NOT (SELECT fee_cleared FROM public.vendor_company
             WHERE id='d0000000-0000-0000-0000-000000000081') THEN
        RAISE EXCEPTION '[4] FAIL: fee_cleared not flipped true after settlement';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.commission_debt_ledger
                    WHERE payment_ref = current_setting('s081.ref', true)) THEN
        RAISE EXCEPTION '[4] FAIL: settlement row with payment_ref not recorded';
    END IF;
END $$;

-- [6][7][8][9] failure branches on a fresh debtor
INSERT INTO public.vendor_company (id, name, owner_person_id) VALUES
  ('d0000000-0000-0000-0000-000000000082','Debtor Co 82','a0000000-0000-0000-0000-000000000081')
  ON CONFLICT (id) DO NOTHING;
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES ('d0000000-0000-0000-0000-000000000082','accrual',8000);
SET LOCAL "request.jwt.claim.sub" TO '00000000-0000-0000-0000-000000000081';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ref TEXT;
BEGIN
    SELECT tx_ref INTO v_ref FROM public.initiate_vendor_fee_settlement('d0000000-0000-0000-0000-000000000082');
    PERFORM set_config('s081.ref2', v_ref, true);
END $$;
RESET ROLE;
SET LOCAL ROLE service_role;
DO $$
DECLARE v_ref TEXT := current_setting('s081.ref2', true); v_stat TEXT;
BEGIN
    -- [6] wrong amount
    SELECT status INTO v_stat FROM public.complete_vendor_fee_settlement(v_ref,'FLW-2','successful',7000,'UGX');
    IF v_stat <> 'MISMATCH' THEN RAISE EXCEPTION '[6] FAIL: wrong amount → %, expected MISMATCH', v_stat; END IF;
    IF (SELECT fee_cleared FROM public.vendor_company WHERE id='d0000000-0000-0000-0000-000000000082') THEN
        RAISE EXCEPTION '[6] FAIL: debt cleared on amount mismatch';
    END IF;
    -- [7] not successful
    SELECT status INTO v_stat FROM public.complete_vendor_fee_settlement(v_ref,'FLW-2','failed',8000,'UGX');
    IF v_stat <> 'FAILED' THEN RAISE EXCEPTION '[7] FAIL: not-successful → %, expected FAILED', v_stat; END IF;
    -- [8] unknown tx_ref
    SELECT status INTO v_stat FROM public.complete_vendor_fee_settlement('ZKA-VFS-DOESNOTEXIST','X','successful',1,'UGX');
    IF v_stat <> 'NOT_FOUND' THEN RAISE EXCEPTION '[8] FAIL: unknown → %, expected NOT_FOUND', v_stat; END IF;
END $$;
RESET ROLE;

-- [9] balance grows after initiate → payment now below outstanding → MISMATCH
INSERT INTO public.vendor_company (id, name, owner_person_id) VALUES
  ('d0000000-0000-0000-0000-000000000083','Debtor Co 83','a0000000-0000-0000-0000-000000000081')
  ON CONFLICT (id) DO NOTHING;
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES ('d0000000-0000-0000-0000-000000000083','accrual',3000);
SET LOCAL "request.jwt.claim.sub" TO '00000000-0000-0000-0000-000000000081';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ref TEXT;
BEGIN
    SELECT tx_ref INTO v_ref FROM public.initiate_vendor_fee_settlement('d0000000-0000-0000-0000-000000000083');
    PERFORM set_config('s081.ref3', v_ref, true);
END $$;
RESET ROLE;
-- a new accrual lands after initiation (balance 3000 -> 5000)
INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx)
VALUES ('d0000000-0000-0000-0000-000000000083','accrual',2000);
SET LOCAL ROLE service_role;
DO $$
DECLARE v_ref TEXT := current_setting('s081.ref3', true); v_stat TEXT;
BEGIN
    SELECT status INTO v_stat FROM public.complete_vendor_fee_settlement(v_ref,'FLW-3','successful',3000,'UGX');
    IF v_stat <> 'MISMATCH' THEN RAISE EXCEPTION '[9] FAIL: grown-balance underpay → %, expected MISMATCH', v_stat; END IF;
END $$;
RESET ROLE;

-- [10] ACLs
DO $$
BEGIN
    IF has_function_privilege('anon','public.initiate_vendor_fee_settlement(uuid)','EXECUTE')
       OR has_function_privilege('service_role','public.initiate_vendor_fee_settlement(uuid)','EXECUTE') THEN
        RAISE EXCEPTION '[10] FAIL: initiate reachable by anon/service_role';
    END IF;
    IF NOT has_function_privilege('authenticated','public.initiate_vendor_fee_settlement(uuid)','EXECUTE') THEN
        RAISE EXCEPTION '[10] FAIL: initiate not reachable by authenticated';
    END IF;
    IF has_function_privilege('anon','public.complete_vendor_fee_settlement(text,text,text,bigint,text)','EXECUTE')
       OR has_function_privilege('authenticated','public.complete_vendor_fee_settlement(text,text,text,bigint,text)','EXECUTE') THEN
        RAISE EXCEPTION '[10] FAIL: complete reachable by a client role';
    END IF;
    IF has_table_privilege('authenticated','public.vendor_fee_settlement_intent','SELECT') THEN
        RAISE EXCEPTION '[10] FAIL: intent base-table SELECT leaked to authenticated';
    END IF;
END $$;

ROLLBACK;
\echo 'S081 vendor_fee_settlement: ALL ASSERTIONS PASSED'
```

- [ ] **Step 2: Run — expect green (after Tasks 1–2 migrations are applied)**
```bash
psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s081_vendor_fee_settlement.sql 2>&1 | grep -iE 'ERROR|ALL ASSERTIONS PASSED'
```
Expected: `S081 vendor_fee_settlement: ALL ASSERTIONS PASSED`. Fix migrations (not the test) on any `[n] FAIL`.

- [ ] **Step 3: Teeth check** — temporarily change `complete_`'s amount check to `>=` (accept underpay), re-run: `[6]` must FAIL; revert; re-run green.

- [ ] **Step 4: Commit the suite (this unblocks the Task 1 & 2 migration commits via the ADR-027 hook)**
```bash
git add supabase/tests/s081_vendor_fee_settlement.sql
git commit -m "test(VS-2): s081 fee-settlement suite — initiate/complete, MISMATCH/FAILED/replay/grown-balance, ACL"
```
Then commit Task 1 and Task 2 migrations (Step 3 of each).

---

### Task 5: Webhook routing branch + Deno static trip-wire

**Files:**
- Modify: `supabase/functions/flutterwave-webhook/index.ts`
- Create: `supabase/functions/flutterwave-webhook/vendor_fee_routing.test.ts`

**Interfaces:** consumes `complete_vendor_fee_settlement` (service_role RPC). The ticket path stays byte-identical.

- [ ] **Step 1: Add the branch in `flutterwave-webhook/index.ts`**

Replace the single `confirm_ticket_payment` call block (the `const { data, error } = await supabase.rpc("confirm_ticket_payment", {...})` section, currently lines ~142–167) with a prefix branch. Insert BEFORE that block:
```ts
  // VS-2: route a vendor fee-settlement (ZKA-VFS-*) to its own RPC. Ticket
  // payments (ZKA-<hex>, no second dash) fall through to the unchanged path.
  if (verifiedData.tx_ref.startsWith("ZKA-VFS-")) {
    const { data: fData, error: fErr } = await supabase.rpc("complete_vendor_fee_settlement", {
      p_tx_ref: verifiedData.tx_ref,
      p_flw_tx_id: parsed.flwTxId,
      p_status: verifiedData.status === "successful" ? "successful" : "failed",
      p_amount_ugx: verifiedData.amount,
      p_currency: verifiedData.currency,
    });
    if (fErr) {
      console.error(`flutterwave-webhook: complete_vendor_fee_settlement failed tx_ref=${parsed.txRef}`, fErr.message);
      return new Response("settle failed", { status: 500 });
    }
    const fRes = Array.isArray(fData) ? fData[0] : fData;
    if (fRes?.status === "MISMATCH") {
      console.error(`flutterwave-webhook: ALERT — fee-settlement amount mismatch tx_ref=${parsed.txRef}, held`);
      return new Response("integrity mismatch — held for review", { status: 409 });
    }
    console.log(`flutterwave-webhook: fee-settlement tx_ref=${parsed.txRef} → ${fRes?.status}`);
    return new Response("ok", { status: 200 });
  }
```
Leave the existing `confirm_ticket_payment` block exactly as-is beneath it (ticket path untouched).

- [ ] **Step 2: Write the Deno static trip-wire** (source-text assertion — the S068 pattern; no execution)

Create `supabase/functions/flutterwave-webhook/vendor_fee_routing.test.ts` mirroring `../initiate-flutterwave-payment/vendor_exclusion.test.ts`: read `./index.ts` as text and assert (a) it contains a `startsWith("ZKA-VFS-")` branch, (b) that branch calls `complete_vendor_fee_settlement`, (c) the ticket path (`confirm_ticket_payment`) is still present and outside the VFS branch. Also add an assertion in the new edge function's own trip-wire (or extend `vendor_exclusion.test.ts`'s detector) that `initiate-vendor-fee-payment/index.ts` contains **no `subaccounts` key**. (Static text checks; runnable only where Deno exists.)

- [ ] **Step 3: Register the CI-Deno gap**

Add a one-line note to the backlog row `ci-runs-no-deno-tests-github`: VS-2 adds `flutterwave-webhook/vendor_fee_routing.test.ts` + the initiate-vendor-fee-payment no-subaccounts check to the set of Deno trip-wires that never run in CI. (Do not fix CI here.)

- [ ] **Step 4: Commit**
```bash
git add supabase/functions/flutterwave-webhook/index.ts supabase/functions/flutterwave-webhook/vendor_fee_routing.test.ts docs/sessions/_BACKLOG.md
git commit -m "feat(VS-2): webhook routes ZKA-VFS- to fee settlement + Deno trip-wire (CI-Deno gap noted)"
```

---

### Task 6: Register + hand off for security review

- [ ] **Step 1: Confirm the pgTAP suite is discovered** (`s*.sql` auto-glob): `ls supabase/tests/ | grep -c s081` → 1; no dup migration timestamps.
- [ ] **Step 2: Update the backlog** row `vendor-commission-settle-fronthalf` → note "BUILT DARK on `session/VS-2` (Channel A only; Channel B deferred to VS-2b), s081 green, Deno glue unverified-local; gated on counsel + zuka-security".
- [ ] **Step 3: Commit, then STOP.** Route `session/VS-2` through `zuka-security` (money-domain) before any merge/deploy. Emphasise for the reviewer: the balance-grew→MISMATCH edge (Task 2), the no-subaccounts posture (Task 3), the webhook branch not disturbing the ticket path (Task 5), and the Deno glue that CI cannot execute.

---

## Deferred to VS-2b (not in this plan)
- **Channel B — bundle-at-next-purchase:** one Flutterwave charge covering credential fee **+** outstanding balance; the webhook confirms the ticket AND settles the debt from one tx_ref. Its partial-failure idempotency across two RPCs (confirm + settle) is a distinct `zuka-security` item (spec §3.2, open-Q1). Build after Channel A is reviewed.
- **Direct STK push + payer-MSISDN picker:** VS-2 uses the proven hosted-checkout link (same as tickets). The paid-from-number picker and STK routing are VS-4 (client) concerns; the paid-from number feeds the fingerprint there.

## Notes for the executor
- **Do not deploy.** Local build + test only. Merge/deploy gated on counsel + `zuka-security`.
- The Deno edge/webhook `.ts` cannot be run here — rely on the pgTAP suite for the logic and the static trip-wires for the glue. Do not claim the edge functions were "tested"; say "static-checked, execution-gated on a Deno/staging environment".
- Keep `settle_commission_debt` and the ticket webhook path untouched.
