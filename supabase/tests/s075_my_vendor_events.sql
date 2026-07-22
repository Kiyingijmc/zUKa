-- =====================================================================
-- F032 (vendor-hub-status-c1) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session F032. Suite number: s075 (s074 highest taken; s075 free).
--
-- Scope (migration under test):
--   20260722120000_fn_my_vendor_events.sql
--     my_vendor_events() — SECURITY DEFINER, own-team-scoped list of the gatherings
--     the caller's vendor team(s) hold a vendor credential in. OWN-EVENTS-ONLY (a
--     caller never sees a gathering it is not itself registered for). Bucket order
--     live -> upcoming -> past.
--
-- WHY (C1's door): F009's vendor console is reachable only by `zuka://g/<id>/vendors`
--   — a vendor cannot find it. This RPC backs the `/vendor` "My events" list that
--   gives the console a door. The load-bearing invariant is the ACCESS-CONTROL
--   BOUNDARY — a vendor lists ONLY its own registered gatherings, NEVER another
--   vendor's, even when both share a venue/organiser.
--
-- FIXTURE (teeth): THREE gatherings + THREE vendor companies + one non-vendor.
--   * G1 LIVE (now-1h .. now+3h): Alpha registered (credential) + LIVE presence.
--   * G2 PUBLISHED upcoming (now+2d): Beta registered, no presence.
--   * G3 PUBLISHED but ELAPSED (ends now-1d): Alpha registered, no presence -> past.
--   Callers: A owns Alpha, B owns Beta, C is an authed Person in NO vendor company.
--     * A -> exactly {G1 (live, presence LIVE), G3 (past, presence NULL)}, live before
--            past; NEVER G2.
--     * B -> exactly {G2 (upcoming, presence NULL)}; NEVER G1/G3.
--     * C -> zero rows (non-vendor).
--   If the own-team filter ever loosens, A would see G2 and [1]/[2] break.
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1] OWN-EVENTS ONLY + BUCKET ORDER (A): caller A resolves EXACTLY {G1, G3} in
--       order live(G1) then past(G3) — NEVER Beta's G2.
--   [2] LIVE ROW SHAPE (A): G1 carries gathering_status LIVE + presence_status LIVE;
--       G3 carries presence_status NULL (registered, never checked in).
--   [3] OWN-EVENTS ONLY (B): caller B resolves EXACTLY {G2}, upcoming, presence NULL
--       — never Alpha's G1/G3. Proves the list is caller-scoped, not "all gatherings".
--   [4] NON-VENDOR GETS NOTHING: caller C (no vendor company) resolves zero rows.
--   [5] EFFECTIVE ACL (teeth): has_function_privilege shows anon=f, authenticated=t.
--   [6] ANON EXECUTE DENIED: calling as the anon role raises insufficient_privilege.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0075)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('07500000-0000-0000-0000-0000000000a0'),  -- organiser
    ('07500000-0000-0000-0000-0000000000b0'),  -- caller C (non-vendor)
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0075'),   -- caller A (owns Alpha)
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0075');   -- caller B (owns Beta)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('07500000-0000-0000-0000-0000000000aa','07500000-0000-0000-0000-0000000000a0','Organiser F032','+256700000750',true),
    ('07500000-0000-0000-0000-0000000000bb','07500000-0000-0000-0000-0000000000b0','Caller C F032','+256700000751',true),
    ('a1111111-1111-1111-1111-111111110075','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0075','Owner Alpha F032','+256700000752',true),
    ('b1111111-1111-1111-1111-111111110075','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0075','Owner Beta F032','+256700000753',true);

-- Three gatherings: G1 LIVE-now, G2 PUBLISHED-upcoming, G3 PUBLISHED-elapsed(past).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('67500000-0000-0000-0000-000000000001',NULL,'07500000-0000-0000-0000-0000000000aa',
     'F032 G1 live', now()-interval '1h', now()+interval '3h','LIVE',true,'physical',ARRAY['festival'],NULL),
    ('67500000-0000-0000-0000-000000000002',NULL,'07500000-0000-0000-0000-0000000000aa',
     'F032 G2 upcoming', now()+interval '2d', now()+interval '2d 3h','PUBLISHED',true,'physical',ARRAY['festival'],NULL),
    ('67500000-0000-0000-0000-000000000003',NULL,'07500000-0000-0000-0000-0000000000aa',
     'F032 G3 past', now()-interval '2d', now()-interval '1d','PUBLISHED',true,'physical',ARRAY['festival'],NULL);

-- Two vendor companies + a team each, via the S011 RPCs (fee_cleared DEFAULT true).
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_co UUID; v_team UUID;
BEGIN
    v_co   := public.create_vendor_company('Alpha Co F032', NULL, NULL);
    v_team := public.create_vendor_team(v_co, 'Alpha Team');
    PERFORM set_config('f032.alpha_team', v_team::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_co UUID; v_team UUID;
BEGIN
    v_co   := public.create_vendor_company('Beta Co F032', NULL, NULL);
    v_team := public.create_vendor_team(v_co, 'Beta Team');
    PERFORM set_config('f032.beta_team', v_team::text, true);
END $$;

-- Superuser fixture: vendor credentials (tickets) + one LIVE presence.
--   Alpha -> G1 (checked in, LIVE presence) and G3 (registered, no presence).
--   Beta  -> G2 (registered, no presence).
-- (Presence has no client write path; check_in_ticket is out of scope — a direct
--  insert as owner mirrors s034's superuser fixture pattern.)
RESET ROLE;
INSERT INTO public.ticket (id, gathering_id, owner_id, ticket_type, status, provenance_origin, price_ugx, vendor_team_id)
VALUES
    ('c1a75000-0000-0000-0000-000000000001','67500000-0000-0000-0000-000000000001',
     'a1111111-1111-1111-1111-111111110075','vendor','CHECKED_IN','vendor_listing_fee',500,
     current_setting('f032.alpha_team')::uuid),
    ('c1a75000-0000-0000-0000-000000000003','67500000-0000-0000-0000-000000000003',
     'a1111111-1111-1111-1111-111111110075','vendor','ISSUED','vendor_listing_fee',500,
     current_setting('f032.alpha_team')::uuid),
    ('c1b75000-0000-0000-0000-000000000002','67500000-0000-0000-0000-000000000002',
     'b1111111-1111-1111-1111-111111110075','vendor','ISSUED','vendor_listing_fee',500,
     current_setting('f032.beta_team')::uuid);

INSERT INTO public.vendor_presence (id, vendor_team_id, gathering_id, credential_id, status, activated_at)
VALUES
    ('9a750000-0000-0000-0000-000000000001',current_setting('f032.alpha_team')::uuid,
     '67500000-0000-0000-0000-000000000001','c1a75000-0000-0000-0000-000000000001','LIVE',now());

-- =========================================================================
-- [1] OWN-EVENTS ONLY + BUCKET ORDER (A): exactly {G1, G3}, live before past.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_ids UUID[];
BEGIN
    SELECT array_agg(r.gathering_id ORDER BY o) INTO v_ids
      FROM (
        SELECT gathering_id, row_number() OVER () AS o
          FROM public.my_vendor_events()
      ) r;

    IF v_ids = ARRAY['67500000-0000-0000-0000-000000000001'::uuid,
                     '67500000-0000-0000-0000-000000000003'::uuid]
    THEN
        RAISE NOTICE '[PASS][1] caller A lists EXACTLY {G1 live, G3 past} in bucket order — never Beta''s G2';
    ELSE
        RAISE EXCEPTION '[FAIL][1] A listed % (want [G1, G3] in that order)', v_ids;
    END IF;
END $$;

-- =========================================================================
-- [2] LIVE ROW SHAPE (A): G1 status LIVE + presence LIVE; G3 presence NULL.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_g1_status TEXT; v_g1_pres TEXT; v_g3_pres TEXT; v_g3_null BOOLEAN;
BEGIN
    SELECT gathering_status, presence_status INTO v_g1_status, v_g1_pres
      FROM public.my_vendor_events() WHERE gathering_id = '67500000-0000-0000-0000-000000000001';
    SELECT presence_status, presence_status IS NULL INTO v_g3_pres, v_g3_null
      FROM public.my_vendor_events() WHERE gathering_id = '67500000-0000-0000-0000-000000000003';

    IF v_g1_status = 'LIVE' AND v_g1_pres = 'LIVE' AND v_g3_null
    THEN
        RAISE NOTICE '[PASS][2] G1 -> status LIVE + presence LIVE; G3 -> presence NULL (registered, not checked in)';
    ELSE
        RAISE EXCEPTION '[FAIL][2] g1_status=% g1_pres=% g3_pres=% (want LIVE, LIVE, NULL)',
            v_g1_status, v_g1_pres, v_g3_pres;
    END IF;
END $$;

-- =========================================================================
-- [3] OWN-EVENTS ONLY (B): exactly {G2}, upcoming, presence NULL — never G1/G3.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0075';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_ct INT; v_gid UUID; v_status TEXT; v_pres_null BOOLEAN;
BEGIN
    SELECT count(*), max(r.gathering_id::text)::uuid, max(r.gathering_status),
           bool_and(r.presence_status IS NULL)
      INTO v_ct, v_gid, v_status, v_pres_null
      FROM public.my_vendor_events() r;

    IF v_ct = 1 AND v_gid = '67500000-0000-0000-0000-000000000002'
       AND v_status = 'PUBLISHED' AND v_pres_null
    THEN
        RAISE NOTICE '[PASS][3] caller B lists ONLY its own G2 (upcoming, presence NULL) — list is caller-scoped';
    ELSE
        RAISE EXCEPTION '[FAIL][3] ct=% gid=% status=% pres_null=% (want 1, G2, PUBLISHED, true)',
            v_ct, v_gid, v_status, v_pres_null;
    END IF;
END $$;

-- =========================================================================
-- [4] NON-VENDOR GETS NOTHING — caller C (no vendor company) resolves zero rows.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '07500000-0000-0000-0000-0000000000b0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct FROM public.my_vendor_events();
    IF v_ct = 0 THEN
        RAISE NOTICE '[PASS][4] non-vendor caller lists zero rows — clean empty, not a leak/error';
    ELSE
        RAISE EXCEPTION '[FAIL][4] non-vendor listed % rows (want 0)', v_ct;
    END IF;
END $$;

-- =========================================================================
-- [5] EFFECTIVE ACL (teeth) — anon NO EXECUTE, authenticated EXECUTE.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon','public.my_vendor_events()','EXECUTE');
    v_auth := has_function_privilege('authenticated','public.my_vendor_events()','EXECUTE');
    IF v_anon = false AND v_auth = true THEN
        RAISE NOTICE '[PASS][5] effective ACL: anon NO EXECUTE, authenticated EXECUTE (lock verified, not inferred)';
    ELSE
        RAISE EXCEPTION '[FAIL][5] anon_exec=% auth_exec=% (want false,true)', v_anon, v_auth;
    END IF;
END $$;

-- =========================================================================
-- [6] ANON EXECUTE DENIED — calling as the anon role raises insufficient_privilege.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.my_vendor_events();
        v_msg := 'ANON EXECUTE SUCCEEDED (LEAK)';
    EXCEPTION WHEN insufficient_privilege THEN
        v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][6] anon EXECUTE denied (insufficient_privilege) — the vendor events list is closed to anon';
    ELSE
        RAISE EXCEPTION '[FAIL][6] %', v_msg;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[F032] all assertions passed — my_vendor_events lists the caller''s OWN registered gatherings only, bucketed live/upcoming/past';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- F032 (s075) suite complete (transaction rolled back; no test data persisted) ---'
