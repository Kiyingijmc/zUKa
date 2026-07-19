-- =====================================================================
-- S014 (discovery-feed-anon-caps) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migration under test):
--   20260704110000_discovery_feed_anon_caps.sql
--     (clamps p_limit_n to [1,50] in discovery_feed + discovery_feed_nearby;
--      caps the previously-unbounded live_now / digital_only sections at 50;
--      re-states REVOKE PUBLIC / GRANT anon+authenticated footer)
-- Design authority: Vol 15 (Discovery), ADR-021 Rule 1, known-trap #7,
--   reviews R004-F4 / R008-F1. SOUL.md MVP Proof 2 (zero-login discovery).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
-- broken invariant aborts the run non-zero. Caps are PROVEN against real seeded
-- rows (>50 of each kind), not "did the function not throw".
--
-- Assertions:
--   [1]  discovery_feed: huge p_limit_n (10_000_000) with >50 discoverable rows
--        returns EXACTLY 50 (the cap) — never the whole table.
--   [2]  discovery_feed: explicit NULL p_limit_n -> bounded to the default (20),
--        NOT `LIMIT NULL` = whole table (the COALESCE hole is closed).
--   [3]  discovery_feed: zero AND negative p_limit_n each floor to EXACTLY 1 row.
--   [4]  discovery_feed: negative p_offset_n does NOT error (floored to 0) and
--        still returns the clamped first screen.
--   [5]  discovery_feed NON-REGRESSION: zero-arg default returns the first screen
--        (20 with >20 rows present); a below-cap value (30) is honoured, not
--        over-clamped (MVP Proof 2 intact, clamp doesn't break legit paging).
--   [6]  discovery_feed_nearby: huge p_limit_n -> `ranked` section EXACTLY 50.
--   [7]  discovery_feed_nearby: `live_now` section capped at 50 with >50 LIVE.
--   [8]  discovery_feed_nearby: `digital_only` section capped at 50 with >50 digital.
--   [9]  discovery_feed_nearby: below-cap p_limit_n (30) honoured on `ranked`.
--   [10] discovery_feed_nearby NON-REGRESSION: anon zero-friction geo call returns
--        a bounded, non-empty first screen (MVP Proof 2, geo path).
--   [11] discovery_feed_nearby CLAMP PARITY: NULL->20, zero/negative->1 on the
--        `ranked` section (proves the clamp idiom holds on BOTH feeds, not just one).
--   [12] grants: anon + authenticated + service_role keep EXECUTE on BOTH feeds;
--        the broad PUBLIC grant is gone (surface tightened, zero-login preserved).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =====================================================================
-- FIXTURES — an organiser, an isolated remote venue (far from any real seed
-- data so ranked/radius logic is controlled by THIS suite), and 60 each of:
--   ranked-eligible (PUBLISHED, venue-anchored, discoverable)
--   live_now        (LIVE, venue-anchored, discoverable)
--   digital_only    (PUBLISHED, no venue, discoverable)
-- 60 > 50 guarantees every cap is genuinely exercised.
-- Query point used by every nearby call: lat 5.0, lng -20.0.
-- =====================================================================
INSERT INTO auth.users (id) VALUES
    ('a14a0000-0000-0000-0000-00000000000a');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES ('a1400000-0000-0000-0000-0000000000aa','a14a0000-0000-0000-0000-00000000000a',
        'Org S014','+256700000141',true);

-- Venue AT the remote query point (distance ~0 => all 60 ranked within 5km,
-- so the radius stays at 5000 and never widens).
INSERT INTO public.venue (id, name, slug, is_active, geo)
VALUES ('c1400000-0000-0000-0000-0000000000cc','Remote S014','remote-s014',true,
        ST_SetSRID(ST_MakePoint(-20.0, 5.0), 4326)::geography);

-- 60 ranked-eligible (PUBLISHED, at the remote venue, discoverable)
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types)
SELECT gen_random_uuid(),
       'c1400000-0000-0000-0000-0000000000cc',
       'a1400000-0000-0000-0000-0000000000aa',
       'S014 ranked ' || i,
       now() + (i || ' hours')::interval,
       now() + (i || ' hours')::interval + interval '4 hours',
       'PUBLISHED', true, 'physical', ARRAY['concert']
FROM generate_series(1, 60) AS i;

-- 60 live_now (LIVE, at the remote venue, discoverable)
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types)
SELECT gen_random_uuid(),
       'c1400000-0000-0000-0000-0000000000cc',
       'a1400000-0000-0000-0000-0000000000aa',
       'S014 live ' || i,
       now() - interval '1 hour',
       now() + interval '4 hours',
       'LIVE', true, 'physical', ARRAY['concert']
FROM generate_series(1, 60) AS i;

-- 60 digital_only (PUBLISHED, NO venue, discoverable)
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types)
SELECT gen_random_uuid(),
       NULL,
       'a1400000-0000-0000-0000-0000000000aa',
       'S014 digital ' || i,
       now() + (i || ' hours')::interval,
       now() + (i || ' hours')::interval + interval '4 hours',
       'PUBLISHED', true, 'digital', ARRAY['livestream']
FROM generate_series(1, 60) AS i;

DO $$
DECLARE v_disc INT;
BEGIN
    SELECT count(*) INTO v_disc FROM public.gathering
      WHERE title LIKE 'S014 %' AND is_discoverable = true;
    IF v_disc <> 180 THEN
        RAISE EXCEPTION '[SETUP] expected 180 seeded discoverable gatherings, got %', v_disc;
    END IF;
    RAISE NOTICE '[SETUP] 180 discoverable gatherings seeded (60 ranked / 60 live / 60 digital)';
END $$;

-- All discovery calls below run as anon (zero-login).
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;

-- =====================================================================
-- [1] discovery_feed: huge p_limit_n -> exactly 50 (cap), never whole table.
-- =====================================================================
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.discovery_feed(10000000, 0);
    IF v_rows <> 50 THEN
        RAISE EXCEPTION '[FAIL][1] huge p_limit_n returned % rows (want 50 cap; >50 exist)', v_rows;
    END IF;
    RAISE NOTICE '[PASS][1] discovery_feed(10_000_000) capped to 50 rows';
END $$;

-- =====================================================================
-- [2] discovery_feed: explicit NULL p_limit_n -> 20 (default via COALESCE),
--     NOT the whole table. This is the LIMIT NULL hole the DEFAULT alone missed.
-- =====================================================================
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.discovery_feed(NULL, 0);
    IF v_rows <> 20 THEN
        RAISE EXCEPTION '[FAIL][2] NULL p_limit_n returned % rows (want 20; if 180, LIMIT NULL leaked the whole table)', v_rows;
    END IF;
    RAISE NOTICE '[PASS][2] NULL p_limit_n bounded to default 20 (COALESCE closes the LIMIT NULL hole)';
END $$;

-- =====================================================================
-- [3] discovery_feed: zero AND negative floor to exactly 1 row.
-- =====================================================================
DO $$
DECLARE v_zero INT; v_neg INT;
BEGIN
    SELECT count(*) INTO v_zero FROM public.discovery_feed(0, 0);
    SELECT count(*) INTO v_neg  FROM public.discovery_feed(-5, 0);
    IF v_zero <> 1 OR v_neg <> 1 THEN
        RAISE EXCEPTION '[FAIL][3] zero=%, negative=% (want 1 and 1 — GREATEST(1,..) floor)', v_zero, v_neg;
    END IF;
    RAISE NOTICE '[PASS][3] zero/negative p_limit_n floored to exactly 1 row';
END $$;

-- =====================================================================
-- [4] discovery_feed: negative offset does not error (floored to 0).
-- =====================================================================
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.discovery_feed(20, -10);
    IF v_rows <> 20 THEN
        RAISE EXCEPTION '[FAIL][4] neg offset returned % rows (want 20; offset floored to 0)', v_rows;
    END IF;
    RAISE NOTICE '[PASS][4] negative p_offset_n floored to 0 (no SQL error, first screen intact)';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][4] negative offset raised % (%) — expected clean clamp', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- [5] discovery_feed NON-REGRESSION (MVP Proof 2): default first screen = 20;
--     a below-cap explicit value (30) is honoured, not over-clamped.
-- =====================================================================
DO $$
DECLARE v_default INT; v_thirty INT;
BEGIN
    SELECT count(*) INTO v_default FROM public.discovery_feed();
    SELECT count(*) INTO v_thirty  FROM public.discovery_feed(30, 0);
    IF v_default <> 20 THEN
        RAISE EXCEPTION '[FAIL][5] zero-arg default returned % rows (want 20 first screen)', v_default;
    END IF;
    IF v_thirty <> 30 THEN
        RAISE EXCEPTION '[FAIL][5] below-cap 30 returned % rows (want 30 — clamp must honour legit values)', v_thirty;
    END IF;
    RAISE NOTICE '[PASS][5] default=20 (MVP Proof 2 intact); below-cap 30 honoured (not over-clamped)';
END $$;

-- =====================================================================
-- [6] discovery_feed_nearby: huge p_limit_n -> `ranked` section exactly 50.
-- =====================================================================
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows
      FROM public.discovery_feed_nearby(5.0, -20.0, 10000000)
     WHERE section = 'ranked';
    IF v_rows <> 50 THEN
        RAISE EXCEPTION '[FAIL][6] ranked section returned % rows for huge limit (want 50 cap)', v_rows;
    END IF;
    RAISE NOTICE '[PASS][6] discovery_feed_nearby ranked section capped to 50';
END $$;

-- =====================================================================
-- [7] discovery_feed_nearby: `live_now` section capped at 50 (>50 LIVE seeded).
-- =====================================================================
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows
      FROM public.discovery_feed_nearby(5.0, -20.0, 10000000)
     WHERE section = 'live_now';
    IF v_rows <> 50 THEN
        RAISE EXCEPTION '[FAIL][7] live_now section returned % rows (want 50 cap; was previously UNBOUNDED)', v_rows;
    END IF;
    RAISE NOTICE '[PASS][7] previously-unbounded live_now section now capped to 50';
END $$;

-- =====================================================================
-- [8] discovery_feed_nearby: `digital_only` section capped at 50 (>50 digital).
-- =====================================================================
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows
      FROM public.discovery_feed_nearby(5.0, -20.0, 10000000)
     WHERE section = 'digital_only';
    IF v_rows <> 50 THEN
        RAISE EXCEPTION '[FAIL][8] digital_only section returned % rows (want 50 cap; was previously UNBOUNDED)', v_rows;
    END IF;
    RAISE NOTICE '[PASS][8] previously-unbounded digital_only section now capped to 50';
END $$;

-- =====================================================================
-- [9] discovery_feed_nearby: below-cap p_limit_n (30) honoured on `ranked`.
-- =====================================================================
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows
      FROM public.discovery_feed_nearby(5.0, -20.0, 30)
     WHERE section = 'ranked';
    IF v_rows <> 30 THEN
        RAISE EXCEPTION '[FAIL][9] ranked section returned % rows for limit 30 (want 30 — honour legit values)', v_rows;
    END IF;
    RAISE NOTICE '[PASS][9] discovery_feed_nearby honours below-cap p_limit_n (30) on ranked';
END $$;

-- =====================================================================
-- [10] discovery_feed_nearby NON-REGRESSION (MVP Proof 2, geo path): anon call
--      returns a bounded, non-empty first screen. Default limit 20 -> ranked<=20,
--      each section <=50, total > 0.
-- =====================================================================
DO $$
DECLARE v_total INT; v_ranked INT;
BEGIN
    SELECT count(*) INTO v_total  FROM public.discovery_feed_nearby(5.0, -20.0);
    SELECT count(*) INTO v_ranked FROM public.discovery_feed_nearby(5.0, -20.0)
        WHERE section = 'ranked';
    IF v_total < 1 THEN
        RAISE EXCEPTION '[FAIL][10] default nearby call returned % rows (expected >= 1, zero-login geo broken)', v_total;
    END IF;
    IF v_ranked > 20 THEN
        RAISE EXCEPTION '[FAIL][10] default ranked returned % rows (want <= 20 default)', v_ranked;
    END IF;
    RAISE NOTICE '[PASS][10] anon zero-friction geo call: % rows, ranked=% (bounded, non-empty)', v_total, v_ranked;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][10] discovery_feed_nearby raised for anon: % (%)', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- [11] discovery_feed_nearby CLAMP PARITY: prove the NULL/zero/negative clamp on
--      the `ranked` section behaves identically to discovery_feed (the one place a
--      copy-paste divergence between the two feeds could hide). NULL->20, 0/-5->1.
-- =====================================================================
SET LOCAL ROLE anon;
DO $$
DECLARE v_null INT; v_zero INT; v_neg INT;
BEGIN
    SELECT count(*) INTO v_null FROM public.discovery_feed_nearby(5.0, -20.0, NULL)
        WHERE section = 'ranked';
    SELECT count(*) INTO v_zero FROM public.discovery_feed_nearby(5.0, -20.0, 0)
        WHERE section = 'ranked';
    SELECT count(*) INTO v_neg  FROM public.discovery_feed_nearby(5.0, -20.0, -5)
        WHERE section = 'ranked';
    IF v_null <> 20 THEN
        RAISE EXCEPTION '[FAIL][11] nearby NULL p_limit_n ranked=% (want 20; if 60, LIMIT NULL leaked on the ranked section)', v_null;
    END IF;
    IF v_zero <> 1 OR v_neg <> 1 THEN
        RAISE EXCEPTION '[FAIL][11] nearby ranked zero=%, neg=% (want 1 and 1 — clamp parity with discovery_feed)', v_zero, v_neg;
    END IF;
    RAISE NOTICE '[PASS][11] discovery_feed_nearby ranked clamp parity: NULL->20, zero/negative->1';
END $$;

-- =====================================================================
-- [12] grants: anon AND authenticated keep EXECUTE on BOTH feeds; service_role
--      retains its OWN explicit grant (REVOKE PUBLIC must not strip it); the broad
--      PUBLIC grant is gone (surface tightened, zero-login preserved).
-- =====================================================================
RESET ROLE;
DO $$
DECLARE
    v_f_anon BOOLEAN; v_f_auth BOOLEAN; v_f_svc BOOLEAN; v_f_pub BOOLEAN;
    v_n_anon BOOLEAN; v_n_auth BOOLEAN; v_n_svc BOOLEAN; v_n_pub BOOLEAN;
BEGIN
    SELECT has_function_privilege('anon','public.discovery_feed(int,int)','EXECUTE'),
           has_function_privilege('authenticated','public.discovery_feed(int,int)','EXECUTE'),
           has_function_privilege('service_role','public.discovery_feed(int,int)','EXECUTE')
      INTO v_f_anon, v_f_auth, v_f_svc;
    SELECT has_function_privilege('anon','public.discovery_feed_nearby(double precision,double precision,int)','EXECUTE'),
           has_function_privilege('authenticated','public.discovery_feed_nearby(double precision,double precision,int)','EXECUTE'),
           has_function_privilege('service_role','public.discovery_feed_nearby(double precision,double precision,int)','EXECUTE')
      INTO v_n_anon, v_n_auth, v_n_svc;
    -- PUBLIC grant removed: no bare-PUBLIC ("=X/") aclitem remains on either proc.
    SELECT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                    WHERE n.nspname='public' AND p.proname='discovery_feed'
                      AND array_to_string(p.proacl,',') LIKE '=X/%')
      INTO v_f_pub;
    SELECT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                    WHERE n.nspname='public' AND p.proname='discovery_feed_nearby'
                      AND array_to_string(p.proacl,',') LIKE '=X/%')
      INTO v_n_pub;

    IF NOT (v_f_anon AND v_f_auth AND v_n_anon AND v_n_auth) THEN
        RAISE EXCEPTION '[FAIL][12] EXECUTE lost: feed(anon=%,auth=%) nearby(anon=%,auth=%) — zero-login regressed',
            v_f_anon, v_f_auth, v_n_anon, v_n_auth;
    END IF;
    IF NOT (v_f_svc AND v_n_svc) THEN
        RAISE EXCEPTION '[FAIL][12] service_role lost EXECUTE (feed=%, nearby=%) — REVOKE PUBLIC stripped its implicit grant',
            v_f_svc, v_n_svc;
    END IF;
    IF v_f_pub OR v_n_pub THEN
        RAISE EXCEPTION '[FAIL][12] broad PUBLIC grant still present (feed=%, nearby=%) — footer not tightened',
            v_f_pub, v_n_pub;
    END IF;
    RAISE NOTICE '[PASS][12] anon+authenticated+service_role keep EXECUTE on both feeds; PUBLIC grant removed';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S014 suite complete (transaction rolled back; no test data persisted) ---'
