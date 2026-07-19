-- =====================================================================
-- S058 (tier-name-suggestions-rpc) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S058. Suite file: s058 (one file per feature session).
--
-- Scope (migration under test):
--   20260718140000_fn_my_tier_name_suggestions.sql
--     my_tier_name_suggestions() — SECURITY DEFINER, no params, caller-scoped via
--     auth.uid() -> person. Returns the DISTINCT trimmed names of the caller's OWN
--     ticket tiers, most-recently-used first, vendor tiers excluded, LIMIT 20.
--
-- WHY: this read seeds the §5E tier-name combobox (the F-track presets). The
--   load-bearing invariant is CALLER-ISOLATION — organiser A must see ONLY A's
--   tier names and NEVER B's. Plus: anon locked out (ACL + runtime), a person-less
--   authed caller gets a CLEAN EMPTY (never 42501), DISTINCT collapses trimmed
--   duplicates, recency orders most-recent-first, vendor tiers are excluded, a
--   blank/whitespace name is never suggested, empty-history is a clean empty, and
--   the LIMIT 20 cap is enforced.
--
-- FIXTURE (teeth): TWO organisers A and B.
--   A owns G_A1 + G_A2 with tiers spread across BOTH gatherings and time:
--     - 'Ordinary' used on G_A1 (oldest) and again on G_A2 (newest) -> DISTINCT to
--       one row, recency = the NEWEST use.
--     - 'VIP ' (trailing space) on G_A1 + 'VIP' (no space) on G_A2 -> collapse to
--       ONE trimmed 'VIP'.
--     - 'Early Bird' on G_A2, is_active = FALSE (retired) -> STILL suggested.
--     - '   ' (whitespace-only) on G_A1 -> NEVER suggested.
--     - a VENDOR tier 'Food vendor' on G_A2 -> EXCLUDED (vendor_category_id set).
--   B owns G_B with tier 'B-only tier'. A must never see it; B must never see A's.
--   C is an authenticated Person owning NO gathering (empty history).
--   D is an authenticated auth.users row with NO Person (person-less -> clean empty).
--   E owns G_E with 25 DISTINCT tier names (cap test -> exactly 20 returned).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1] CALLER-ONLY + DISTINCT + vendor/blank exclusion (A): A's suggestion SET is
--       exactly {Ordinary, VIP, Early Bird} — dup collapsed, whitespace + vendor
--       excluded, retired tier kept, none of B's names present.
--   [2] RECENCY ORDER (A): most-recently-used first. 'Ordinary' (re-used newest on
--       G_A2) ranks ahead of 'VIP' and 'Early Bird'.
--   [3] CALLER-ONLY (B): B sees exactly {B-only tier}, zero of A's names.
--   [4] ZERO-HISTORY authed (C): a Person with no tiers gets zero rows, clean.
--   [5] PERSON-LESS authed (D): an authed caller with no Person gets zero rows and
--       NO exception (not a 42501 leak-through).
--   [6] EFFECTIVE ACL (teeth): has_function_privilege anon=f, authenticated=t,
--       service_role=f (the MIGRATION_GRANT_CONVENTION 4-role lock).
--   [7] ANON EXECUTE DENIED: calling as the anon role raises insufficient_privilege.
--   [8] CAP: an organiser with 25 distinct tier names sees exactly 20 rows.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0058)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('05800000-0000-0000-0000-0000000000a0'),  -- organiser A
    ('05800000-0000-0000-0000-0000000000b0'),  -- organiser B
    ('05800000-0000-0000-0000-0000000000c0'),  -- caller C (Person, no gathering)
    ('05800000-0000-0000-0000-0000000000d0'),  -- caller D (auth.users, NO Person)
    ('05800000-0000-0000-0000-0000000000e0');  -- organiser E (cap test, 25 names)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('05800000-0000-0000-0000-0000000000aa','05800000-0000-0000-0000-0000000000a0','Organiser A S058','+256700000580',true),
    ('05800000-0000-0000-0000-0000000000bb','05800000-0000-0000-0000-0000000000b0','Organiser B S058','+256700000581',true),
    ('05800000-0000-0000-0000-0000000000cc','05800000-0000-0000-0000-0000000000c0','Caller C S058','+256700000582',true),
    -- NOTE: no Person for D (05800000-...-d0) — the person-less authed case.
    ('05800000-0000-0000-0000-0000000000ee','05800000-0000-0000-0000-0000000000e0','Organiser E S058','+256700000583',true);

-- A's two gatherings (tier names spread across BOTH -> the join must aggregate).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('61580000-0000-0000-0000-000000000001', NULL,
     '05800000-0000-0000-0000-0000000000aa','A gathering 1', now()-interval '20 days', now()-interval '20 days'+interval '3h',
     'ENDED', false,'physical',ARRAY['concert'], NULL),
    ('61580000-0000-0000-0000-000000000002', NULL,
     '05800000-0000-0000-0000-0000000000aa','A gathering 2', now()+interval '2 days', now()+interval '2 days 4h',
     'PUBLISHED', true,'physical',ARRAY['concert'], NULL);

-- B's single gathering (the cross-visibility trap).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('62580000-0000-0000-0000-000000000001', NULL,
     '05800000-0000-0000-0000-0000000000bb','B gathering', now()+interval '3 days', now()+interval '3 days 4h',
     'PUBLISHED', true,'physical',ARRAY['concert'], NULL);

-- A vendor_category for the excluded-vendor-tier trap.
INSERT INTO public.vendor_category (id, name, trackability_level)
VALUES ('7c580000-0000-0000-0000-000000000001','Food S058','fully')
ON CONFLICT (name) DO NOTHING;

-- A's tiers. created_at is set EXPLICITLY so recency is deterministic (older on
-- G_A1, newer on G_A2). The 'Ordinary' re-use on G_A2 is the NEWEST tier overall.
INSERT INTO public.gathering_tier
    (id, gathering_id, tier_name, price_ugx, is_active, vendor_category_id, created_at)
VALUES
    -- G_A1 (older uses)
    ('71580000-0000-0000-0000-000000000001','61580000-0000-0000-0000-000000000001','Ordinary',   100000, true,  NULL, now()-interval '20 days'),
    ('71580000-0000-0000-0000-000000000002','61580000-0000-0000-0000-000000000001','VIP ',       250000, true,  NULL, now()-interval '20 days'),  -- trailing space -> trims to 'VIP'
    ('71580000-0000-0000-0000-000000000003','61580000-0000-0000-0000-000000000001','   ',          5000, true,  NULL, now()-interval '20 days'),  -- whitespace-only -> excluded
    -- G_A2 (newer uses)
    ('71580000-0000-0000-0000-000000000004','61580000-0000-0000-0000-000000000002','Ordinary',   120000, true,  NULL, now()-interval '1 day'),    -- re-use -> DISTINCT, newest recency
    ('71580000-0000-0000-0000-000000000005','61580000-0000-0000-0000-000000000002','VIP',        260000, true,  NULL, now()-interval '2 days'),    -- no space -> collapses with 'VIP '
    ('71580000-0000-0000-0000-000000000006','61580000-0000-0000-0000-000000000002','Early Bird',  80000, false, NULL, now()-interval '3 days'),    -- RETIRED but still a used name
    -- vendor tier -> EXCLUDED
    ('71580000-0000-0000-0000-000000000007','61580000-0000-0000-0000-000000000002','Food vendor',  5000, true,
     '7c580000-0000-0000-0000-000000000001', now()-interval '1 hour');

-- B's tier (must never appear for A).
INSERT INTO public.gathering_tier
    (id, gathering_id, tier_name, price_ugx, is_active, vendor_category_id)
VALUES
    ('72580000-0000-0000-0000-000000000001','62580000-0000-0000-0000-000000000001','B-only tier',150000, true, NULL);

-- =========================================================================
-- [1] CALLER-ONLY + DISTINCT + vendor/blank exclusion (A).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05800000-0000-0000-0000-0000000000a0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_set TEXT[];
BEGIN
    SELECT array_agg(r.tier_name ORDER BY r.tier_name) INTO v_set
      FROM public.my_tier_name_suggestions() r;
    IF v_set = ARRAY['Early Bird','Ordinary','VIP']::text[] THEN
        RAISE NOTICE '[PASS][1] A''s set is exactly {Early Bird, Ordinary, VIP} — dup collapsed, whitespace+vendor excluded, retired kept, no B names';
    ELSE
        RAISE EXCEPTION '[FAIL][1] A saw % (want {Early Bird, Ordinary, VIP})', v_set;
    END IF;
END $$;

-- =========================================================================
-- [2] RECENCY ORDER (A) — most-recently-used first.
--   'Ordinary' re-used newest (G_A2, -1 day) -> rank 1.
--   'VIP' newest use -2 days -> rank 2. 'Early Bird' -3 days -> rank 3.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05800000-0000-0000-0000-0000000000a0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_order TEXT[];
BEGIN
    SELECT array_agg(r.tier_name ORDER BY ord) INTO v_order
      FROM (
        SELECT tier_name, row_number() OVER () AS ord
          FROM public.my_tier_name_suggestions()
      ) r;
    IF v_order = ARRAY['Ordinary','VIP','Early Bird']::text[] THEN
        RAISE NOTICE '[PASS][2] recency order holds: Ordinary (re-used newest) -> VIP -> Early Bird';
    ELSE
        RAISE EXCEPTION '[FAIL][2] order was % (want Ordinary, VIP, Early Bird)', v_order;
    END IF;
END $$;

-- =========================================================================
-- [3] CALLER-ONLY (B) — B sees exactly {B-only tier}, zero of A's names.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05800000-0000-0000-0000-0000000000b0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT; v_a INT; v_name TEXT;
BEGIN
    SELECT count(*),
           count(*) FILTER (WHERE r.tier_name IN ('Ordinary','VIP','Early Bird')),
           max(r.tier_name)
      INTO v_ct, v_a, v_name
      FROM public.my_tier_name_suggestions() r;
    IF v_ct = 1 AND v_a = 0 AND v_name = 'B-only tier' THEN
        RAISE NOTICE '[PASS][3] organiser B sees ONLY {B-only tier} — zero of A''s names leaked';
    ELSE
        RAISE EXCEPTION '[FAIL][3] B saw % rows (want 1), % of A''s (want 0), name=%', v_ct, v_a, v_name;
    END IF;
END $$;

-- =========================================================================
-- [4] ZERO-HISTORY authed (C) — a Person with no tiers gets zero rows.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05800000-0000-0000-0000-0000000000c0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct FROM public.my_tier_name_suggestions();
    IF v_ct = 0 THEN
        RAISE NOTICE '[PASS][4] a Person with no tier history gets a clean empty list';
    ELSE
        RAISE EXCEPTION '[FAIL][4] zero-history caller saw % rows (want 0)', v_ct;
    END IF;
END $$;

-- =========================================================================
-- [5] PERSON-LESS authed (D) — authed, NO Person: zero rows and NO exception.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05800000-0000-0000-0000-0000000000d0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT; v_msg TEXT := 'ok';
BEGIN
    BEGIN
        SELECT count(*) INTO v_ct FROM public.my_tier_name_suggestions();
    EXCEPTION
        WHEN insufficient_privilege THEN v_msg := '42501 LEAK-THROUGH';
        WHEN OTHERS THEN v_msg := 'unexpected: ' || SQLERRM;
    END;
    IF v_msg = 'ok' AND v_ct = 0 THEN
        RAISE NOTICE '[PASS][5] person-less authed caller gets a clean empty (zero rows, no 42501)';
    ELSE
        RAISE EXCEPTION '[FAIL][5] person-less caller: msg=% ct=% (want ok, 0)', v_msg, v_ct;
    END IF;
END $$;

-- =========================================================================
-- [6] EFFECTIVE ACL (teeth) — 4-role lock: anon=f, authenticated=t, service_role=f.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN; v_svc BOOLEAN;
BEGIN
    -- anon is a member of PUBLIC, so anon=false also proves the PUBLIC path is
    -- stripped (a surviving PUBLIC =X grant would make anon=true).
    v_anon := has_function_privilege('anon',          'public.my_tier_name_suggestions()','EXECUTE');
    v_auth := has_function_privilege('authenticated', 'public.my_tier_name_suggestions()','EXECUTE');
    v_svc  := has_function_privilege('service_role',  'public.my_tier_name_suggestions()','EXECUTE');
    IF v_anon = false AND v_auth = true AND v_svc = false THEN
        RAISE NOTICE '[PASS][6] effective ACL: anon=f, authenticated=t, service_role=f (4-role lock verified, not inferred)';
    ELSE
        RAISE EXCEPTION '[FAIL][6] anon=% auth=% svc=% (want f,t,f)', v_anon, v_auth, v_svc;
    END IF;
END $$;

-- =========================================================================
-- [7] ANON EXECUTE DENIED — calling as the anon role raises insufficient_privilege.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.my_tier_name_suggestions();
        v_msg := 'ANON EXECUTE SUCCEEDED (LEAK)';
    EXCEPTION WHEN insufficient_privilege THEN
        v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][7] anon EXECUTE denied (insufficient_privilege) — suggestions read is closed to anon';
    ELSE
        RAISE EXCEPTION '[FAIL][7] %', v_msg;
    END IF;
END $$;

-- =========================================================================
-- [8] CAP — organiser E with 25 distinct tier names sees exactly 20 rows.
-- =========================================================================
RESET ROLE;
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types)
VALUES
    ('61e80000-0000-0000-0000-000000000001', NULL, '05800000-0000-0000-0000-0000000000ee',
     'E cap gathering', now()+interval '5 days', now()+interval '5 days 4h',
     'PUBLISHED', true, 'physical', ARRAY['concert']);

INSERT INTO public.gathering_tier
    (gathering_id, tier_name, price_ugx, is_active, vendor_category_id)
SELECT '61e80000-0000-0000-0000-000000000001',
       'E tier #' || n, 1000 * n, true, NULL
  FROM generate_series(1, 25) AS n;

SET LOCAL "request.jwt.claim.sub" TO '05800000-0000-0000-0000-0000000000e0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct FROM public.my_tier_name_suggestions();
    IF v_ct = 20 THEN
        RAISE NOTICE '[PASS][8] LIMIT 20 enforced — 25 distinct names return exactly 20 rows';
    ELSE
        RAISE EXCEPTION '[FAIL][8] cap returned % rows (want 20)', v_ct;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S058] all assertions passed — my_tier_name_suggestions() is caller-scoped, anon-locked, distinct, recency-ordered, vendor-excluded, bounded';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S058 (s058) suite complete (transaction rolled back; no test data persisted) ---'
