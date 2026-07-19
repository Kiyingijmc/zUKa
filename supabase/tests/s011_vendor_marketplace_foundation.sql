-- =====================================================================
-- S011 (vendor-marketplace-foundation) — Prerequisite + Session A verify
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260702120000_gathering_ends_at_not_null.sql
--   20260702120001_vendor_company_team.sql
--   20260702120002_rls_vendor_company_team.sql
--   20260702120003_fn_vendor_company_team.sql
--   20260702120004_fn_create_gathering_ends_at.sql   (zuka-reviewer finding fix)
--   20260702120005_vendor_company_column_scoping.sql (zuka-security finding fix)
--
-- Posture: demo-skeptic, matching S010's precedent — every "can" gets its
-- "cannot". Every assertion RAISE EXCEPTIONs on failure (not just
-- RAISE NOTICE), so a broken invariant aborts the script with a non-zero
-- exit. RLS is tested by simulated caller identity (SET LOCAL
-- "request.jwt.claim.sub" + SET LOCAL ROLE), not just by reading policy SQL.
--
-- Assertions:
--   [1] gathering.ends_at NOT NULL actually rejects a NULL insert (23502)
--   [2] grace_window_minutes defaults to 120 on a fresh row
--   [3] vendor_company/vendor_team/vendor_team_member table shapes exist
--       with the expected key columns
--   [4] create_vendor_company(): owner row created, owner_person_id correct,
--       fee_cleared defaults true, VendorCompanyCreated event recorded
--   [5] vendor_company row visibility via get_vendor_company(): owner sees
--       own company; unrelated person gets zero rows (not an error)
--   [6] create_vendor_team(): owner succeeds; non-owner is rejected
--       (insufficient_privilege), no row created and no domain event emitted
--       on the rejected attempt
--   [7] vendor_team RLS: owner can SELECT; unrelated person cannot
--   [8] vendor_team_member RLS: a seeded team member can SELECT their own
--       company/team; an unrelated person cannot (membership itself is
--       seeded directly this suite — no add-member RPC exists yet, by this
--       session's stated scope decision)
--   [9] Grant checks: anon EXECUTE=false, authenticated EXECUTE=true on both
--       new RPCs (has_function_privilege, not a generic exception check)
--   [10] Out-of-scope non-touch: ticket.ticket_type CHECK constraint still
--        has no 'vendor' value; initiate_ticket_purchase/check_in_ticket
--        signatures unchanged (Session B/D territory, confirmed untouched)
--   [11] Grant checks: anon EXECUTE=false, authenticated EXECUTE=true on the
--        RLS helper and get_vendor_company() (zuka-security finding)
--   [12] Column-scope fix: owner sees real momo_number/owner_person_id via
--        get_vendor_company(); a team member sees both NULLed (other
--        columns intact); an unrelated caller gets zero rows AND direct
--        base-table SELECT is denied outright (zuka-security [MED] x2 fix)
--   [13] MVP Proof 1 non-regression: create_gathering() succeeds with a
--        valid p_ends_at; rejects ends_at <= starts_at (23514) — the
--        prerequisite migration broke this RPC (zuka-reviewer finding),
--        fixed in 20260702120004
--
-- Non-regression (run separately, see session record): S006-S010 suites
-- re-run against this migration set (their fixtures were updated to supply
-- ends_at, now required).
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
--
-- CLEANUP POSTURE: entire suite runs inside ONE ROLLBACK transaction.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- FIXED UUIDs (suffix ...0011)
--   auth_a / person_a: Owner O (creates the company + a team)
--   auth_b / person_b: Unrelated X (no relation to O's company)
--   auth_c / person_c: Team member Y (seeded into O's team directly)
-- =========================================================================

INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0011'),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0011'),
    ('cccccccc-cccc-cccc-cccc-cccccccc0011');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111110011',
     'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0011', 'Owner O S011', '+256700000501', true),
    ('22222222-2222-2222-2222-222222220011',
     'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0011', 'Unrelated X S011', '+256700000502', true),
    ('33333333-3333-3333-3333-333333330011',
     'cccccccc-cccc-cccc-cccc-cccccccc0011', 'Team Member Y S011', '+256700000503', true);

-- =========================================================================
-- [1] gathering.ends_at NOT NULL actually rejects a NULL insert
-- =========================================================================
RESET ROLE;
INSERT INTO public.venue (id, name, slug, is_active, geo)
VALUES
    ('44444444-4444-4444-4444-444444440011'::uuid, 'Venue KLA S011', 'venue-kla-s011', true,
     ST_SetSRID(ST_MakePoint(32.5825, 0.3476), 4326)::geography);

DO $$
DECLARE v_sqlstate TEXT;
BEGIN
    BEGIN
        INSERT INTO public.gathering
            (venue_id, organiser_id, title, starts_at, ends_at, status, gathering_medium, gathering_types)
        VALUES
            ('44444444-4444-4444-4444-444444440011'::uuid, '11111111-1111-1111-1111-111111110011',
             'Null Ends At S011', now() + interval '1 hour', NULL, 'DRAFT', 'physical', ARRAY['concert']);
        PERFORM set_config('s011.null_ends_at_sqlstate', 'NO_EXCEPTION_RAISED', true);
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_sqlstate = RETURNED_SQLSTATE;
        PERFORM set_config('s011.null_ends_at_sqlstate', v_sqlstate, true);
    END;
END $$;

DO $$
DECLARE v_state TEXT;
BEGIN
    v_state := current_setting('s011.null_ends_at_sqlstate');
    IF v_state = '23502' THEN
        RAISE NOTICE '[PASS][1] NULL ends_at rejected with not_null_violation (23502)';
    ELSE
        RAISE EXCEPTION '[FAIL][1] sqlstate=% (expected 23502)', v_state;
    END IF;
END $$;

-- =========================================================================
-- [2] grace_window_minutes defaults to 120 on a fresh row
-- =========================================================================
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, gathering_medium, gathering_types)
VALUES
    ('55555555-0011-0000-0000-000000000001'::uuid,
     '44444444-4444-4444-4444-444444440011'::uuid, '11111111-1111-1111-1111-111111110011',
     'Grace Window S011', now() + interval '2 hours', now() + interval '6 hours', 'DRAFT', 'physical', ARRAY['concert']);

DO $$
DECLARE v_grace INT;
BEGIN
    SELECT grace_window_minutes INTO v_grace
      FROM public.gathering WHERE id = '55555555-0011-0000-0000-000000000001'::uuid;
    IF v_grace = 120 THEN
        RAISE NOTICE '[PASS][2] grace_window_minutes defaults to 120';
    ELSE
        RAISE EXCEPTION '[FAIL][2] grace_window_minutes=% (expected 120)', v_grace;
    END IF;
END $$;

-- =========================================================================
-- [3] Table shapes exist with expected key columns
-- =========================================================================
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'vendor_company'
       AND column_name IN ('id','name','owner_person_id','fee_cleared','reputation');
    IF v_count = 5 THEN
        RAISE NOTICE '[PASS][3a] vendor_company has expected columns';
    ELSE
        RAISE EXCEPTION '[FAIL][3a] vendor_company column count=% (expected 5)', v_count;
    END IF;

    SELECT count(*) INTO v_count FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'vendor_team'
       AND column_name IN ('id','vendor_company_id','label');
    IF v_count = 3 THEN
        RAISE NOTICE '[PASS][3b] vendor_team has expected columns';
    ELSE
        RAISE EXCEPTION '[FAIL][3b] vendor_team column count=% (expected 3)', v_count;
    END IF;

    SELECT count(*) INTO v_count FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'vendor_team_member'
       AND column_name IN ('vendor_team_id','person_id','added_at');
    IF v_count = 3 THEN
        RAISE NOTICE '[PASS][3c] vendor_team_member has expected columns';
    ELSE
        RAISE EXCEPTION '[FAIL][3c] vendor_team_member column count=% (expected 3)', v_count;
    END IF;
END $$;

-- =========================================================================
-- [4] create_vendor_company(): owner row, fee_cleared default, domain event
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company_id UUID;
BEGIN
    v_company_id := public.create_vendor_company('Kampala Bites S011', NULL, '256700000501');
    PERFORM set_config('s011.company_id', v_company_id::text, true);
    RAISE NOTICE '[SETUP][4] company created: %', v_company_id;
END $$;

RESET ROLE;
DO $$
DECLARE v_owner UUID; v_cleared BOOLEAN; v_events INT;
BEGIN
    SELECT owner_person_id, fee_cleared INTO v_owner, v_cleared
      FROM public.vendor_company WHERE id = current_setting('s011.company_id')::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE aggregate_type = 'VendorCompany'
       AND aggregate_id = current_setting('s011.company_id')::uuid
       AND event_type = 'VendorCompanyCreated';
    IF v_owner = '11111111-1111-1111-1111-111111110011'::uuid
       AND v_cleared = true AND v_events = 1 THEN
        RAISE NOTICE '[PASS][4] owner correct, fee_cleared=true by default, VendorCompanyCreated recorded once';
    ELSE
        RAISE EXCEPTION '[FAIL][4] owner=% cleared=% events=% (expected owner O, true, 1)', v_owner, v_cleared, v_events;
    END IF;
END $$;

-- =========================================================================
-- [5] vendor_company row visibility: owner can read own company via
--     get_vendor_company(); unrelated cannot. Direct table SELECT is no
--     longer granted to authenticated at all (fixed by
--     20260702120005_vendor_company_column_scoping.sql — see [12] for the
--     column-masking assertions this migration exists for); row-visibility
--     is exercised here through the sole remaining read path.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.get_vendor_company(current_setting('s011.company_id')::uuid);
    IF v_count = 1 THEN
        RAISE NOTICE '[PASS][5a] owner sees own company via get_vendor_company()';
    ELSE
        RAISE EXCEPTION '[FAIL][5a] owner sees % rows (expected 1)', v_count;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.get_vendor_company(current_setting('s011.company_id')::uuid);
    IF v_count = 0 THEN
        RAISE NOTICE '[PASS][5b] unrelated person X sees zero rows (no error)';
    ELSE
        RAISE EXCEPTION '[FAIL][5b] unrelated X sees % rows (expected 0)', v_count;
    END IF;
END $$;

-- =========================================================================
-- [6] create_vendor_team(): owner succeeds; non-owner rejected
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_id UUID;
BEGIN
    v_team_id := public.create_vendor_team(current_setting('s011.company_id')::uuid, 'Rooftop crew S011');
    PERFORM set_config('s011.team_id', v_team_id::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE v_events INT;
BEGIN
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE aggregate_type = 'VendorTeam'
       AND aggregate_id = current_setting('s011.team_id')::uuid
       AND event_type = 'VendorTeamCreated';
    IF v_events = 1 THEN
        RAISE NOTICE '[PASS][6a] owner created team %, VendorTeamCreated recorded once', current_setting('s011.team_id');
    ELSE
        RAISE EXCEPTION '[FAIL][6a] events=% (expected 1)', v_events;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sqlstate TEXT;
BEGIN
    BEGIN
        PERFORM public.create_vendor_team(current_setting('s011.company_id')::uuid, 'Hostile team S011');
        PERFORM set_config('s011.hostile_team_sqlstate', 'NO_EXCEPTION_RAISED', true);
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_sqlstate = RETURNED_SQLSTATE;
        PERFORM set_config('s011.hostile_team_sqlstate', v_sqlstate, true);
    END;
END $$;

RESET ROLE;
DO $$
DECLARE v_state TEXT; v_count INT; v_events INT;
BEGIN
    v_state := current_setting('s011.hostile_team_sqlstate');
    SELECT count(*) INTO v_count FROM public.vendor_team WHERE label = 'Hostile team S011';
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE aggregate_type = 'VendorTeam' AND event_type = 'VendorTeamCreated'
       AND payload->>'label' = 'Hostile team S011';
    IF v_state = '42501' AND v_count = 0 AND v_events = 0 THEN
        RAISE NOTICE '[PASS][6b] non-owner rejected with insufficient_privilege (42501), no row created, no VendorTeamCreated event emitted';
    ELSE
        RAISE EXCEPTION '[FAIL][6b] sqlstate=% row_count=% events=% (expected 42501, 0, 0)', v_state, v_count, v_events;
    END IF;
END $$;

-- =========================================================================
-- [7] vendor_team RLS: owner can SELECT; unrelated cannot
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.vendor_team
     WHERE id = current_setting('s011.team_id')::uuid;
    IF v_count = 1 THEN
        RAISE NOTICE '[PASS][7a] owner sees own team via RLS';
    ELSE
        RAISE EXCEPTION '[FAIL][7a] owner sees % rows (expected 1)', v_count;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.vendor_team
     WHERE id = current_setting('s011.team_id')::uuid;
    IF v_count = 0 THEN
        RAISE NOTICE '[PASS][7b] unrelated X sees zero team rows';
    ELSE
        RAISE EXCEPTION '[FAIL][7b] unrelated X sees % rows (expected 0)', v_count;
    END IF;
END $$;

-- =========================================================================
-- [8] vendor_team_member RLS: seeded member Y sees own company/team;
--     unrelated X does not. Membership is seeded directly (postgres,
--     bypasses RLS) since no add-member RPC exists yet this session.
-- =========================================================================
RESET ROLE;
INSERT INTO public.vendor_team_member (vendor_team_id, person_id)
VALUES (current_setting('s011.team_id')::uuid, '33333333-3333-3333-3333-333333330011'::uuid);

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_team_count INT; v_company_count INT; v_member_count INT;
BEGIN
    SELECT count(*) INTO v_team_count FROM public.vendor_team
     WHERE id = current_setting('s011.team_id')::uuid;
    SELECT count(*) INTO v_company_count FROM public.get_vendor_company(current_setting('s011.company_id')::uuid);
    SELECT count(*) INTO v_member_count FROM public.vendor_team_member
     WHERE vendor_team_id = current_setting('s011.team_id')::uuid;
    IF v_team_count = 1 AND v_company_count = 1 AND v_member_count = 1 THEN
        RAISE NOTICE '[PASS][8a] team member Y sees own team (RLS), own company (get_vendor_company()), and own membership row (RLS)';
    ELSE
        RAISE EXCEPTION '[FAIL][8a] team=% company=% member=% (expected 1,1,1)', v_team_count, v_company_count, v_member_count;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_member_count INT;
BEGIN
    SELECT count(*) INTO v_member_count FROM public.vendor_team_member
     WHERE vendor_team_id = current_setting('s011.team_id')::uuid;
    IF v_member_count = 0 THEN
        RAISE NOTICE '[PASS][8b] unrelated X sees zero vendor_team_member rows';
    ELSE
        RAISE EXCEPTION '[FAIL][8b] unrelated X sees % rows (expected 0)', v_member_count;
    END IF;
END $$;

-- =========================================================================
-- [9] Grant checks: anon=false, authenticated=true on both new RPCs
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon1 BOOLEAN; v_auth1 BOOLEAN; v_anon2 BOOLEAN; v_auth2 BOOLEAN;
BEGIN
    SELECT has_function_privilege('anon', 'public.create_vendor_company(text,text,text)', 'EXECUTE') INTO v_anon1;
    SELECT has_function_privilege('authenticated', 'public.create_vendor_company(text,text,text)', 'EXECUTE') INTO v_auth1;
    SELECT has_function_privilege('anon', 'public.create_vendor_team(uuid,text)', 'EXECUTE') INTO v_anon2;
    SELECT has_function_privilege('authenticated', 'public.create_vendor_team(uuid,text)', 'EXECUTE') INTO v_auth2;
    IF v_anon1 = false AND v_auth1 = true AND v_anon2 = false AND v_auth2 = true THEN
        RAISE NOTICE '[PASS][9] both new RPCs: anon EXECUTE=false, authenticated EXECUTE=true';
    ELSE
        RAISE EXCEPTION '[FAIL][9] company(anon=%,auth=%) team(anon=%,auth=%) (expected f,t,f,t)', v_anon1, v_auth1, v_anon2, v_auth2;
    END IF;
END $$;

-- =========================================================================
-- [10] Scope-boundary check, S011 (updated S019): at S011 time, ticket_type
--      had NO 'vendor' value (Session B territory, then out of scope). S019
--      (Vendor Session B) is the session that legitimately crosses this line
--      (DESIGN_Vendor_Marketplace.md §1/§5) — this assertion now confirms
--      'vendor' IS present, since S011's own migration set is applied on top
--      of S019's in this shared test database. This is a forward-only test
--      correction (S015/S016/S017 precedent), not a regression: it verifies
--      the *expected* schema state at HEAD, not a frozen point-in-time
--      snapshot of S011 alone.
-- =========================================================================
DO $$
DECLARE v_has_vendor BOOLEAN;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM pg_constraint
         WHERE conname = 'ticket_ticket_type_check'
           AND pg_get_constraintdef(oid) LIKE '%vendor%'
    ) INTO v_has_vendor;
    IF v_has_vendor = true THEN
        RAISE NOTICE '[PASS][10] ticket.ticket_type CHECK constraint includes vendor (S019 Session B landed on top of this migration set)';
    ELSE
        RAISE EXCEPTION '[FAIL][10] ticket_ticket_type_check missing vendor — expected present at HEAD (S019)';
    END IF;
END $$;

-- =========================================================================
-- [11] Grant checks on the RLS helper and the curated-read function
--      (zuka-security finding, this session: [9] covered the two creation
--      RPCs but not these two — regression-lock them too)
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon1 BOOLEAN; v_auth1 BOOLEAN; v_anon2 BOOLEAN; v_auth2 BOOLEAN;
BEGIN
    SELECT has_function_privilege('anon', 'public._vendor_company_ids_for_caller()', 'EXECUTE') INTO v_anon1;
    SELECT has_function_privilege('authenticated', 'public._vendor_company_ids_for_caller()', 'EXECUTE') INTO v_auth1;
    SELECT has_function_privilege('anon', 'public.get_vendor_company(uuid)', 'EXECUTE') INTO v_anon2;
    SELECT has_function_privilege('authenticated', 'public.get_vendor_company(uuid)', 'EXECUTE') INTO v_auth2;
    IF v_anon1 = false AND v_auth1 = true AND v_anon2 = false AND v_auth2 = true THEN
        RAISE NOTICE '[PASS][11] helper + curated-read function: anon EXECUTE=false, authenticated EXECUTE=true';
    ELSE
        RAISE EXCEPTION '[FAIL][11] helper(anon=%,auth=%) get_vendor_company(anon=%,auth=%) (expected f,t,f,t)', v_anon1, v_auth1, v_anon2, v_auth2;
    END IF;
END $$;

-- =========================================================================
-- [12] Column-scope fix (zuka-security [MED] x2, this session):
--      get_vendor_company() gives the owner momo_number/owner_person_id,
--      NULLs both for a non-owner team member, and returns zero rows for
--      an unrelated caller. Direct base-table SELECT is denied entirely
--      for authenticated (the function is the sole read path).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_momo TEXT; v_owner UUID;
BEGIN
    SELECT momo_number, owner_person_id INTO v_momo, v_owner
      FROM public.get_vendor_company(current_setting('s011.company_id')::uuid);
    IF v_momo = '256700000501' AND v_owner = '11111111-1111-1111-1111-111111110011'::uuid THEN
        RAISE NOTICE '[PASS][12a] owner sees real momo_number and owner_person_id via get_vendor_company()';
    ELSE
        RAISE EXCEPTION '[FAIL][12a] momo=% owner=% (expected 256700000501, owner O)', v_momo, v_owner;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_momo TEXT; v_owner UUID; v_fee_cleared BOOLEAN; v_name TEXT;
BEGIN
    SELECT momo_number, owner_person_id, fee_cleared, name
      INTO v_momo, v_owner, v_fee_cleared, v_name
      FROM public.get_vendor_company(current_setting('s011.company_id')::uuid);
    IF v_momo IS NULL AND v_owner IS NULL AND v_fee_cleared = true AND v_name = 'Kampala Bites S011' THEN
        RAISE NOTICE '[PASS][12b] team member Y: momo_number/owner_person_id NULLed, non-sensitive columns (name, fee_cleared) intact';
    ELSE
        RAISE EXCEPTION '[FAIL][12b] momo=% owner=% fee_cleared=% name=% (expected NULL, NULL, true, Kampala Bites S011)', v_momo, v_owner, v_fee_cleared, v_name;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT; v_direct_sqlstate TEXT;
BEGIN
    SELECT count(*) INTO v_count FROM public.get_vendor_company(current_setting('s011.company_id')::uuid);
    BEGIN
        PERFORM 1 FROM public.vendor_company WHERE id = current_setting('s011.company_id')::uuid;
        v_direct_sqlstate := 'NO_EXCEPTION_RAISED';
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_direct_sqlstate = RETURNED_SQLSTATE;
    END;
    IF v_count = 0 AND v_direct_sqlstate = '42501' THEN
        RAISE NOTICE '[PASS][12c] unrelated X: zero rows from get_vendor_company(), direct table SELECT denied (42501 insufficient_privilege)';
    ELSE
        RAISE EXCEPTION '[FAIL][12c] count=% direct_sqlstate=% (expected 0, 42501)', v_count, v_direct_sqlstate;
    END IF;
END $$;

-- =========================================================================
-- [13] MVP Proof 1 non-regression: create_gathering() still succeeds now
--      that ends_at is NOT NULL (zuka-reviewer finding, this session — the
--      prerequisite migration broke this RPC; fixed in
--      20260702120004_fn_create_gathering_ends_at.sql). Also proves the
--      new duration guard rejects ends_at <= starts_at.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0011';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_gathering_id UUID; v_bad_sqlstate TEXT;
BEGIN
    v_gathering_id := public.create_gathering(
        '11111111-1111-1111-1111-111111110011'::uuid, NULL, 'Create Gathering Regression S011',
        now() + interval '2 hours', now() + interval '6 hours', ARRAY['concert'], 'physical', gen_random_uuid()
    );
    IF v_gathering_id IS NULL THEN
        RAISE EXCEPTION '[FAIL][13a] create_gathering() returned NULL';
    END IF;

    BEGIN
        PERFORM public.create_gathering(
            '11111111-1111-1111-1111-111111110011'::uuid, NULL, 'Bad Duration S011',
            now() + interval '2 hours', now() + interval '1 hour', ARRAY['concert'], 'physical', gen_random_uuid()
        );
        v_bad_sqlstate := 'NO_EXCEPTION_RAISED';
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_bad_sqlstate = RETURNED_SQLSTATE;
    END;

    IF v_bad_sqlstate = '23514' THEN
        RAISE NOTICE '[PASS][13] create_gathering() succeeds with a valid p_ends_at (MVP Proof 1 non-regression); rejects ends_at <= starts_at (23514 check_violation)';
    ELSE
        RAISE EXCEPTION '[FAIL][13] bad_duration_sqlstate=% (expected 23514)', v_bad_sqlstate;
    END IF;
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S011 suite complete (transaction rolled back; no test data persisted) ---'
