# VS-1 — Vendor Payment Profile + Fingerprint Schema Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the durable `VendorPaymentProfile` + MoMo-number fingerprint schema (the foundation every other VS task needs) — tables, a normalization helper, owner-only RLS, a consent-gated write RPC, and an owner-only read RPC.

**Architecture:** Two new tables keyed to `vendor_company` (`vendor_payment_profile` 1:1 for method/holder/consent, `vendor_payment_number` 1:N for the fingerprint number-set). Reads/writes go only through SECURITY DEFINER RPCs (base-table SELECT is never granted to a client role — the numbers are third-party PII); the fingerprint set is a normalized-MSISDN column indexed for the later cross-company match (VS-3). Follows the exact patterns of `vendor_company` (S011) and `commission_debt_ledger` (S018).

**Tech Stack:** Supabase / PostgreSQL, forward-only SQL migrations, `.sql` verification suites run under `psql -v ON_ERROR_STOP=1`.

## Global Constraints

- **DARK BUILD (money+identity, counsel-gated).** This code may be built and tested **locally** now under founder override, but it **MUST NOT be deployed to production** until qualified Ugandan counsel clears the DPPA/KYC/NPS items (`vendor-settlement-counsel-dppa-clearance`) and `zuka-security` reviews. Nothing in VS-1 is client-wired, so it is inert until VS-4 anyway.
- **Domain:** money + identity → plan-gated. `zuka-security` + `zuka-legal` lead the eventual ship review. Route the migration through `zuka-security` before any deploy.
- **Money posture (NPS Act 2020):** this schema records ZUKA↔vendor B2B settlement/identity data only. It NEVER holds buyer→vendor money. No custody. No wallet.
- **DPPA 2019 §12:** consent is mandatory before storing. The write RPC hard-rejects `p_consent <> true`; purpose is fixed to `settlement_and_fraud_detection`. Secondary numbers may be third-party PII — the consent gate covers them.
- **Append/forward-only (ADR-015):** forward-only migrations, no rollback files. `vendor_payment_profile` is editable-in-place (it is current-state config, not an event log — same posture as `vendor_company`, unlike the append-only ledger).
- **Supabase auto-EXECUTE grant trap:** every new function is auto-granted `EXECUTE` to `PUBLIC`. Every RPC below MUST `REVOKE EXECUTE … FROM PUBLIC, anon` then `GRANT … TO authenticated`. Base-table SELECT is NOT granted to any client role.
- **Local verify only (WSL2):** apply the branch migrations and run the suite with `psql` — do **NOT** run `supabase db reset` (WSL2 reset death-spiral). Warm the connection first (`psql … -c 'SELECT 1'`) to avoid the cold-connection hang. Supabase must be up via `supabase start --ignore-health-check`.
- **Suite/timestamp collision check:** SB-1 (S079) is in-flight and may claim `20260723*` migration slots and an `s079` suite. Before creating files, run the collision check in Task 1 Step 0 and bump if taken.
- **Entity-graduation ADR (follow-up, non-blocking):** `VendorPaymentProfile` is a new canonical entity. A short ADR graduating it into Vol 04/14 is owed per the concept→ADR process, but it does not block this local build. Note it for the founder.

---

### Task 0: Pre-flight — collision check + branch

**Files:** none (setup)

- [ ] **Step 1: Confirm free suite + migration slots**

Run:
```bash
cd /home/kiyingijmc/zuka
ls supabase/tests/ | grep -oE '^s[0-9]+' | sort -u | tail -3
ls supabase/migrations/ | tail -3
git branch -a | grep -E 'session/(S079|SB)' ; ls .claude/worktrees/ 2>/dev/null
```
Expected: highest suite `s078`; latest migration `20260723100000_*`. This plan uses suite **`s080`** and migration prefix **`20260724100000..2`** (both safely past S079/SB-1). If `s080` or `20260724100000` is already taken, bump by one and keep the three migration files contiguous.

- [ ] **Step 2: Create the isolated worktree**

Run:
```bash
git worktree add .claude/worktrees/VS-1 -b session/VS-1
cd .claude/worktrees/VS-1
```
Expected: a new worktree on branch `session/VS-1`. Do all work here.

---

### Task 1: Schema — tables + MSISDN normalization helper

**Files:**
- Create: `supabase/migrations/20260724100000_vendor_payment_profile.sql`

**Interfaces:**
- Consumes: `public.vendor_company(id, owner_person_id)` (S011); `public.set_updated_at()` trigger fn (existing).
- Produces: tables `public.vendor_payment_profile`, `public.vendor_payment_number`; function `public._normalize_msisdn(TEXT) RETURNS TEXT`.

- [ ] **Step 1: Write the migration**

Create `supabase/migrations/20260724100000_vendor_payment_profile.sql`:
```sql
-- Migration: vendor_payment_profile
-- Session: VS-1 (vendor-payment-profile-fingerprint-schema)
-- Parent: 20260723100000_fn_my_vendor_orders.sql
--
-- Capability: the durable VendorPaymentProfile (1:1 with vendor_company) +
--   the MoMo-number fingerprint set (vendor_payment_number, 1:N). Foundation
--   for Flow-2 commission settlement (VS-2/VS-4) and the anti-dodge cross-
--   company match (VS-3). Reads/writes ONLY via SECURITY DEFINER RPCs
--   (next migrations) — base-table SELECT is never granted to a client role
--   because registered_name on a secondary number can be third-party PII.
-- Authority: docs/superpowers/specs/2026-07-23-vendor-commission-settlement-
--   antidodge-design.md §4/§5. CONCEPT_In_Event_Vendor_Marketplace Ch 9/3G.
--   DPPA 2019 §12 (consent before processing — person.sql:68-70 precedent).
--   NPS Act 2020 (records ZUKA↔vendor B2B data, never buyer→vendor money).
-- Money posture: NEVER holds vendor/buyer money. Identity + settlement config only.
-- Forward-only. No rollback migration.

-- 1. MSISDN normalization — canonical Ugandan form for fingerprint matching.
--    Best-effort: strips non-digits, coerces 0-prefix / bare-9-digit to 256*.
CREATE OR REPLACE FUNCTION public._normalize_msisdn(p_raw TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_digits TEXT;
BEGIN
    IF p_raw IS NULL THEN RETURN NULL; END IF;
    v_digits := regexp_replace(p_raw, '\D', '', 'g');
    IF v_digits = '' THEN RETURN NULL; END IF;
    IF left(v_digits, 3) = '256' THEN
        NULL;                                   -- already country-coded
    ELSIF left(v_digits, 1) = '0' THEN
        v_digits := '256' || substr(v_digits, 2);
    ELSIF length(v_digits) = 9 THEN
        v_digits := '256' || v_digits;          -- bare 7XXXXXXXX
    END IF;
    RETURN v_digits;
END;
$$;

-- 2. vendor_payment_profile — 1:1 with vendor_company (editable current-state config).
CREATE TABLE IF NOT EXISTS public.vendor_payment_profile (
    vendor_company_id            UUID        NOT NULL REFERENCES public.vendor_company(id) ON DELETE RESTRICT,
    commission_payment_method    TEXT        NOT NULL,
    account_holder_name          TEXT        NOT NULL,
    consent_settlement_and_fraud BOOLEAN     NOT NULL,
    consent_captured_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    purpose                      TEXT        NOT NULL DEFAULT 'settlement_and_fraud_detection',
    attributes                   JSONB       NOT NULL DEFAULT '{}',
    version                      INT         NOT NULL DEFAULT 1,
    created_at                   TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at                   TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT vendor_payment_profile_pkey PRIMARY KEY (vendor_company_id),
    CONSTRAINT vendor_payment_profile_method_chk
        CHECK (commission_payment_method IN ('mtn_momo', 'airtel_money')),
    -- DPPA: a row cannot exist without consent (the write RPC also guards this).
    CONSTRAINT vendor_payment_profile_consent_chk
        CHECK (consent_settlement_and_fraud = true)
);

CREATE TRIGGER vendor_payment_profile_set_updated_at
    BEFORE UPDATE ON public.vendor_payment_profile
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- 3. vendor_payment_number — the fingerprint set (declared ∪ payment-verified).
CREATE TABLE IF NOT EXISTS public.vendor_payment_number (
    id                UUID        NOT NULL DEFAULT gen_random_uuid(),
    vendor_company_id UUID        NOT NULL REFERENCES public.vendor_company(id) ON DELETE RESTRICT,
    msisdn_norm       TEXT        NOT NULL,
    registered_name   TEXT,
    source            TEXT        NOT NULL,
    use_count         INT         NOT NULL DEFAULT 0,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_used_at      TIMESTAMPTZ,
    CONSTRAINT vendor_payment_number_pkey PRIMARY KEY (id),
    CONSTRAINT vendor_payment_number_source_chk
        CHECK (source IN ('declared_primary', 'declared_secondary', 'payment_verified')),
    CONSTRAINT vendor_payment_number_use_count_chk CHECK (use_count >= 0),
    CONSTRAINT vendor_payment_number_uq UNIQUE (vendor_company_id, msisdn_norm)
);

CREATE INDEX vendor_payment_number_company_idx
    ON public.vendor_payment_number (vendor_company_id);
-- VS-3 cross-company match queries by normalized number across all companies:
CREATE INDEX vendor_payment_number_msisdn_idx
    ON public.vendor_payment_number (msisdn_norm);
```

- [ ] **Step 2: Apply and verify the schema exists**

Run:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -c 'SELECT 1' >/dev/null
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20260724100000_vendor_payment_profile.sql
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -c \
  "SELECT public._normalize_msisdn('0772-123 456'), public._normalize_msisdn('+256772123456'), public._normalize_msisdn('772123456');"
```
Expected: migration applies clean; all three normalize to `256772123456`.

- [ ] **Step 3: Commit**

```bash
git add supabase/migrations/20260724100000_vendor_payment_profile.sql
git commit -m "feat(VS-1): vendor_payment_profile + fingerprint tables + msisdn normalize"
```

---

### Task 2: Owner-only RLS

**Files:**
- Create: `supabase/migrations/20260724100001_rls_vendor_payment_profile.sql`

**Interfaces:**
- Consumes: `public._vendor_company_ids_owned_by_caller()` (S018, owner-only helper).
- Produces: RLS enabled + owner-only SELECT policies on both tables; no base-table client GRANT.

- [ ] **Step 1: Write the RLS migration**

Create `supabase/migrations/20260724100001_rls_vendor_payment_profile.sql`:
```sql
-- Migration: rls_vendor_payment_profile
-- Session: VS-1. Parent: 20260724100000_vendor_payment_profile.sql
--
-- Owner-only, and NARROWER than a team-member read (mirrors commission_debt_
-- ledger, S018): payment/identity data is billing-scoped, not crew-scoped, and
-- includes possible third-party PII (a secondary number's registered_name).
-- Reuses _vendor_company_ids_owned_by_caller() (S018). No INSERT/UPDATE/DELETE
-- policy for any client role → default-deny; writes flow only through the
-- SECURITY DEFINER RPC (next migration). Base-table SELECT is NOT granted to a
-- client role — the get_vendor_payment_profile RPC is the sole read path. The
-- SELECT policies stand as defense-in-depth if a future migration mis-grants.
-- Forward-only. No rollback migration.

ALTER TABLE public.vendor_payment_profile ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_payment_profile FORCE  ROW LEVEL SECURITY;

CREATE POLICY vendor_payment_profile_select_owner
    ON public.vendor_payment_profile
    FOR SELECT
    TO authenticated
    USING (vendor_company_id IN (SELECT public._vendor_company_ids_owned_by_caller()));

ALTER TABLE public.vendor_payment_number ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_payment_number FORCE  ROW LEVEL SECURITY;

CREATE POLICY vendor_payment_number_select_owner
    ON public.vendor_payment_number
    FOR SELECT
    TO authenticated
    USING (vendor_company_id IN (SELECT public._vendor_company_ids_owned_by_caller()));

-- No GRANT SELECT to anon/authenticated on either base table (deliberate).
```

- [ ] **Step 2: Apply and verify RLS is on**

Run:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20260724100001_rls_vendor_payment_profile.sql
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -c \
  "SELECT relname, relrowsecurity, relforcerowsecurity FROM pg_class
   WHERE relname IN ('vendor_payment_profile','vendor_payment_number');"
```
Expected: both rows show `relrowsecurity = t` and `relforcerowsecurity = t`.

- [ ] **Step 3: Commit**

```bash
git add supabase/migrations/20260724100001_rls_vendor_payment_profile.sql
git commit -m "feat(VS-1): owner-only RLS on payment profile + fingerprint tables"
```

---

### Task 3: Write RPC — `upsert_vendor_payment_profile` + read RPC `get_vendor_payment_profile`

**Files:**
- Create: `supabase/migrations/20260724100002_fn_vendor_payment_profile.sql`

**Interfaces:**
- Consumes: `public.person(id, auth_user_id)`; `public.vendor_company(id, owner_person_id)`; `public._normalize_msisdn(TEXT)`.
- Produces:
  - `upsert_vendor_payment_profile(p_company_id UUID, p_payment_method TEXT, p_account_holder TEXT, p_primary_msisdn TEXT, p_primary_name TEXT, p_secondary_msisdns TEXT[], p_secondary_names TEXT[], p_consent BOOLEAN) RETURNS TABLE(vendor_company_id UUID, number_count INT)`
  - `get_vendor_payment_profile(p_company_id UUID) RETURNS TABLE(vendor_company_id UUID, commission_payment_method TEXT, account_holder_name TEXT, consent_captured_at TIMESTAMPTZ, numbers JSONB)`

- [ ] **Step 1: Write the RPC migration**

Create `supabase/migrations/20260724100002_fn_vendor_payment_profile.sql`:
```sql
-- Migration: fn_vendor_payment_profile
-- Session: VS-1. Parent: 20260724100001_rls_vendor_payment_profile.sql
--
-- Two SECURITY DEFINER RPCs — the sole write and read paths.
--   upsert_vendor_payment_profile: consent-gated (DPPA), owner-bound (auth.uid()
--     → person → vendor_company.owner_person_id), idempotent (re-callable to
--     edit; FOR UPDATE serializes concurrent edits). Stores the declared primary
--     + up to 4 secondaries into the fingerprint set. use_count/payment_verified
--     promotion is a LATER task's job (VS-2/VS-4) — this only seeds declared rows.
--   get_vendor_payment_profile: owner-only curated read (numbers as JSONB).
-- Auto-EXECUTE trap: both REVOKE FROM PUBLIC, anon then GRANT authenticated.
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.upsert_vendor_payment_profile(
    p_company_id        UUID,
    p_payment_method    TEXT,
    p_account_holder    TEXT,
    p_primary_msisdn    TEXT,
    p_primary_name      TEXT,
    p_secondary_msisdns TEXT[]  DEFAULT '{}',
    p_secondary_names   TEXT[]  DEFAULT '{}',
    p_consent           BOOLEAN DEFAULT false
)
RETURNS TABLE (vendor_company_id UUID, number_count INT)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_person_id UUID;
    v_norm      TEXT;
    i           INT;
    v_count     INT := 0;
BEGIN
    -- DPPA §12: no consent, no storage.
    IF p_consent IS NOT TRUE THEN
        RAISE EXCEPTION 'DPPA: explicit consent is required to store payment/identity data'
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT p.id INTO v_person_id
      FROM public.person p WHERE p.auth_user_id = auth.uid();
    IF NOT FOUND THEN
        RAISE EXCEPTION 'no Person for caller' USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Owner binding + serialize concurrent edits.
    PERFORM 1 FROM public.vendor_company vc
      WHERE vc.id = p_company_id AND vc.owner_person_id = v_person_id
      FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'caller does not own vendor_company %', p_company_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    v_norm := public._normalize_msisdn(p_primary_msisdn);
    IF v_norm IS NULL THEN
        RAISE EXCEPTION 'a valid primary MSISDN is required'
            USING ERRCODE = 'check_violation';
    END IF;

    IF COALESCE(array_length(p_secondary_msisdns, 1), 0) > 4 THEN
        RAISE EXCEPTION 'at most 4 secondary numbers allowed'
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.vendor_payment_profile (
        vendor_company_id, commission_payment_method, account_holder_name,
        consent_settlement_and_fraud
    )
    VALUES (p_company_id, p_payment_method, p_account_holder, true)
    ON CONFLICT (vendor_company_id) DO UPDATE
        SET commission_payment_method = EXCLUDED.commission_payment_method,
            account_holder_name       = EXCLUDED.account_holder_name,
            version                   = public.vendor_payment_profile.version + 1;

    -- Declared primary.
    INSERT INTO public.vendor_payment_number (
        vendor_company_id, msisdn_norm, registered_name, source
    )
    VALUES (p_company_id, v_norm, p_primary_name, 'declared_primary')
    ON CONFLICT (vendor_company_id, msisdn_norm) DO UPDATE
        SET registered_name = EXCLUDED.registered_name,
            source          = 'declared_primary';
    v_count := 1;

    -- Declared secondaries, name-aligned by index.
    IF array_length(p_secondary_msisdns, 1) IS NOT NULL THEN
        FOR i IN 1 .. array_length(p_secondary_msisdns, 1) LOOP
            v_norm := public._normalize_msisdn(p_secondary_msisdns[i]);
            IF v_norm IS NOT NULL THEN
                INSERT INTO public.vendor_payment_number (
                    vendor_company_id, msisdn_norm, registered_name, source
                )
                VALUES (
                    p_company_id, v_norm,
                    CASE WHEN i <= COALESCE(array_length(p_secondary_names, 1), 0)
                         THEN p_secondary_names[i] ELSE NULL END,
                    'declared_secondary'
                )
                ON CONFLICT (vendor_company_id, msisdn_norm) DO UPDATE
                    SET registered_name = EXCLUDED.registered_name;
                v_count := v_count + 1;
            END IF;
        END LOOP;
    END IF;

    RETURN QUERY SELECT p_company_id, v_count;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.upsert_vendor_payment_profile(UUID, TEXT, TEXT, TEXT, TEXT, TEXT[], TEXT[], BOOLEAN)
    FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.upsert_vendor_payment_profile(UUID, TEXT, TEXT, TEXT, TEXT, TEXT[], TEXT[], BOOLEAN)
    TO authenticated;

CREATE OR REPLACE FUNCTION public.get_vendor_payment_profile(p_company_id UUID)
RETURNS TABLE (
    vendor_company_id         UUID,
    commission_payment_method TEXT,
    account_holder_name       TEXT,
    consent_captured_at       TIMESTAMPTZ,
    numbers                   JSONB
)
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
    v_person_id UUID;
    v_is_owner  BOOLEAN := false;
BEGIN
    SELECT p.id INTO v_person_id
      FROM public.person p WHERE p.auth_user_id = auth.uid();
    IF NOT FOUND THEN RETURN; END IF;

    SELECT EXISTS (
        SELECT 1 FROM public.vendor_company vc
         WHERE vc.id = p_company_id AND vc.owner_person_id = v_person_id
    ) INTO v_is_owner;
    IF NOT v_is_owner THEN RETURN; END IF;

    RETURN QUERY
    SELECT vpp.vendor_company_id,
           vpp.commission_payment_method,
           vpp.account_holder_name,
           vpp.consent_captured_at,
           COALESCE((
               SELECT jsonb_agg(jsonb_build_object(
                          'msisdn_norm',     vpn.msisdn_norm,
                          'registered_name', vpn.registered_name,
                          'source',          vpn.source,
                          'use_count',       vpn.use_count)
                          ORDER BY vpn.source, vpn.msisdn_norm)
                 FROM public.vendor_payment_number vpn
                WHERE vpn.vendor_company_id = p_company_id
           ), '[]'::jsonb)
      FROM public.vendor_payment_profile vpp
     WHERE vpp.vendor_company_id = p_company_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.get_vendor_payment_profile(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.get_vendor_payment_profile(UUID) TO authenticated;
```

- [ ] **Step 2: Apply and smoke-test**

Run:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20260724100002_fn_vendor_payment_profile.sql
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -c \
  "SELECT proname, proacl FROM pg_proc
   WHERE proname IN ('upsert_vendor_payment_profile','get_vendor_payment_profile');"
```
Expected: applies clean; `proacl` shows `authenticated=X` and NOT `anon=X` / no bare `=X` (PUBLIC).

- [ ] **Step 3: Commit**

```bash
git add supabase/migrations/20260724100002_fn_vendor_payment_profile.sql
git commit -m "feat(VS-1): consent-gated owner-bound upsert + owner-only read RPCs"
```

---

### Task 4: Verification suite (the teeth)

**Files:**
- Create: `supabase/tests/s080_vendor_payment_profile.sql`

**Interfaces:**
- Consumes: everything above, plus `public.person`, `public.vendor_company`.
- Produces: a demo-skeptic `.sql` suite (every assertion `RAISE EXCEPTION`s on failure → non-zero exit). Auth context via `SET LOCAL "request.jwt.claim.sub"` + `SET LOCAL ROLE authenticated` (the s017 pattern).

- [ ] **Step 1: Write the suite (the failing test — RPCs/tables must already exist; run it to prove the invariants)**

Create `supabase/tests/s080_vendor_payment_profile.sql`:
```sql
-- =====================================================================
-- S080 (vendor-payment-profile-fingerprint / VS-1) — verification suite
-- =====================================================================
-- Target: postgresql://postgres:postgres@127.0.0.1:54322/postgres
-- Run:    psql "$DB" -v ON_ERROR_STOP=1 -f supabase/tests/s080_vendor_payment_profile.sql
-- Posture: demo-skeptic — every assertion RAISE EXCEPTIONs on failure.
--
-- Assertions:
--   [1] consent=false → upsert rejected (DPPA gate).
--   [2] non-owner caller → upsert rejected (insufficient_privilege).
--   [3] owner happy path: profile row created + primary+2 secondaries stored,
--       returned number_count = 3, and MSISDNs are normalized.
--   [4] idempotent re-call edits in place (version bumps, no dup numbers).
--   [5] >4 secondaries rejected.
--   [6] get_vendor_payment_profile: owner sees profile + numbers JSON;
--       a different authenticated caller sees ZERO rows.
--   [7] ACL: anon cannot EXECUTE either RPC; base-table SELECT not granted.
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;

-- ---- Fixtures: two auth users → two persons → two companies -----------------
-- auth.users seeded id-only, matching the proven s017 pattern (email is nullable
-- locally; person.auth_user_id FKs auth.users(id) so these must exist first).
INSERT INTO auth.users (id) VALUES
  ('00000000-0000-0000-0000-000000000080'),
  ('00000000-0000-0000-0000-0000000000b0')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.person (id, auth_user_id, display_name, consent_data_processing)
VALUES
  ('a0000000-0000-0000-0000-000000000080', '00000000-0000-0000-0000-000000000080', 'Owner80', true),
  ('b0000000-0000-0000-0000-0000000000b0', '00000000-0000-0000-0000-0000000000b0', 'Other80', true)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.vendor_company (id, name, owner_person_id)
VALUES ('c0000000-0000-0000-0000-000000000080', 'Kampala Bites 80',
        'a0000000-0000-0000-0000-000000000080')
ON CONFLICT (id) DO NOTHING;

-- ---- [1] consent=false rejected --------------------------------------------
SET LOCAL "request.jwt.claim.sub" TO '00000000-0000-0000-0000-000000000080';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    BEGIN
        PERFORM public.upsert_vendor_payment_profile(
            'c0000000-0000-0000-0000-000000000080', 'mtn_momo', 'James K',
            '0772123456', 'James Kiyingi', '{}', '{}', false);
        RAISE EXCEPTION '[1] FAIL: consent=false was accepted';
    EXCEPTION WHEN check_violation THEN NULL;  -- expected
    END;
END $$;
RESET ROLE;

-- ---- [3] owner happy path (also proves normalization) ----------------------
SET LOCAL "request.jwt.claim.sub" TO '00000000-0000-0000-0000-000000000080';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_cnt INT;
BEGIN
    SELECT number_count INTO v_cnt FROM public.upsert_vendor_payment_profile(
        'c0000000-0000-0000-0000-000000000080', 'mtn_momo', 'James K',
        '0772123456', 'James Kiyingi',
        ARRAY['+256701987654', '0755000111'], ARRAY['Sister Line', 'Partner Line'],
        true);
    IF v_cnt <> 3 THEN RAISE EXCEPTION '[3] FAIL: number_count = %, expected 3', v_cnt; END IF;
END $$;
RESET ROLE;

DO $$
DECLARE v_primary TEXT;
BEGIN
    SELECT msisdn_norm INTO v_primary FROM public.vendor_payment_number
     WHERE vendor_company_id = 'c0000000-0000-0000-0000-000000000080'
       AND source = 'declared_primary';
    IF v_primary <> '256772123456' THEN
        RAISE EXCEPTION '[3] FAIL: primary not normalized, got %', v_primary;
    END IF;
    IF (SELECT count(*) FROM public.vendor_payment_number
         WHERE vendor_company_id = 'c0000000-0000-0000-0000-000000000080') <> 3 THEN
        RAISE EXCEPTION '[3] FAIL: expected 3 fingerprint numbers';
    END IF;
END $$;

-- ---- [4] idempotent re-call: version bumps, no duplicate numbers -----------
SET LOCAL "request.jwt.claim.sub" TO '00000000-0000-0000-0000-000000000080';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.upsert_vendor_payment_profile(
        'c0000000-0000-0000-0000-000000000080', 'airtel_money', 'James K Ltd',
        '0772123456', 'James Kiyingi', ARRAY['+256701987654'], ARRAY['Sister Line'], true);
END $$;
RESET ROLE;
DO $$
BEGIN
    IF (SELECT version FROM public.vendor_payment_profile
         WHERE vendor_company_id = 'c0000000-0000-0000-0000-000000000080') < 2 THEN
        RAISE EXCEPTION '[4] FAIL: version did not bump on re-call';
    END IF;
    IF (SELECT count(*) FROM public.vendor_payment_number
         WHERE vendor_company_id = 'c0000000-0000-0000-0000-000000000080') <> 3 THEN
        RAISE EXCEPTION '[4] FAIL: re-call created duplicate numbers';
    END IF;
END $$;

-- ---- [5] >4 secondaries rejected -------------------------------------------
SET LOCAL "request.jwt.claim.sub" TO '00000000-0000-0000-0000-000000000080';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    BEGIN
        PERFORM public.upsert_vendor_payment_profile(
            'c0000000-0000-0000-0000-000000000080', 'mtn_momo', 'James K',
            '0772123456', 'James Kiyingi',
            ARRAY['0700000001','0700000002','0700000003','0700000004','0700000005'],
            '{}', true);
        RAISE EXCEPTION '[5] FAIL: 5 secondaries were accepted';
    EXCEPTION WHEN check_violation THEN NULL;  -- expected
    END;
END $$;
RESET ROLE;

-- ---- [2] non-owner upsert rejected -----------------------------------------
SET LOCAL "request.jwt.claim.sub" TO '00000000-0000-0000-0000-0000000000b0';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    BEGIN
        PERFORM public.upsert_vendor_payment_profile(
            'c0000000-0000-0000-0000-000000000080', 'mtn_momo', 'Hacker',
            '0700000000', 'Not Owner', '{}', '{}', true);
        RAISE EXCEPTION '[2] FAIL: non-owner upsert was accepted';
    EXCEPTION WHEN insufficient_privilege THEN NULL;  -- expected
    END;
END $$;
RESET ROLE;

-- ---- [6] owner reads own; non-owner reads nothing --------------------------
SET LOCAL "request.jwt.claim.sub" TO '00000000-0000-0000-0000-000000000080';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_num JSONB;
BEGIN
    SELECT numbers INTO v_num FROM public.get_vendor_payment_profile(
        'c0000000-0000-0000-0000-000000000080');
    IF v_num IS NULL OR jsonb_array_length(v_num) <> 3 THEN
        RAISE EXCEPTION '[6] FAIL: owner did not read 3 numbers, got %', v_num;
    END IF;
END $$;
RESET ROLE;

SET LOCAL "request.jwt.claim.sub" TO '00000000-0000-0000-0000-0000000000b0';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM public.get_vendor_payment_profile(
                 'c0000000-0000-0000-0000-000000000080')) THEN
        RAISE EXCEPTION '[6] FAIL: non-owner read a foreign payment profile';
    END IF;
END $$;
RESET ROLE;

-- ---- [7] ACL: anon cannot execute; base tables not client-selectable -------
DO $$
BEGIN
    IF has_function_privilege('anon',
         'public.upsert_vendor_payment_profile(uuid,text,text,text,text,text[],text[],boolean)', 'EXECUTE')
       OR has_function_privilege('anon',
         'public.get_vendor_payment_profile(uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION '[7] FAIL: anon can execute a payment RPC';
    END IF;
    IF has_table_privilege('authenticated', 'public.vendor_payment_number', 'SELECT')
       OR has_table_privilege('authenticated', 'public.vendor_payment_profile', 'SELECT') THEN
        RAISE EXCEPTION '[7] FAIL: base-table SELECT leaked to authenticated';
    END IF;
END $$;

ROLLBACK;  -- suite is non-destructive; fixtures never persist
\echo 'S080 vendor_payment_profile: ALL ASSERTIONS PASSED'
```

- [ ] **Step 2: Run the suite — expect all pass**

Run:
```bash
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 \
  -f supabase/tests/s080_vendor_payment_profile.sql 2>&1 | tail -20
```
Expected: ends with `S080 vendor_payment_profile: ALL ASSERTIONS PASSED`, exit 0. If any `[n] FAIL` appears, fix the migration (not the test) and re-run.

- [ ] **Step 3: Teeth check — prove the suite actually bites**

Temporarily weaken one guard to confirm the suite fails (then revert):
```bash
# In a scratch copy, change the consent CHECK to always-true and re-run assertion [1];
# it MUST now fail. Revert immediately. (Do NOT commit the weakened version.)
```
Expected: with the consent gate removed, `[1] FAIL` fires. Revert, re-run, confirm green.

- [ ] **Step 4: Commit**

```bash
git add supabase/tests/s080_vendor_payment_profile.sql
git commit -m "test(VS-1): s080 payment-profile suite — consent, owner-binding, RLS, ACL, normalization"
```

---

### Task 5: Register the suite + hand off for security review

**Files:**
- Modify: `docs/sessions/_BACKLOG.md` (flip the VS-1 row status; record delivery)

- [ ] **Step 1: Confirm the suite is picked up by the runner**

The `zuka` `_run_tests` and CI both glob `supabase/tests/*.sql`, so `s080` is auto-discovered — no registry edit needed. Verify no dup timestamp/suite:
```bash
ls supabase/tests/ | grep -c s080          # expect 1
ls supabase/migrations/ | grep -c 20260724100000   # expect 1
```

- [ ] **Step 2: Update the backlog row**

In `docs/sessions/_BACKLOG.md`, change the `vendor-payment-profile-fingerprint-schema` row `status` from `inbox` to `promoted` and append to its `desc`: `— built VS-1 (session/VS-1): vendor_payment_profile + vendor_payment_number + _normalize_msisdn + upsert/get RPCs + s080 suite. DARK (not deployed — counsel + zuka-security gate deploy).`

- [ ] **Step 3: Commit + flag for review**

```bash
git add docs/sessions/_BACKLOG.md
git commit -m "chore(VS-1): mark payment-profile schema built (dark, deploy-gated)"
```
Then STOP and route the branch through `zuka-security` before any merge to main or deploy. Do not deploy to production until counsel clearance lands.

---

## Notes for the executor
- **Do not deploy.** Local build + test only. Merge-to-main and deploy are gated on counsel + `zuka-security` (Global Constraints).
- If the local DB is mid-crash-recovery or a `db reset` orphan is running, STOP — see the WSL2 memory; a fresh migration-apply + suite run needs no reset.
- VS-2 (settle front-half) and VS-3 (match engine) build on `vendor_payment_number` / `_normalize_msisdn` produced here; keep the signatures above stable.
