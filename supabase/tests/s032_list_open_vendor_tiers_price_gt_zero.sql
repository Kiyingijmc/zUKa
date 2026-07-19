-- =====================================================================
-- S040 (vendor-tier-discovery-price-filter) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S040 (vendor-tier-discovery-price-filter-optionally).
-- Suite number: s032 is the next free suite (s031 taken by S031).
--
-- Scope (migration under test):
--   20260715140000_fn_list_open_vendor_tiers_price_gt_zero.sql
--     CREATE OR REPLACE list_open_vendor_tiers(p_gathering_id) adding the single
--     predicate `AND gt.price_ugx > 0` to the discovery WHERE clause.
--
-- WHY (discovery/registerable parity): the purchase engine _issue_pending_ticket
--   REJECTS a tier priced <= 0 (20260709120000:168-172, ERRCODE check_violation),
--   but before this migration list_open_vendor_tiers did NOT filter on price — so a
--   zero/negative-price vendor tier would APPEAR in discovery yet FAIL at
--   registration/purchase. This suite proves the discovery set now equals the
--   *registerable* set: a 0-price vendor tier is EXCLUDED, a >0 tier is INCLUDED.
--
-- FIXTURE (teeth): gathering G (PUBLISHED) carries TWO otherwise-identical ACTIVE
--   vendor tiers on the same gathering, differing ONLY in price:
--     * ZERO tier   (active, cap 4, sold 0, price forced to 0)  -> must be EXCLUDED
--     * PAID tier   (active, cap 4, sold 0, price 500 > 0)      -> must be INCLUDED
--   Both share category / activeness / capacity slack / gathering status, so the
--   ONLY thing that can exclude the ZERO tier is the new price predicate. If that
--   predicate ever regresses, the ZERO tier surfaces and [1] breaks; if the
--   predicate is too aggressive, the PAID tier vanishes and [2] breaks.
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1] ZERO-PRICE EXCLUDED: a vendor-company member calling for G does NOT see the
--       0-price vendor tier (the discovery/registerable mismatch is closed).
--   [2] POSITIVE-PRICE INCLUDED (non-regression): the same member sees EXACTLY the
--       one >0 vendor tier (price 500, cap 4, 4 slots) — a normal priced tier still
--       lists as before, and it is the ONLY row returned.
--   [3] EFFECTIVE ACL (teeth): has_function_privilege shows anon=f, authenticated=t
--       — the REVOKE … FROM PUBLIC / GRANT … TO authenticated posture is unchanged
--       by this CREATE OR REPLACE (asserted on the effective ACL, not inferred).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0040)
--   organiser:    owns G and authors the tiers
--   vendor owner: owns vendor_company (the vendor-company MEMBER caller)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('04000000-0000-0000-0000-0000000000a0'),  -- organiser
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0040');   -- vendor owner

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('04000000-0000-0000-0000-0000000000aa','04000000-0000-0000-0000-0000000000a0','Organiser S040','+256700000400',true),
    ('22222222-2222-2222-2222-222222220040','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0040','Owner Vendor S040','+256700000402',true);

-- G: PUBLISHED + discoverable -> the ticketable gathering under test.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('64000000-0000-0000-0000-000000000001',NULL,'04000000-0000-0000-0000-0000000000aa',
     'S040 G', now()+interval '2h', now()+interval '6h','PUBLISHED',true,'digital',ARRAY['livestream'], NULL);

-- Platform reference data: FOOD, fully-trackable, credential fee 500.
INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
VALUES ('ca400000-0000-0000-0000-0000000000f0','Food S040','fully',true,1);

INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx)
VALUES ('ca400000-0000-0000-0000-0000000000f0','fully',500);

-- Vendor company via the S011 RPC (fee_cleared DEFAULT true) — makes the owner a
-- vendor-company member so _vendor_company_ids_for_caller() is non-empty.
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0040';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID;
BEGIN
    v_company := public.create_vendor_company('Vendor Co S040', NULL, NULL);
    PERFORM set_config('s040.company', v_company::text, true);
END $$;

-- Organiser authors the two vendor tiers on G (both active, cap 4). Both are
-- created with the credential fee price (500); the ZERO tier's price is forced to
-- 0 below via a superuser UPDATE no RPC exposes.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '04000000-0000-0000-0000-0000000000a0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_zero UUID; v_paid UUID;
BEGIN
    v_zero := public.create_vendor_tier(
        '64000000-0000-0000-0000-000000000001',
        'ca400000-0000-0000-0000-0000000000f0','Zero Pitch S040', 4);
    PERFORM set_config('s040.tier_zero', v_zero::text, true);

    v_paid := public.create_vendor_tier(
        '64000000-0000-0000-0000-000000000001',
        'ca400000-0000-0000-0000-0000000000f0','Paid Pitch S040', 4);
    PERFORM set_config('s040.tier_paid', v_paid::text, true);
END $$;

-- Superuser-only fixture mutation: drive the ZERO tier's price to 0 (a value no RPC
-- exposes, mirroring s029's superuser fixture mutations). The PAID tier keeps 500.
RESET ROLE;
UPDATE public.gathering_tier SET price_ugx = 0
 WHERE id = current_setting('s040.tier_zero')::uuid;

-- =========================================================================
-- [1] ZERO-PRICE EXCLUDED — the 0-price vendor tier must NOT surface in discovery
--     (it would be rejected by the purchase engine, so listing it is the bug this
--     migration closes).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0040';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_zero_ct INT; v_zero_id UUID := current_setting('s040.tier_zero')::uuid;
BEGIN
    SELECT count(*) FILTER (WHERE r.tier_id = v_zero_id)
      INTO v_zero_ct
      FROM public.list_open_vendor_tiers('64000000-0000-0000-0000-000000000001') r;
    IF v_zero_ct = 0 THEN
        RAISE NOTICE '[PASS][1] 0-price vendor tier EXCLUDED from discovery (discovery = registerable set)';
    ELSE
        RAISE EXCEPTION '[FAIL][1] 0-price tier returned % row(s) (want 0; a non-registerable tier LEAKED into discovery)', v_zero_ct;
    END IF;
END $$;

-- =========================================================================
-- [2] POSITIVE-PRICE INCLUDED (non-regression) — the >0 vendor tier still lists,
--     exactly once, with its correct price/capacity/slots, and is the ONLY row.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0040';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_total INT; v_paid_ct INT; v_price BIGINT; v_cap INT; v_slots INT;
    v_paid_id UUID := current_setting('s040.tier_paid')::uuid;
BEGIN
    SELECT
        count(*),
        count(*) FILTER (WHERE r.tier_id = v_paid_id),
        max(r.price_ugx)       FILTER (WHERE r.tier_id = v_paid_id),
        max(r.capacity)        FILTER (WHERE r.tier_id = v_paid_id),
        max(r.slots_remaining) FILTER (WHERE r.tier_id = v_paid_id)
      INTO v_total, v_paid_ct, v_price, v_cap, v_slots
      FROM public.list_open_vendor_tiers('64000000-0000-0000-0000-000000000001') r;

    IF v_total = 1 AND v_paid_ct = 1 AND v_price = 500 AND v_cap = 4 AND v_slots = 4 THEN
        RAISE NOTICE '[PASS][2] >0 vendor tier still lists (total=1, price 500, cap 4, 4 slots) — no regression';
    ELSE
        RAISE EXCEPTION '[FAIL][2] total=% paid=% price=% cap=% slots=% (want 1,1,500,4,4)',
            v_total, v_paid_ct, v_price, v_cap, v_slots;
    END IF;
END $$;

-- =========================================================================
-- [3] EFFECTIVE ACL (teeth) — the CREATE OR REPLACE must not have disturbed the
--     grant posture: anon has NO EXECUTE, authenticated HAS EXECUTE. Asserted on
--     the effective ACL via has_function_privilege, not inferred from the DDL.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon','public.list_open_vendor_tiers(uuid)','EXECUTE');
    v_auth := has_function_privilege('authenticated','public.list_open_vendor_tiers(uuid)','EXECUTE');
    IF v_anon = false AND v_auth = true THEN
        RAISE NOTICE '[PASS][3] effective ACL unchanged: anon NO EXECUTE, authenticated EXECUTE';
    ELSE
        RAISE EXCEPTION '[FAIL][3] anon_exec=% auth_exec=% (want false,true — grant posture must survive OR REPLACE)', v_anon, v_auth;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S040] all assertions passed — list_open_vendor_tiers excludes 0-price vendor tiers; discovery = registerable set';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S040 suite complete (transaction rolled back; no test data persisted) ---'
