-- =====================================================================
-- S037 (open-vendor-tiers-rpc) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S037 (open-vendor-tiers-rpc).
-- Suite number: s029 is the next free suite (s028 taken by S028).
--
-- Scope (migration under test):
--   20260715110000_fn_list_open_vendor_tiers.sql
--     list_open_vendor_tiers(p_gathering_id) — SECURITY DEFINER, vendor-membership-
--     guarded read of a gathering's OPEN vendor tiers (closes RS026 F2/N1).
--
-- WHY (RS026 F2/N1, MED — the vendor-console PREREQUISITE): after 20260709120000
--   §6 hid vendor tiers from every attendee-facing reader, no client-visible path
--   let a VENDOR discover a gathering's open vendor tiers; register_vendor_credential
--   requires a tier_id the vendor could only get out-of-band. This RPC supplies it —
--   to vendor-company members only.
--
-- FIXTURE (teeth): gathering G (PUBLISHED) carries FOUR tiers so every exclusion
--   branch is exercised against the ONE open vendor tier:
--     * attendee tier @5000  (vendor_category_id NULL)   -> excluded (not a vendor tier)
--     * OPEN vendor tier @500 (active, cap 4, sold 0)     -> the ONLY row that must return
--     * FULL vendor tier      (cap 2, sold forced to 2)   -> excluded (no capacity slack)
--     * INACTIVE vendor tier  (is_active forced false)    -> excluded (inactive)
--   plus gathering GT (status forced ENDED) with an active+open vendor tier ->
--   excluded (terminal gathering status). If the predicate ever loosens, a forbidden
--   tier surfaces and the count assertions break.
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1] MEMBER SEES OPEN TIERS: a vendor-company member calling for G gets EXACTLY
--       the one open vendor tier (tier_id, category, price 500, capacity 4,
--       slots_remaining 4) — and NONE of the attendee / full / inactive tiers.
--   [2] TERMINAL GATHERING EXCLUDED: the same member calling for GT (ENDED) gets
--       zero rows, though GT's vendor tier is itself active + has capacity.
--   [3] NON-VENDOR CALLER GETS NOTHING: an authenticated caller who belongs to no
--       vendor company gets zero rows (membership guard), even for G's open tier.
--   [4] EFFECTIVE ACL (teeth): has_function_privilege shows anon=f, authenticated=t
--       — the lock is asserted on the EFFECTIVE ACL, not inferred from the REVOKE DDL.
--       Flips red if anon ever regains EXECUTE.
--   [5] ANON EXECUTE DENIED: calling the RPC as the anon role raises
--       insufficient_privilege (defence beyond the ACL probe).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0037)
--   organiser:   owns G + GT
--   vendor owner: owns vendor_company Beta (the vendor-company MEMBER for [1]/[2])
--   attendee:    an authenticated Person in NO vendor company (the non-vendor for [3])
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('03700000-0000-0000-0000-0000000000a0'),  -- organiser
    ('03700000-0000-0000-0000-0000000000b0'),  -- non-vendor attendee
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0037');   -- vendor owner (Beta)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('03700000-0000-0000-0000-0000000000aa','03700000-0000-0000-0000-0000000000a0','Organiser S037','+256700000370',true),
    ('03700000-0000-0000-0000-0000000000bb','03700000-0000-0000-0000-0000000000b0','Attendee S037','+256700000371',true),
    ('22222222-2222-2222-2222-222222220037','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0037','Owner Beta S037','+256700000372',true);

-- G:  PUBLISHED + discoverable  -> the ticketable gathering under test.
-- GT: created PUBLISHED, forced to ENDED below -> the terminal-status exclusion case.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('63700000-0000-0000-0000-000000000001',NULL,'03700000-0000-0000-0000-0000000000aa',
     'S037 G', now()+interval '2h', now()+interval '6h','PUBLISHED',true,'digital',ARRAY['livestream'], NULL),
    ('63700000-0000-0000-0000-000000000002',NULL,'03700000-0000-0000-0000-0000000000aa',
     'S037 GT (terminal)', now()+interval '2h', now()+interval '6h','PUBLISHED',true,'digital',ARRAY['livestream'], NULL);

-- Platform reference data: FOOD, fully-trackable, credential fee 500.
INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
VALUES ('ca370000-0000-0000-0000-0000000000f0','Food S037','fully',true,1);

INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx)
VALUES ('ca370000-0000-0000-0000-0000000000f0','fully',500);

-- Vendor company Beta via the S011 RPC (fee_cleared DEFAULT true) — makes the owner
-- a vendor-company member so _vendor_company_ids_for_caller() is non-empty.
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0037';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID;
BEGIN
    v_company := public.create_vendor_company('Beta Vendor Co S037', NULL, NULL);
    PERFORM set_config('s037.company_beta', v_company::text, true);
END $$;

-- Organiser authors the four tiers on G and the vendor tier on GT.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '03700000-0000-0000-0000-0000000000a0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_open UUID; v_full UUID; v_inactive UUID; v_term UUID;
BEGIN
    PERFORM public.create_tier('63700000-0000-0000-0000-000000000001','General S037', 5000, 100, gen_random_uuid());

    v_open := public.create_vendor_tier(
        '63700000-0000-0000-0000-000000000001',
        'ca370000-0000-0000-0000-0000000000f0','Open Pitch S037', 4);
    PERFORM set_config('s037.tier_open', v_open::text, true);

    v_full := public.create_vendor_tier(
        '63700000-0000-0000-0000-000000000001',
        'ca370000-0000-0000-0000-0000000000f0','Full Pitch S037', 2);
    PERFORM set_config('s037.tier_full', v_full::text, true);

    v_inactive := public.create_vendor_tier(
        '63700000-0000-0000-0000-000000000001',
        'ca370000-0000-0000-0000-0000000000f0','Inactive Pitch S037', 4);
    PERFORM set_config('s037.tier_inactive', v_inactive::text, true);

    v_term := public.create_vendor_tier(
        '63700000-0000-0000-0000-000000000002',
        'ca370000-0000-0000-0000-0000000000f0','Terminal Pitch S037', 4);
    PERFORM set_config('s037.tier_term', v_term::text, true);
END $$;

-- Superuser-only fixture mutations that no RPC exposes: fill the FULL tier to its
-- capacity, deactivate the INACTIVE tier, and drive GT to a terminal status.
RESET ROLE;
UPDATE public.gathering_tier SET tickets_sold = 2
 WHERE id = current_setting('s037.tier_full')::uuid;
UPDATE public.gathering_tier SET is_active = false
 WHERE id = current_setting('s037.tier_inactive')::uuid;
UPDATE public.gathering SET status = 'ENDED'
 WHERE id = '63700000-0000-0000-0000-000000000002';

-- =========================================================================
-- [1] MEMBER SEES OPEN TIERS — exactly the one open vendor tier on G.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0037';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_total     INT; v_open_ct INT; v_full_ct INT; v_inact_ct INT; v_att_ct INT;
    v_price     BIGINT; v_cap INT; v_sold INT; v_slots INT; v_cat UUID;
    v_open_id   UUID := current_setting('s037.tier_open')::uuid;
BEGIN
    SELECT
        count(*),
        count(*) FILTER (WHERE r.tier_id = v_open_id),
        count(*) FILTER (WHERE r.tier_id = current_setting('s037.tier_full')::uuid),
        count(*) FILTER (WHERE r.tier_id = current_setting('s037.tier_inactive')::uuid),
        count(*) FILTER (WHERE r.vendor_category_id IS NULL),
        max(r.price_ugx)       FILTER (WHERE r.tier_id = v_open_id),
        max(r.capacity)        FILTER (WHERE r.tier_id = v_open_id),
        max(r.tickets_sold)    FILTER (WHERE r.tier_id = v_open_id),
        max(r.slots_remaining) FILTER (WHERE r.tier_id = v_open_id),
        max(r.vendor_category_id::text) FILTER (WHERE r.tier_id = v_open_id)
      INTO v_total, v_open_ct, v_full_ct, v_inact_ct, v_att_ct,
           v_price, v_cap, v_sold, v_slots, v_cat
      FROM public.list_open_vendor_tiers('63700000-0000-0000-0000-000000000001') r;

    IF v_total = 1 AND v_open_ct = 1 AND v_full_ct = 0 AND v_inact_ct = 0 AND v_att_ct = 0
       AND v_price = 500 AND v_cap = 4 AND v_sold = 0 AND v_slots = 4
       AND v_cat = 'ca370000-0000-0000-0000-0000000000f0'
    THEN
        RAISE NOTICE '[PASS][1] vendor member sees EXACTLY the open vendor tier (@500, cap 4, 4 slots); attendee/full/inactive tiers all excluded';
    ELSE
        RAISE EXCEPTION '[FAIL][1] total=% open=% full=% inact=% attendee=% price=% cap=% sold=% slots=% cat=% (want 1,1,0,0,0,500,4,0,4,food)',
            v_total, v_open_ct, v_full_ct, v_inact_ct, v_att_ct, v_price, v_cap, v_sold, v_slots, v_cat;
    END IF;
END $$;

-- =========================================================================
-- [2] TERMINAL GATHERING EXCLUDED — GT is ENDED, so its (otherwise open) vendor
--     tier must not surface, proving the gathering-status predicate bites.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0037';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct
      FROM public.list_open_vendor_tiers('63700000-0000-0000-0000-000000000002');
    IF v_ct = 0 THEN
        RAISE NOTICE '[PASS][2] terminal-status gathering (ENDED) yields zero open vendor tiers — status predicate enforced';
    ELSE
        RAISE EXCEPTION '[FAIL][2] terminal gathering returned % rows (want 0; a terminal-status tier LEAKED)', v_ct;
    END IF;
END $$;

-- =========================================================================
-- [3] NON-VENDOR CALLER GETS NOTHING — membership guard: an authenticated Person
--     in no vendor company enumerates zero vendor tiers, even for G's open tier.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '03700000-0000-0000-0000-0000000000b0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct
      FROM public.list_open_vendor_tiers('63700000-0000-0000-0000-000000000001');
    IF v_ct = 0 THEN
        RAISE NOTICE '[PASS][3] non-vendor authenticated caller sees zero vendor tiers — membership guard holds';
    ELSE
        RAISE EXCEPTION '[FAIL][3] non-vendor caller saw % rows (want 0; a non-member enumerated vendor tiers)', v_ct;
    END IF;
END $$;

-- =========================================================================
-- [4] EFFECTIVE ACL (teeth) — anon has NO EXECUTE, authenticated HAS EXECUTE.
--     Asserted on the effective ACL via has_function_privilege, not inferred from
--     the REVOKE DDL. Flips red if anon ever regains EXECUTE.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon','public.list_open_vendor_tiers(uuid)','EXECUTE');
    v_auth := has_function_privilege('authenticated','public.list_open_vendor_tiers(uuid)','EXECUTE');
    IF v_anon = false AND v_auth = true THEN
        RAISE NOTICE '[PASS][4] effective ACL: anon NO EXECUTE, authenticated EXECUTE (lock verified, not inferred)';
    ELSE
        RAISE EXCEPTION '[FAIL][4] anon_exec=% auth_exec=% (want false,true — anon must not reach vendor tiers)', v_anon, v_auth;
    END IF;
END $$;

-- =========================================================================
-- [5] ANON EXECUTE DENIED — calling the RPC as the anon role raises
--     insufficient_privilege (permission denied for function).
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.list_open_vendor_tiers('63700000-0000-0000-0000-000000000001');
        v_msg := 'ANON EXECUTE SUCCEEDED (LEAK)';   -- should never happen
    EXCEPTION WHEN insufficient_privilege THEN
        v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][5] anon EXECUTE denied (insufficient_privilege) — vendor-tier discovery is closed to anon';
    ELSE
        RAISE EXCEPTION '[FAIL][5] %', v_msg;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S037] all assertions passed — list_open_vendor_tiers surfaces open vendor tiers to vendor members only (RS026 F2/N1 closed)';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S037 suite complete (transaction rolled back; no test data persisted) ---'
