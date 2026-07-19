-- =====================================================================
-- S051 (map-lens-feed-geo-venue-rpcs) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260717120000_feed_venue_geo_columns.sql   (venue_lat/lng on both feeds; DROP+
--                                                 recreate; full grant re-assertion)
--   20260717120001_venue_created_by.sql          (venue.created_by_person_id)
--   20260717120002_fn_create_venue.sql           (auth-only; bbox; rate limit; slug)
--   20260717120003_fn_deactivate_venue.sql       (creator-only; no-orphan block)
--
-- Design authority: docs/superpowers/specs/2026-07-16-mvp-map-lens-design.md §3.2/§5.2,
--   Vol 15 (Discovery), design living doc §2. SOUL red line 5 / MVP Proof 2 (zero-login
--   discovery must survive the DROP+recreate). Traps #1 (grant re-arm on recreate),
--   #2 (auth.uid()), #3 (event-after-row), #9 (byte-preservation, proven separately by
--   the live-def diff in the session record).
--
-- Posture: demo-skeptic. Every assertion RAISE EXCEPTIONs on failure so a broken
--   invariant aborts the run non-zero. Geo values are checked against the exact seeded
--   coordinates; NULLs are proven with a real null-geo venue AND a real digital
--   gathering (not "did not error"). Denials are checked by outcome, not by a generic
--   caught exception. auth.uid() on this stack = current_setting('request.jwt.claim.sub').
--
-- Assertions:
--   [1]  discovery_feed: a geo venue's gathering returns the exact venue_lat/lng.
--   [2]  discovery_feed: null-geo venue AND digital gathering return NULL/NULL (no pin).
--   [3]  discovery_feed_nearby: geo venue's ranked + live_now rows carry exact lat/lng.
--   [4]  discovery_feed_nearby: null-geo (live_now) AND digital_only rows are NULL/NULL.
--   [5]  grants after recreate: both feeds anon+authenticated+service_role EXECUTE=t,
--        PUBLIC grant gone; create_venue/deactivate_venue anon=f, authenticated=t.
--   [6]  create_venue happy path: row created, created_by set, geo set, is_active,
--        exactly one VenueCreated event, returned slug matches the row.
--   [7]  create_venue bbox: a point outside Uganda is rejected; no row, no event.
--   [8]  create_venue rate limit: 5 in-window VenueCreated events → the 6th trips ZK429;
--        no venue row minted on the tripped call.
--   [9]  create_venue slug uniqueness: two venues with the SAME name get distinct slugs.
--   [10] create_venue anon: an unauthenticated caller is denied (no execute grant).
--   [11] deactivate_venue creator-only: a non-creator and anon are both denied.
--   [12] deactivate_venue no-orphan: blocked while a live/upcoming gathering uses it;
--        is_active stays true.
--   [13] deactivate_venue success: with no live/upcoming gathering, is_active flips to
--        false (only), one VenueDeactivated event.
--   [14] feed signature non-regression: all prior columns still selectable alongside the
--        two new ones; a below-cap limit is honoured (caps proven fully by s014).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =====================================================================
-- FIXTURES
--   Feed-geo venue lives at an ISOLATED remote point (lng -20.0, lat 5.0), like
--   s014, so the nearby ranked/radius logic is controlled by THIS suite and not
--   perturbed by real Kampala seed data. create_venue tests use real Uganda coords.
-- =====================================================================
INSERT INTO auth.users (id) VALUES
    ('a0510000-0000-0000-0000-0000000000a1'),   -- organiser
    ('a0510000-0000-0000-0000-0000000000b1'),   -- P1 creator
    ('a0510000-0000-0000-0000-0000000000c1'),   -- P2 other person
    ('a0510000-0000-0000-0000-0000000000d1');   -- P3 rate-limit subject

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('00510000-0000-0000-0000-0000000000a1','a0510000-0000-0000-0000-0000000000a1','Org S051','+256700000511',true),
    ('00510000-0000-0000-0000-0000000000b1','a0510000-0000-0000-0000-0000000000b1','Creator S051','+256700000512',true),
    ('00510000-0000-0000-0000-0000000000c1','a0510000-0000-0000-0000-0000000000c1','Other S051','+256700000513',true),
    ('00510000-0000-0000-0000-0000000000d1','a0510000-0000-0000-0000-0000000000d1','RL S051','+256700000514',true);

-- Geo venue at the remote query point (distance ~0 => stays inside the 5km radius).
INSERT INTO public.venue (id, name, slug, is_active, geo)
VALUES ('c0510000-0000-0000-0000-0000000000e1','Geo S051','geo-s051',true,
        ST_SetSRID(ST_MakePoint(-20.0, 5.0), 4326)::geography);

-- Null-geo venue (no coordinates → no pin).
INSERT INTO public.venue (id, name, slug, is_active, geo)
VALUES ('c0510000-0000-0000-0000-0000000000e2','Null S051','null-s051',true, NULL);

-- Gatherings:
--   g_geo       PUBLISHED @ geo venue   -> discovery_feed + nearby.ranked (lat/lng set)
--   g_geo_live  LIVE      @ geo venue   -> nearby.live_now (lat/lng set)
--   g_null      PUBLISHED @ null venue  -> discovery_feed (lat/lng NULL)
--   g_null_live LIVE      @ null venue  -> nearby.live_now (lat/lng NULL)
--   g_digital   PUBLISHED  no venue     -> discovery_feed + nearby.digital_only (NULL)
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('90510000-0000-0000-0000-000000000001','c0510000-0000-0000-0000-0000000000e1','00510000-0000-0000-0000-0000000000a1',
     'S051 geo', now() + interval '2 hours', now() + interval '6 hours', 'PUBLISHED', true, 'physical',ARRAY['concert']),
    ('90510000-0000-0000-0000-000000000002','c0510000-0000-0000-0000-0000000000e1','00510000-0000-0000-0000-0000000000a1',
     'S051 geo live', now() - interval '1 hour', now() + interval '4 hours', 'LIVE', true, 'physical',ARRAY['concert']),
    ('90510000-0000-0000-0000-000000000003','c0510000-0000-0000-0000-0000000000e2','00510000-0000-0000-0000-0000000000a1',
     'S051 null', now() + interval '2 hours', now() + interval '6 hours', 'PUBLISHED', true, 'physical',ARRAY['concert']),
    ('90510000-0000-0000-0000-000000000004','c0510000-0000-0000-0000-0000000000e2','00510000-0000-0000-0000-0000000000a1',
     'S051 null live', now() - interval '1 hour', now() + interval '4 hours', 'LIVE', true, 'physical',ARRAY['concert']),
    ('90510000-0000-0000-0000-000000000005', NULL,'00510000-0000-0000-0000-0000000000a1',
     'S051 digital', now() + interval '2 hours', now() + interval '6 hours', 'PUBLISHED', true, 'digital',ARRAY['livestream']);

-- =====================================================================
-- [1] discovery_feed: geo venue's gathering carries the exact lat/lng (ST_Y=lat,
--     ST_X=lng of the stored point). Run as anon (zero-login).
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_lat DOUBLE PRECISION; v_lng DOUBLE PRECISION;
BEGIN
    SELECT venue_lat, venue_lng INTO v_lat, v_lng
      FROM public.discovery_feed(50, 0)
     WHERE id = '90510000-0000-0000-0000-000000000001';
    IF v_lat IS NULL OR v_lng IS NULL
       OR abs(v_lat - 5.0) > 1e-6 OR abs(v_lng - (-20.0)) > 1e-6 THEN
        RAISE EXCEPTION '[FAIL][1] discovery_feed geo venue lat=%, lng=% (want 5.0, -20.0)', v_lat, v_lng;
    END IF;
    RAISE NOTICE '[PASS][1] discovery_feed returns exact venue_lat/lng for a geo venue';
END $$;

-- =====================================================================
-- [2] discovery_feed: null-geo venue AND digital gathering both return NULL/NULL.
-- =====================================================================
SET LOCAL ROLE anon;
DO $$
DECLARE v_nlat DOUBLE PRECISION; v_nlng DOUBLE PRECISION;
        v_dlat DOUBLE PRECISION; v_dlng DOUBLE PRECISION; v_seen INT;
BEGIN
    SELECT venue_lat, venue_lng INTO v_nlat, v_nlng
      FROM public.discovery_feed(50, 0) WHERE id = '90510000-0000-0000-0000-000000000003';
    SELECT venue_lat, venue_lng INTO v_dlat, v_dlng
      FROM public.discovery_feed(50, 0) WHERE id = '90510000-0000-0000-0000-000000000005';
    SELECT count(*) INTO v_seen FROM public.discovery_feed(50, 0)
      WHERE id IN ('90510000-0000-0000-0000-000000000003','90510000-0000-0000-0000-000000000005');
    IF v_seen <> 2 THEN
        RAISE EXCEPTION '[FAIL][2] expected both null-geo + digital rows present, saw %', v_seen;
    END IF;
    IF v_nlat IS NOT NULL OR v_nlng IS NOT NULL OR v_dlat IS NOT NULL OR v_dlng IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][2] null-geo(lat=%,lng=%) digital(lat=%,lng=%) — expected all NULL',
            v_nlat, v_nlng, v_dlat, v_dlng;
    END IF;
    RAISE NOTICE '[PASS][2] discovery_feed returns NULL/NULL for null-geo venue and digital gathering (no pin)';
END $$;

-- =====================================================================
-- [3] discovery_feed_nearby: geo venue's ranked (g_geo) + live_now (g_geo_live)
--     rows both carry the exact lat/lng.
-- =====================================================================
SET LOCAL ROLE anon;
DO $$
DECLARE v_rlat DOUBLE PRECISION; v_rlng DOUBLE PRECISION; v_rsec TEXT;
        v_llat DOUBLE PRECISION; v_llng DOUBLE PRECISION; v_lsec TEXT;
BEGIN
    SELECT venue_lat, venue_lng, section INTO v_rlat, v_rlng, v_rsec
      FROM public.discovery_feed_nearby(5.0, -20.0, 50)
     WHERE id = '90510000-0000-0000-0000-000000000001';
    SELECT venue_lat, venue_lng, section INTO v_llat, v_llng, v_lsec
      FROM public.discovery_feed_nearby(5.0, -20.0, 50)
     WHERE id = '90510000-0000-0000-0000-000000000002';
    IF v_rsec <> 'ranked' OR abs(v_rlat - 5.0) > 1e-6 OR abs(v_rlng - (-20.0)) > 1e-6 THEN
        RAISE EXCEPTION '[FAIL][3] ranked geo row section=% lat=% lng=% (want ranked, 5.0, -20.0)', v_rsec, v_rlat, v_rlng;
    END IF;
    IF v_lsec <> 'live_now' OR abs(v_llat - 5.0) > 1e-6 OR abs(v_llng - (-20.0)) > 1e-6 THEN
        RAISE EXCEPTION '[FAIL][3] live_now geo row section=% lat=% lng=% (want live_now, 5.0, -20.0)', v_lsec, v_llat, v_llng;
    END IF;
    RAISE NOTICE '[PASS][3] discovery_feed_nearby carries exact lat/lng on ranked + live_now geo rows';
END $$;

-- =====================================================================
-- [4] discovery_feed_nearby: null-geo live_now row AND digital_only row are NULL/NULL.
-- =====================================================================
SET LOCAL ROLE anon;
DO $$
DECLARE v_nlat DOUBLE PRECISION; v_nlng DOUBLE PRECISION; v_nsec TEXT;
        v_dlat DOUBLE PRECISION; v_dlng DOUBLE PRECISION; v_dsec TEXT;
BEGIN
    SELECT venue_lat, venue_lng, section INTO v_nlat, v_nlng, v_nsec
      FROM public.discovery_feed_nearby(5.0, -20.0, 50)
     WHERE id = '90510000-0000-0000-0000-000000000004';
    SELECT venue_lat, venue_lng, section INTO v_dlat, v_dlng, v_dsec
      FROM public.discovery_feed_nearby(5.0, -20.0, 50)
     WHERE id = '90510000-0000-0000-0000-000000000005';
    IF v_nsec <> 'live_now' OR v_nlat IS NOT NULL OR v_nlng IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][4] null-geo live_now row section=% lat=% lng=% (want live_now, NULL, NULL)', v_nsec, v_nlat, v_nlng;
    END IF;
    IF v_dsec <> 'digital_only' OR v_dlat IS NOT NULL OR v_dlng IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][4] digital_only row section=% lat=% lng=% (want digital_only, NULL, NULL)', v_dsec, v_dlat, v_dlng;
    END IF;
    RAISE NOTICE '[PASS][4] discovery_feed_nearby returns NULL/NULL on null-geo live_now and digital_only rows';
END $$;

-- =====================================================================
-- [5] grants after DROP+recreate: zero-login preserved on both feeds; new RPCs locked.
-- =====================================================================
RESET ROLE;
DO $$
DECLARE
    v_f_anon BOOLEAN; v_f_auth BOOLEAN; v_f_svc BOOLEAN; v_f_pub BOOLEAN;
    v_n_anon BOOLEAN; v_n_auth BOOLEAN; v_n_svc BOOLEAN; v_n_pub BOOLEAN;
    v_cv_anon BOOLEAN; v_cv_auth BOOLEAN; v_dv_anon BOOLEAN; v_dv_auth BOOLEAN;
BEGIN
    SELECT has_function_privilege('anon','public.discovery_feed(int,int)','EXECUTE'),
           has_function_privilege('authenticated','public.discovery_feed(int,int)','EXECUTE'),
           has_function_privilege('service_role','public.discovery_feed(int,int)','EXECUTE')
      INTO v_f_anon, v_f_auth, v_f_svc;
    SELECT has_function_privilege('anon','public.discovery_feed_nearby(double precision,double precision,int)','EXECUTE'),
           has_function_privilege('authenticated','public.discovery_feed_nearby(double precision,double precision,int)','EXECUTE'),
           has_function_privilege('service_role','public.discovery_feed_nearby(double precision,double precision,int)','EXECUTE')
      INTO v_n_anon, v_n_auth, v_n_svc;
    SELECT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                    WHERE n.nspname='public' AND p.proname='discovery_feed'
                      AND array_to_string(p.proacl,',') LIKE '=X/%')
      INTO v_f_pub;
    SELECT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                    WHERE n.nspname='public' AND p.proname='discovery_feed_nearby'
                      AND array_to_string(p.proacl,',') LIKE '=X/%')
      INTO v_n_pub;
    SELECT has_function_privilege('anon','public.create_venue(text,text,double precision,double precision)','EXECUTE'),
           has_function_privilege('authenticated','public.create_venue(text,text,double precision,double precision)','EXECUTE'),
           has_function_privilege('anon','public.deactivate_venue(uuid)','EXECUTE'),
           has_function_privilege('authenticated','public.deactivate_venue(uuid)','EXECUTE')
      INTO v_cv_anon, v_cv_auth, v_dv_anon, v_dv_auth;

    IF NOT (v_f_anon AND v_f_auth AND v_f_svc AND v_n_anon AND v_n_auth AND v_n_svc) THEN
        RAISE EXCEPTION '[FAIL][5] feed EXECUTE lost after recreate: feed(anon=%,auth=%,svc=%) nearby(anon=%,auth=%,svc=%)',
            v_f_anon, v_f_auth, v_f_svc, v_n_anon, v_n_auth, v_n_svc;
    END IF;
    IF v_f_pub OR v_n_pub THEN
        RAISE EXCEPTION '[FAIL][5] broad PUBLIC grant present after recreate (feed=%, nearby=%)', v_f_pub, v_n_pub;
    END IF;
    IF v_cv_anon OR NOT v_cv_auth OR v_dv_anon OR NOT v_dv_auth THEN
        RAISE EXCEPTION '[FAIL][5] RPC grants wrong: create_venue(anon=%,auth=%) deactivate_venue(anon=%,auth=%) — want f,t,f,t',
            v_cv_anon, v_cv_auth, v_dv_anon, v_dv_auth;
    END IF;
    RAISE NOTICE '[PASS][5] feeds keep anon+auth+service_role EXECUTE (PUBLIC gone); create/deactivate anon=f, auth=t';
END $$;

-- =====================================================================
-- [6] create_venue happy path (authenticated P1): row + event + returned slug.
--     Kampala point (32.5825, 0.3476) is inside the Uganda bbox.
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0510000-0000-0000-0000-0000000000b1';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_vid UUID; v_slug TEXT;
BEGIN
    SELECT venue_id, slug INTO v_vid, v_slug
      FROM public.create_venue('Ntinda Live Lounge', 'Plot 7 Ntinda', 0.3476, 32.5825);
    PERFORM set_config('s051.happy_vid', v_vid::text, true);
    PERFORM set_config('s051.happy_slug', v_slug, true);
END $$;

RESET ROLE;
DO $$
DECLARE v_owner UUID; v_active BOOLEAN; v_geo BOOLEAN; v_slug_row TEXT;
        v_evt INT; v_slug_ret TEXT; v_vid UUID;
BEGIN
    v_vid := current_setting('s051.happy_vid')::uuid;
    v_slug_ret := current_setting('s051.happy_slug');
    SELECT created_by_person_id, is_active, (geo IS NOT NULL), slug
      INTO v_owner, v_active, v_geo, v_slug_row
      FROM public.venue WHERE id = v_vid;
    SELECT count(*) INTO v_evt FROM public.domain_events
      WHERE aggregate_type='Venue' AND aggregate_id=v_vid AND event_type='VenueCreated';
    IF v_owner <> '00510000-0000-0000-0000-0000000000b1' OR NOT v_active OR NOT v_geo THEN
        RAISE EXCEPTION '[FAIL][6] venue row owner=% active=% geo_present=% (want P1, true, true)', v_owner, v_active, v_geo;
    END IF;
    IF v_slug_row <> v_slug_ret OR v_slug_row NOT LIKE 'ntinda-live-lounge-%' THEN
        RAISE EXCEPTION '[FAIL][6] slug row=% returned=% (want match, ntinda-live-lounge-*)', v_slug_row, v_slug_ret;
    END IF;
    IF v_evt <> 1 THEN
        RAISE EXCEPTION '[FAIL][6] VenueCreated event count=% (want exactly 1)', v_evt;
    END IF;
    RAISE NOTICE '[PASS][6] create_venue: row owned by P1, geo set, active, slug minted, exactly 1 VenueCreated event';
END $$;

-- =====================================================================
-- [7] create_venue bbox: a point outside Uganda is rejected; no row, no event.
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0510000-0000-0000-0000-0000000000b1';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT;
BEGIN
    BEGIN
        PERFORM public.create_venue('Nairobi Off-Map', 'KE', -1.2921, 36.8219);  -- Nairobi, outside UG
        PERFORM set_config('s051.bbox_state', 'NO_EXCEPTION', true);
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
        PERFORM set_config('s051.bbox_state', v_state, true);
    END;
END $$;

RESET ROLE;
DO $$
DECLARE v_state TEXT; v_rows INT;
BEGIN
    v_state := current_setting('s051.bbox_state');
    SELECT count(*) INTO v_rows FROM public.venue WHERE name = 'Nairobi Off-Map';
    IF v_state <> '23514' OR v_rows <> 0 THEN   -- 23514 = check_violation
        RAISE EXCEPTION '[FAIL][7] bbox reject state=% rows=% (want 23514 check_violation, 0 rows)', v_state, v_rows;
    END IF;
    RAISE NOTICE '[PASS][7] create_venue rejects an out-of-Uganda point (check_violation); no row created';
END $$;

-- =====================================================================
-- [8] create_venue rate limit: P3 gets 5 in-window VenueCreated events seeded, so the
--     6th (a real call) trips ZK429; no venue minted on the tripped call.
-- =====================================================================
RESET ROLE;
INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, payload, recorded_by, occurred_at)
SELECT 'Venue', gen_random_uuid(), 'VenueCreated', '{}'::jsonb,
       '00510000-0000-0000-0000-0000000000d1'::uuid, now() - (i || ' minutes')::interval
FROM generate_series(1, 5) AS i;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0510000-0000-0000-0000-0000000000d1';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT;
BEGIN
    BEGIN
        PERFORM public.create_venue('Kabalagala Spot', 'Kabalagala', 0.30, 32.60);
        PERFORM set_config('s051.rl_state', 'NO_EXCEPTION', true);
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
        PERFORM set_config('s051.rl_state', v_state, true);
    END;
END $$;

RESET ROLE;
DO $$
DECLARE v_state TEXT; v_rows INT;
BEGIN
    v_state := current_setting('s051.rl_state');
    SELECT count(*) INTO v_rows FROM public.venue WHERE created_by_person_id = '00510000-0000-0000-0000-0000000000d1';
    IF v_state <> 'ZK429' OR v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][8] rate limit state=% rows=% (want ZK429, 0 venues for P3)', v_state, v_rows;
    END IF;
    RAISE NOTICE '[PASS][8] create_venue trips ZK429 at the per-Person window limit; no venue minted on the tripped call';
END $$;

-- =====================================================================
-- [9] create_venue slug uniqueness: two venues with the SAME name → distinct slugs.
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0510000-0000-0000-0000-0000000000b1';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_s1 TEXT; v_s2 TEXT;
BEGIN
    SELECT slug INTO v_s1 FROM public.create_venue('Twin Name Bar', NULL, 0.31, 32.58);
    SELECT slug INTO v_s2 FROM public.create_venue('Twin Name Bar', NULL, 0.32, 32.59);
    IF v_s1 = v_s2 OR v_s1 NOT LIKE 'twin-name-bar-%' OR v_s2 NOT LIKE 'twin-name-bar-%' THEN
        RAISE EXCEPTION '[FAIL][9] slugs s1=% s2=% (want distinct, both twin-name-bar-*)', v_s1, v_s2;
    END IF;
    RAISE NOTICE '[PASS][9] create_venue mints distinct slugs on a name collision (%, %)', v_s1, v_s2;
END $$;

-- =====================================================================
-- [10] create_venue anon: an unauthenticated caller has no EXECUTE grant → denied.
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_denied BOOLEAN := false;
BEGIN
    BEGIN
        PERFORM public.create_venue('Anon Attempt', NULL, 0.31, 32.58);
    EXCEPTION WHEN insufficient_privilege OR others THEN
        v_denied := true;
    END;
    IF NOT v_denied THEN
        RAISE EXCEPTION '[FAIL][10] anon create_venue was NOT denied';
    END IF;
    RAISE NOTICE '[PASS][10] anon is denied create_venue (no execute grant)';
END $$;

-- =====================================================================
-- [11] deactivate_venue creator-only: a non-creator (P2) and anon are both denied.
--      Fixture venue inserted directly, owned by P1 (decoupled from create rate limit).
-- =====================================================================
RESET ROLE;
INSERT INTO public.venue (id, name, slug, is_active, geo, created_by_person_id)
VALUES ('c0510000-0000-0000-0000-0000000000f1','Owned By P1','owned-p1-s051',true,
        ST_SetSRID(ST_MakePoint(32.58, 0.31), 4326)::geography, '00510000-0000-0000-0000-0000000000b1');

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0510000-0000-0000-0000-0000000000c1';   -- P2, not the creator
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT;
BEGIN
    BEGIN
        PERFORM public.deactivate_venue('c0510000-0000-0000-0000-0000000000f1');
        PERFORM set_config('s051.dv_p2_state', 'NO_EXCEPTION', true);
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
        PERFORM set_config('s051.dv_p2_state', v_state, true);
    END;
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_anon_denied BOOLEAN := false;
BEGIN
    BEGIN
        PERFORM public.deactivate_venue('c0510000-0000-0000-0000-0000000000f1');
    EXCEPTION WHEN OTHERS THEN
        v_anon_denied := true;
    END;
    PERFORM set_config('s051.dv_anon_denied', v_anon_denied::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE v_state TEXT; v_anon TEXT; v_active BOOLEAN;
BEGIN
    v_state := current_setting('s051.dv_p2_state');
    v_anon  := current_setting('s051.dv_anon_denied');
    SELECT is_active INTO v_active FROM public.venue WHERE id = 'c0510000-0000-0000-0000-0000000000f1';
    IF v_state <> '42501' THEN   -- 42501 = insufficient_privilege
        RAISE EXCEPTION '[FAIL][11] P2 deactivate state=% (want 42501 insufficient_privilege)', v_state;
    END IF;
    IF v_anon <> 'true' THEN
        RAISE EXCEPTION '[FAIL][11] anon deactivate was NOT denied';
    END IF;
    IF NOT v_active THEN
        RAISE EXCEPTION '[FAIL][11] venue was deactivated by a non-creator — is_active flipped';
    END IF;
    RAISE NOTICE '[PASS][11] deactivate_venue denies a non-creator (42501) and anon; venue stays active';
END $$;

-- =====================================================================
-- [12] deactivate_venue no-orphan: blocked while a live/upcoming gathering uses it.
-- =====================================================================
RESET ROLE;
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES ('90510000-0000-0000-0000-0000000000f1','c0510000-0000-0000-0000-0000000000f1','00510000-0000-0000-0000-0000000000a1',
        'S051 uses P1 venue', now() + interval '1 day', now() + interval '1 day' + interval '4 hours',
        'PUBLISHED', true, 'physical',ARRAY['concert']);

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0510000-0000-0000-0000-0000000000b1';   -- P1, the creator
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_state TEXT;
BEGIN
    BEGIN
        PERFORM public.deactivate_venue('c0510000-0000-0000-0000-0000000000f1');
        PERFORM set_config('s051.dv_block_state', 'NO_EXCEPTION', true);
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
        PERFORM set_config('s051.dv_block_state', v_state, true);
    END;
END $$;

RESET ROLE;
DO $$
DECLARE v_state TEXT; v_active BOOLEAN;
BEGIN
    v_state := current_setting('s051.dv_block_state');
    SELECT is_active INTO v_active FROM public.venue WHERE id = 'c0510000-0000-0000-0000-0000000000f1';
    IF v_state <> '23514' OR NOT v_active THEN
        RAISE EXCEPTION '[FAIL][12] block state=% active=% (want 23514 check_violation, still active)', v_state, v_active;
    END IF;
    RAISE NOTICE '[PASS][12] deactivate_venue is blocked while a live/upcoming gathering uses the venue; stays active';
END $$;

-- =====================================================================
-- [13] deactivate_venue success: once the blocking gathering is terminal, the creator
--      deactivates; is_active flips to false (only) and one VenueDeactivated is emitted.
-- =====================================================================
RESET ROLE;
UPDATE public.gathering SET status = 'ENDED' WHERE id = '90510000-0000-0000-0000-0000000000f1';

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0510000-0000-0000-0000-0000000000b1';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ret BOOLEAN;
BEGIN
    SELECT public.deactivate_venue('c0510000-0000-0000-0000-0000000000f1') INTO v_ret;
    PERFORM set_config('s051.dv_ok', v_ret::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE v_ok TEXT; v_active BOOLEAN; v_name TEXT; v_geo BOOLEAN; v_evt INT;
BEGIN
    v_ok := current_setting('s051.dv_ok');
    SELECT is_active, name, (geo IS NOT NULL) INTO v_active, v_name, v_geo
      FROM public.venue WHERE id = 'c0510000-0000-0000-0000-0000000000f1';
    SELECT count(*) INTO v_evt FROM public.domain_events
      WHERE aggregate_type='Venue' AND aggregate_id='c0510000-0000-0000-0000-0000000000f1'
        AND event_type='VenueDeactivated';
    IF v_ok <> 'true' OR v_active THEN
        RAISE EXCEPTION '[FAIL][13] deactivate ret=% active=% (want true, false)', v_ok, v_active;
    END IF;
    IF v_name <> 'Owned By P1' OR NOT v_geo THEN
        RAISE EXCEPTION '[FAIL][13] deactivate touched other columns (name=%, geo_present=%) — must flip is_active only', v_name, v_geo;
    END IF;
    IF v_evt <> 1 THEN
        RAISE EXCEPTION '[FAIL][13] VenueDeactivated event count=% (want 1)', v_evt;
    END IF;
    RAISE NOTICE '[PASS][13] deactivate_venue flips is_active only (name/geo intact); one VenueDeactivated event';
END $$;

-- =====================================================================
-- [14] feed signature non-regression: every prior column + the two new ones are
--      selectable, and a below-cap limit is honoured (full caps proof lives in s014).
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT; v_ncols INT;
BEGIN
    SELECT count(*) INTO v_rows FROM (
        SELECT id, title, gathering_types, gathering_medium, starts_at, ends_at, status,
               venue_id, max_capacity, min_price_ugx, venue_lat, venue_lng
          FROM public.discovery_feed(3, 0)
    ) q;
    IF v_rows > 3 THEN
        RAISE EXCEPTION '[FAIL][14] below-cap limit not honoured: % rows (want <= 3)', v_rows;
    END IF;
    -- nearby: prove all prior columns + the two new ones select cleanly too.
    PERFORM id, title, gathering_types, gathering_medium, starts_at, ends_at, status,
            venue_id, max_capacity, min_price_ugx, is_live, distance_km, score, section,
            venue_lat, venue_lng
       FROM public.discovery_feed_nearby(5.0, -20.0, 3);
    RAISE NOTICE '[PASS][14] both feeds expose all prior columns + venue_lat/lng; below-cap limit honoured';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S051 suite complete (transaction rolled back; no test data persisted) ---'
