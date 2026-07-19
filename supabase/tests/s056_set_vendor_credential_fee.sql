-- =====================================================================
-- S056 (vendor-rate-authoring) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S056 (vendor-rate-authoring). Suite number = session id
--   (s053–s055 unused at author time; s056 free — no collision).
--
-- Scope (migration under test):
--   20260718110000_fn_set_vendor_credential_fee.sql
--     CREATE set_vendor_credential_fee(p_vendor_category_id, p_trackability_tier,
--       p_amount_ugx, p_attributes DEFAULT '{}') — the platform rate-authoring
--       write path for vendor_credential_fee. service_role only; insert-only /
--       versioned (deactivate prior active row + insert new active, never UPDATE).
--
-- WHY: create_vendor_tier() (20260709100000) derives a vendor tier's price from the
--   active vendor_credential_fee row, but the table had no write path — fees existed
--   only via direct superuser INSERT in fixtures, so the table is EMPTY in real
--   environments. This suite proves the new author path fills that gap correctly and
--   is reachable ONLY by service_role.
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1] anon rejected (no EXECUTE — insufficient_privilege).
--   [2] authenticated rejected (no EXECUTE — insufficient_privilege).
--   [3] service_role authors the FIRST active fee for a (category, tier) pair.
--   [4] REPLACE: authoring a new fee for the same pair deactivates the prior active
--       row, leaves EXACTLY ONE active row (amount+version updated), keeps the old row
--       as history, and the partial unique index vendor_credential_fee_active_unique
--       still holds (one active per pair).
--   [5] create_vendor_tier() end-to-end picks up the authored (active) fee: a vendor
--       tier's price_ugx == the currently-active authored amount.
--   [6] invalid trackability_tier rejected (check_violation).
--   [7] negative amount_ugx rejected (check_violation).
--   [8] unknown vendor_category rejected (no_data_found).
--   [9] IN-FUNCTION guard teeth: a caller WITH EXECUTE (service_role) but presenting a
--       non-service_role JWT role claim is still rejected — the guard is defense in
--       depth beyond the grant, not a duplicate of it.
--  [10] EFFECTIVE ACL (teeth): has_function_privilege shows anon=f, authenticated=f,
--       service_role=t — asserted on the effective ACL, not inferred from the DDL.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXTURE (suffix ...0056)
--   organiser: owns G and authors the vendor tier for [5].
--   category:  FOOD, trackability_level 'fully' → selects the 'fully' fee.
--   NOTE: no vendor_credential_fee is seeded here — [3] authors the first one
--   through the RPC under test, so the whole lifecycle runs through the new path.
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('05600000-0000-0000-0000-0000000000a0');  -- organiser

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('05600000-0000-0000-0000-0000000000aa','05600000-0000-0000-0000-0000000000a0','Organiser S056','+256700000560',true);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('56000000-0000-0000-0000-000000000001', NULL, '05600000-0000-0000-0000-0000000000aa',
     'S056 G', now()+interval '2h', now()+interval '6h', 'PUBLISHED', true, 'digital', ARRAY['livestream'], NULL);

INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
VALUES ('ca560000-0000-0000-0000-0000000000f0','Food S056','fully',true,1);

-- =========================================================================
-- [1] anon rejected — no EXECUTE grant (insufficient_privilege).
-- =========================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.role', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.set_vendor_credential_fee(
        'ca560000-0000-0000-0000-0000000000f0', 'fully', 500);
    RAISE EXCEPTION '[FAIL][1] anon was able to author a vendor credential fee (must be denied)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][1] anon denied on set_vendor_credential_fee (insufficient_privilege)';
END $$;

-- =========================================================================
-- [2] authenticated rejected — no EXECUTE grant (insufficient_privilege).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05600000-0000-0000-0000-0000000000a0';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.set_vendor_credential_fee(
        'ca560000-0000-0000-0000-0000000000f0', 'fully', 500);
    RAISE EXCEPTION '[FAIL][2] authenticated was able to author a vendor credential fee (must be denied)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][2] authenticated denied on set_vendor_credential_fee (insufficient_privilege)';
END $$;

-- =========================================================================
-- [3] service_role authors the FIRST active fee for (FOOD, fully) = 500.
--     NOTE: SET LOCAL ROLE alone does not simulate a real service_role call —
--     the guard reads request.jwt.claim.role (the GUC PostgREST sets from the
--     JWT). Both are set, matching a real service_role-authenticated request.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.role" TO 'service_role';
SET LOCAL ROLE service_role;
DO $$
BEGIN
    PERFORM set_config('s056.fee_id',
        public.set_vendor_credential_fee(
            'ca560000-0000-0000-0000-0000000000f0', 'fully', 500)::text, true);
END $$;

-- Verification reads run as postgres: on a CLEAN DB service_role holds no table
-- grant on vendor_credential_fee (only authenticated has SELECT, 20260706100000:261)
-- — the drifted local DB's out-of-band blanket vendor-table grants masked this
-- (s014-class; caught by CI clean-apply 2026-07-18). The write path under test is
-- the SECURITY DEFINER RPC; asserting the rows is the engine's job, not the role's.
RESET ROLE;
DO $$
DECLARE v_fee_id UUID := current_setting('s056.fee_id')::uuid;
        v_active_ct INT; v_amount BIGINT; v_version INT;
BEGIN
    SELECT count(*) FILTER (WHERE active),
           max(amount_ugx) FILTER (WHERE active),
           max(version)    FILTER (WHERE active)
      INTO v_active_ct, v_amount, v_version
      FROM public.vendor_credential_fee
     WHERE vendor_category_id = 'ca560000-0000-0000-0000-0000000000f0'
       AND trackability_tier  = 'fully';

    IF v_fee_id IS NOT NULL AND v_active_ct = 1 AND v_amount = 500 AND v_version = 1 THEN
        RAISE NOTICE '[PASS][3] service_role authored first active fee (id=%, amount=500, version=1)', v_fee_id;
    ELSE
        RAISE EXCEPTION '[FAIL][3] id=% active_ct=% amount=% version=% (want non-null,1,500,1)',
            v_fee_id, v_active_ct, v_amount, v_version;
    END IF;
END $$;

-- =========================================================================
-- [4] REPLACE: author 750 for the SAME pair. The prior 500 row is deactivated,
--     exactly one active row remains (amount 750, version 2), the 500 row is kept
--     as history, and the partial unique index (one active per pair) still holds.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.role" TO 'service_role';
SET LOCAL ROLE service_role;
DO $$
BEGIN
    PERFORM public.set_vendor_credential_fee(
        'ca560000-0000-0000-0000-0000000000f0', 'fully', 750);
END $$;

-- Same split as [3]: the replace happens as service_role, the rows are asserted
-- as postgres (service_role has no SELECT on the table on a clean DB).
RESET ROLE;
DO $$
DECLARE
    v_active_ct INT; v_total_ct INT; v_inactive_500 INT;
    v_active_amount BIGINT; v_active_version INT;
BEGIN
    SELECT
        count(*) FILTER (WHERE active),
        count(*),
        count(*) FILTER (WHERE NOT active AND amount_ugx = 500),
        max(amount_ugx) FILTER (WHERE active),
        max(version)    FILTER (WHERE active)
      INTO v_active_ct, v_total_ct, v_inactive_500, v_active_amount, v_active_version
      FROM public.vendor_credential_fee
     WHERE vendor_category_id = 'ca560000-0000-0000-0000-0000000000f0'
       AND trackability_tier  = 'fully';

    IF v_active_ct = 1 AND v_total_ct = 2 AND v_inactive_500 = 1
       AND v_active_amount = 750 AND v_active_version = 2 THEN
        RAISE NOTICE '[PASS][4] replace deactivated prior fee: active=1 (750,v2), history kept (500 inactive), index holds';
    ELSE
        RAISE EXCEPTION '[FAIL][4] active=% total=% inactive500=% active_amount=% active_version=% (want 1,2,1,750,2)',
            v_active_ct, v_total_ct, v_inactive_500, v_active_amount, v_active_version;
    END IF;
END $$;

-- Independent teeth on the partial unique index: it must reject a second active
-- row for the pair (a superuser INSERT that bypasses the RPC's deactivate step).
RESET ROLE;
DO $$
BEGIN
    INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx, active)
    VALUES ('ca560000-0000-0000-0000-0000000000f0','fully',999,true);
    RAISE EXCEPTION '[FAIL][4b] a SECOND active fee for the pair was accepted — the partial unique index is not enforcing one-active';
EXCEPTION
    WHEN unique_violation THEN
        RAISE NOTICE '[PASS][4b] partial unique index rejects a second active fee for the pair (one-active invariant holds)';
END $$;

-- =========================================================================
-- [5] create_vendor_tier() end-to-end reads the AUTHORED active fee (750).
--     The organiser designates a FOOD vendor tier; its price must equal the
--     currently-active authored amount — the whole reason the write path exists.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05600000-0000-0000-0000-0000000000a0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tier_id UUID; v_price BIGINT;
BEGIN
    v_tier_id := public.create_vendor_tier(
        '56000000-0000-0000-0000-000000000001',
        'ca560000-0000-0000-0000-0000000000f0', 'Food Pitch S056', 4);

    SELECT price_ugx INTO v_price
      FROM public.gathering_tier WHERE id = v_tier_id;

    IF v_price = 750 THEN
        RAISE NOTICE '[PASS][5] create_vendor_tier priced from authored fee (price_ugx=750)';
    ELSE
        RAISE EXCEPTION '[FAIL][5] vendor tier price=% (want 750 — the active authored fee)', v_price;
    END IF;
END $$;

-- =========================================================================
-- [6] invalid trackability_tier rejected (check_violation).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.role" TO 'service_role';
SET LOCAL ROLE service_role;
DO $$
BEGIN
    PERFORM public.set_vendor_credential_fee(
        'ca560000-0000-0000-0000-0000000000f0', 'sometimes', 500);
    RAISE EXCEPTION '[FAIL][6] an invalid trackability_tier was accepted';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE '[PASS][6] invalid trackability_tier rejected (check_violation)';
END $$;

-- =========================================================================
-- [7] negative amount_ugx rejected (check_violation).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.role" TO 'service_role';
SET LOCAL ROLE service_role;
DO $$
BEGIN
    PERFORM public.set_vendor_credential_fee(
        'ca560000-0000-0000-0000-0000000000f0', 'partial_self_report', -1);
    RAISE EXCEPTION '[FAIL][7] a negative amount_ugx was accepted';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE '[PASS][7] negative amount_ugx rejected (check_violation)';
END $$;

-- =========================================================================
-- [8] unknown vendor_category rejected (no_data_found).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.role" TO 'service_role';
SET LOCAL ROLE service_role;
DO $$
BEGIN
    PERFORM public.set_vendor_credential_fee(
        'ca560000-0000-0000-0000-00000000dead', 'fully', 500);
    RAISE EXCEPTION '[FAIL][8] a fee was authored for a non-existent category';
EXCEPTION
    WHEN no_data_found THEN
        RAISE NOTICE '[PASS][8] unknown vendor_category rejected (no_data_found)';
END $$;

-- =========================================================================
-- [9] IN-FUNCTION guard teeth — a caller WITH EXECUTE (service_role) but whose
--     JWT role claim is NOT service_role is still rejected. Proves the in-function
--     guard is defense in depth beyond the EXECUTE grant, not a duplicate of it.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.role" TO 'authenticated';  -- wrong claim, on purpose
SET LOCAL ROLE service_role;                              -- has EXECUTE → enters the fn
DO $$
BEGIN
    PERFORM public.set_vendor_credential_fee(
        'ca560000-0000-0000-0000-0000000000f0', 'untrackable', 300);
    RAISE EXCEPTION '[FAIL][9] a non-service_role JWT claim was accepted — in-function guard is not firing';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][9] in-function guard rejects a non-service_role JWT claim (defense in depth)';
END $$;

-- =========================================================================
-- [10] EFFECTIVE ACL (teeth) — anon NO EXECUTE, authenticated NO EXECUTE,
--      service_role EXECUTE. Asserted on the effective ACL, not the DDL text.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN; v_svc BOOLEAN;
    v_sig TEXT := 'public.set_vendor_credential_fee(uuid, text, bigint, jsonb)';
BEGIN
    v_anon := has_function_privilege('anon',          v_sig, 'EXECUTE');
    v_auth := has_function_privilege('authenticated', v_sig, 'EXECUTE');
    v_svc  := has_function_privilege('service_role',  v_sig, 'EXECUTE');
    IF v_anon = false AND v_auth = false AND v_svc = true THEN
        RAISE NOTICE '[PASS][10] effective ACL: anon=f, authenticated=f, service_role=t';
    ELSE
        RAISE EXCEPTION '[FAIL][10] anon=% auth=% service_role=% (want f,f,t)', v_anon, v_auth, v_svc;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S056] all assertions passed — set_vendor_credential_fee authors versioned platform fees, service_role only, and create_vendor_tier reads them';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S056 suite complete (transaction rolled back; no test data persisted) ---'
