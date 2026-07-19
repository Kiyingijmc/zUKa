-- =====================================================================
-- S052 (hosting-your-gatherings-rpc) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S052. Suite file: s052 (one file per feature session).
--
-- Scope (migration under test):
--   20260717123000_fn_list_my_gatherings.sql
--     list_my_gatherings() — SECURITY DEFINER, no params, caller-scoped via
--     auth.uid() -> person. Returns ONLY the caller's gatherings ordered
--     live -> upcoming -> draft -> past, with venue_name + tier_count, LIMIT 50.
--
-- WHY: this is the organiser recovery-read (Hosting A2). The load-bearing
--   invariant is CALLER-ISOLATION — organiser X must see ONLY X's gatherings and
--   NEVER organiser Y's, even when both exist. Plus: anon locked out (ACL +
--   runtime), a person-less authed caller gets a CLEAN EMPTY (never 42501),
--   the live->upcoming->draft->past ordering holds, tier_count counts only the
--   organiser's own active tiers (0/1/n; vendor tiers excluded), and the LIMIT 50
--   cap is enforced.
--
-- FIXTURE (teeth): TWO organisers A and B.
--   A owns: G_LIVE (LIVE), G_UP (PUBLISHED, future), G_DRAFT (DRAFT), G_PAST
--           (ENDED, past). Tiers: G_UP has 2 active organiser tiers + 1 INACTIVE
--           + 1 VENDOR tier (must NOT count -> tier_count = 2); G_LIVE has 1;
--           G_DRAFT/G_PAST have 0.
--   B owns:  G_B (LIVE). A must never see G_B; B must never see any of A's.
--   C is an authenticated Person in the fixture but owns NO gathering (empty list).
--   D is an authenticated auth.users row with NO Person (person-less -> clean empty).
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--
-- Assertions:
--   [1] CALLER-ONLY (A): A sees exactly its 4 gatherings, never G_B.
--   [2] CALLER-ONLY (B): B sees exactly G_B, never any of A's — cross-visibility = 0.
--   [3] ORDERING: A's rows come back live -> upcoming -> draft -> past.
--   [4] tier_count: G_UP = 2 (inactive + vendor tiers excluded), G_LIVE = 1,
--       G_DRAFT = 0.
--   [5] venue_name: G_LIVE resolves its venue's name; a venue-less gathering is NULL.
--   [6] ZERO-GATHERING authed (C): a Person with no gatherings gets zero rows, clean.
--   [7] PERSON-LESS authed (D): an authed caller with no Person gets zero rows and
--       NO exception (not a 42501 leak-through).
--   [8] EFFECTIVE ACL (teeth): has_function_privilege anon=f, authenticated=t,
--       service_role=f (the MIGRATION_GRANT_CONVENTION 4-role lock).
--   [9] ANON EXECUTE DENIED: calling as the anon role raises insufficient_privilege.
--  [10] CAP: an organiser with 55 gatherings sees exactly 50 rows (LIMIT enforced).
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXED UUIDs (suffix ...0052)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('05200000-0000-0000-0000-0000000000a0'),  -- organiser A
    ('05200000-0000-0000-0000-0000000000b0'),  -- organiser B
    ('05200000-0000-0000-0000-0000000000c0'),  -- caller C (Person, no gathering)
    ('05200000-0000-0000-0000-0000000000d0'),  -- caller D (auth.users, NO Person)
    ('05200000-0000-0000-0000-0000000000e0');  -- organiser E (cap test, 55 gatherings)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('05200000-0000-0000-0000-0000000000aa','05200000-0000-0000-0000-0000000000a0','Organiser A S052','+256700000520',true),
    ('05200000-0000-0000-0000-0000000000bb','05200000-0000-0000-0000-0000000000b0','Organiser B S052','+256700000521',true),
    ('05200000-0000-0000-0000-0000000000cc','05200000-0000-0000-0000-0000000000c0','Caller C S052','+256700000522',true),
    -- NOTE: no Person for D (05200000-...-d0) — the person-less authed case.
    ('05200000-0000-0000-0000-0000000000ee','05200000-0000-0000-0000-0000000000e0','Organiser E S052','+256700000523',true);

-- One venue for the venue_name assertion.
INSERT INTO public.venue (id, name, slug, city, country_code, is_active)
VALUES ('5e520000-0000-0000-0000-000000000001','Kampala Serena Hotel','kampala-serena-s052','Kampala','UG',true);

-- A's four gatherings, one per ordering bucket.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    -- LIVE (venue set -> venue_name resolves)
    ('61520000-0000-0000-0000-000000000001','5e520000-0000-0000-0000-000000000001',
     '05200000-0000-0000-0000-0000000000aa','A LIVE now', now()-interval '1h', now()+interval '3h',
     'LIVE', true,'physical',ARRAY['concert'], NULL),
    -- UPCOMING (PUBLISHED, future; no venue -> venue_name NULL)
    ('61520000-0000-0000-0000-000000000002', NULL,
     '05200000-0000-0000-0000-0000000000aa','A upcoming', now()+interval '2 days', now()+interval '2 days 4h',
     'PUBLISHED', true,'physical',ARRAY['concert'], NULL),
    -- DRAFT (time in the PAST but still a draft -> must rank as draft, not past)
    ('61520000-0000-0000-0000-000000000003', NULL,
     '05200000-0000-0000-0000-0000000000aa','A draft orphan', now()-interval '5 days', now()-interval '5 days'+interval '2h',
     'DRAFT', false,'physical',ARRAY['concert'], NULL),
    -- PAST (ENDED)
    ('61520000-0000-0000-0000-000000000004', NULL,
     '05200000-0000-0000-0000-0000000000aa','A past ended', now()-interval '10 days', now()-interval '10 days'+interval '3h',
     'ENDED', false,'physical',ARRAY['concert'], NULL);

-- B's single gathering (the cross-visibility trap).
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('62520000-0000-0000-0000-000000000001', NULL,
     '05200000-0000-0000-0000-0000000000bb','B LIVE now', now()-interval '1h', now()+interval '3h',
     'LIVE', true,'physical',ARRAY['concert'], NULL);

-- Tiers: G_UP gets 2 active organiser tiers + 1 INACTIVE + 1 VENDOR (excluded);
-- G_LIVE gets 1. tier_count must therefore be G_UP=2, G_LIVE=1, others=0.
INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, is_active, vendor_category_id)
VALUES
    ('71520000-0000-0000-0000-000000000001','61520000-0000-0000-0000-000000000002','Ordinary',100000, true,  NULL),
    ('71520000-0000-0000-0000-000000000002','61520000-0000-0000-0000-000000000002','VIP',    250000, true,  NULL),
    ('71520000-0000-0000-0000-000000000003','61520000-0000-0000-0000-000000000002','Retired', 50000, false, NULL),  -- inactive: excluded
    ('71520000-0000-0000-0000-000000000005','61520000-0000-0000-0000-000000000001','General', 0,     true,  NULL);   -- G_LIVE: 1 tier

-- A vendor tier on G_UP (must NOT count toward tier_count). Needs a vendor_category.
INSERT INTO public.vendor_category (id, name, trackability_level)
VALUES ('7c520000-0000-0000-0000-000000000001','Food S052','fully')
ON CONFLICT (name) DO NOTHING;
INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, is_active, vendor_category_id)
VALUES
    ('71520000-0000-0000-0000-000000000004','61520000-0000-0000-0000-000000000002','Food vendor',5000, true,
     '7c520000-0000-0000-0000-000000000001');  -- vendor tier: excluded

-- =========================================================================
-- [1] CALLER-ONLY (A) — A sees exactly its 4 gatherings, never G_B.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05200000-0000-0000-0000-0000000000a0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT; v_b INT;
BEGIN
    SELECT count(*), count(*) FILTER (WHERE r.id = '62520000-0000-0000-0000-000000000001')
      INTO v_ct, v_b
      FROM public.list_my_gatherings() r;
    IF v_ct = 4 AND v_b = 0 THEN
        RAISE NOTICE '[PASS][1] organiser A sees exactly its 4 gatherings and never B''s';
    ELSE
        RAISE EXCEPTION '[FAIL][1] A saw % rows (want 4), of which % were B''s (want 0)', v_ct, v_b;
    END IF;
END $$;

-- =========================================================================
-- [2] CALLER-ONLY (B) — B sees exactly G_B, never any of A's (cross-visibility 0).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05200000-0000-0000-0000-0000000000b0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT; v_a INT; v_id UUID;
BEGIN
    SELECT count(*),
           count(*) FILTER (WHERE r.id::text LIKE '61520000%'),
           max(r.id::text)::uuid
      INTO v_ct, v_a, v_id
      FROM public.list_my_gatherings() r;
    IF v_ct = 1 AND v_a = 0 AND v_id = '62520000-0000-0000-0000-000000000001' THEN
        RAISE NOTICE '[PASS][2] organiser B sees ONLY G_B — zero of A''s rows leaked';
    ELSE
        RAISE EXCEPTION '[FAIL][2] B saw % rows (want 1), % of A''s (want 0), id=%', v_ct, v_a, v_id;
    END IF;
END $$;

-- =========================================================================
-- [3] ORDERING — A's rows come back live -> upcoming -> draft -> past.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05200000-0000-0000-0000-0000000000a0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_order UUID[];
BEGIN
    SELECT array_agg(r.id ORDER BY ord) INTO v_order
      FROM (
        SELECT id, row_number() OVER () AS ord
          FROM public.list_my_gatherings()
      ) r;
    IF v_order = ARRAY[
        '61520000-0000-0000-0000-000000000001',  -- LIVE
        '61520000-0000-0000-0000-000000000002',  -- UPCOMING
        '61520000-0000-0000-0000-000000000003',  -- DRAFT (past-dated but still draft)
        '61520000-0000-0000-0000-000000000004'   -- PAST
    ]::uuid[] THEN
        RAISE NOTICE '[PASS][3] ordering is live -> upcoming -> draft -> past (past-dated draft ranks as draft, not past)';
    ELSE
        RAISE EXCEPTION '[FAIL][3] order was % (want live,upcoming,draft,past)', v_order;
    END IF;
END $$;

-- =========================================================================
-- [4] tier_count — G_UP = 2 (inactive + vendor excluded), G_LIVE = 1, G_DRAFT = 0.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05200000-0000-0000-0000-0000000000a0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_up INT; v_live INT; v_draft INT;
BEGIN
    SELECT max(r.tier_count) FILTER (WHERE r.id = '61520000-0000-0000-0000-000000000002'),
           max(r.tier_count) FILTER (WHERE r.id = '61520000-0000-0000-0000-000000000001'),
           max(r.tier_count) FILTER (WHERE r.id = '61520000-0000-0000-0000-000000000003')
      INTO v_up, v_live, v_draft
      FROM public.list_my_gatherings() r;
    IF v_up = 2 AND v_live = 1 AND v_draft = 0 THEN
        RAISE NOTICE '[PASS][4] tier_count counts only active organiser tiers: G_UP=2 (inactive+vendor excluded), G_LIVE=1, G_DRAFT=0';
    ELSE
        RAISE EXCEPTION '[FAIL][4] tier_count G_UP=% (want 2) G_LIVE=% (want 1) G_DRAFT=% (want 0)', v_up, v_live, v_draft;
    END IF;
END $$;

-- =========================================================================
-- [5] venue_name — G_LIVE resolves its venue name; a venue-less gathering is NULL.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05200000-0000-0000-0000-0000000000a0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_live TEXT; v_up TEXT;
BEGIN
    SELECT max(r.venue_name) FILTER (WHERE r.id = '61520000-0000-0000-0000-000000000001'),
           max(r.venue_name) FILTER (WHERE r.id = '61520000-0000-0000-0000-000000000002')
      INTO v_live, v_up
      FROM public.list_my_gatherings() r;
    IF v_live = 'Kampala Serena Hotel' AND v_up IS NULL THEN
        RAISE NOTICE '[PASS][5] venue_name resolves for a venued gathering and is NULL for a venue-less one';
    ELSE
        RAISE EXCEPTION '[FAIL][5] G_LIVE venue=% (want Kampala Serena Hotel) G_UP venue=% (want NULL)', v_live, v_up;
    END IF;
END $$;

-- =========================================================================
-- [6] ZERO-GATHERING authed (C) — a Person with no gatherings gets zero rows.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05200000-0000-0000-0000-0000000000c0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct FROM public.list_my_gatherings();
    IF v_ct = 0 THEN
        RAISE NOTICE '[PASS][6] a Person with no gatherings gets a clean empty list';
    ELSE
        RAISE EXCEPTION '[FAIL][6] zero-gathering caller saw % rows (want 0)', v_ct;
    END IF;
END $$;

-- =========================================================================
-- [7] PERSON-LESS authed (D) — authed, NO Person: zero rows and NO exception
--     (must NOT be a 42501 leak-through).
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '05200000-0000-0000-0000-0000000000d0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT; v_msg TEXT := 'ok';
BEGIN
    BEGIN
        SELECT count(*) INTO v_ct FROM public.list_my_gatherings();
    EXCEPTION
        WHEN insufficient_privilege THEN v_msg := '42501 LEAK-THROUGH';
        WHEN OTHERS THEN v_msg := 'unexpected: ' || SQLERRM;
    END;
    IF v_msg = 'ok' AND v_ct = 0 THEN
        RAISE NOTICE '[PASS][7] person-less authed caller gets a clean empty (zero rows, no 42501)';
    ELSE
        RAISE EXCEPTION '[FAIL][7] person-less caller: msg=% ct=% (want ok, 0)', v_msg, v_ct;
    END IF;
END $$;

-- =========================================================================
-- [8] EFFECTIVE ACL (teeth) — 4-role lock: anon=f, authenticated=t, service_role=f.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN; v_svc BOOLEAN;
BEGIN
    -- anon is a member of PUBLIC, so anon=false also proves the PUBLIC path is
    -- stripped (a surviving PUBLIC =X grant would make anon=true). Three role
    -- checks therefore fully verify the 4-role REVOKE.
    v_anon := has_function_privilege('anon',           'public.list_my_gatherings()','EXECUTE');
    v_auth := has_function_privilege('authenticated',  'public.list_my_gatherings()','EXECUTE');
    v_svc  := has_function_privilege('service_role',   'public.list_my_gatherings()','EXECUTE');
    IF v_anon = false AND v_auth = true AND v_svc = false THEN
        RAISE NOTICE '[PASS][8] effective ACL: anon=f, authenticated=t, service_role=f (4-role lock verified, not inferred)';
    ELSE
        RAISE EXCEPTION '[FAIL][8] anon=% auth=% svc=% (want f,t,f)', v_anon, v_auth, v_svc;
    END IF;
END $$;

-- =========================================================================
-- [9] ANON EXECUTE DENIED — calling as the anon role raises insufficient_privilege.
-- =========================================================================
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_msg TEXT;
BEGIN
    BEGIN
        PERFORM public.list_my_gatherings();
        v_msg := 'ANON EXECUTE SUCCEEDED (LEAK)';
    EXCEPTION WHEN insufficient_privilege THEN
        v_msg := 'denied';
    END;
    IF v_msg = 'denied' THEN
        RAISE NOTICE '[PASS][9] anon EXECUTE denied (insufficient_privilege) — recovery read is closed to anon';
    ELSE
        RAISE EXCEPTION '[FAIL][9] %', v_msg;
    END IF;
END $$;

-- =========================================================================
-- [10] CAP — organiser E with 55 gatherings sees exactly 50 rows (LIMIT enforced).
-- =========================================================================
RESET ROLE;
INSERT INTO public.gathering
    (venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types)
SELECT NULL, '05200000-0000-0000-0000-0000000000ee',
       'E cap #' || n, now()+ (n || ' hours')::interval, now()+ ((n+2) || ' hours')::interval,
       'PUBLISHED', true, 'physical', ARRAY['concert']
  FROM generate_series(1, 55) AS n;

SET LOCAL "request.jwt.claim.sub" TO '05200000-0000-0000-0000-0000000000e0';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct FROM public.list_my_gatherings();
    IF v_ct = 50 THEN
        RAISE NOTICE '[PASS][10] LIMIT 50 enforced — 55 gatherings return exactly 50 rows';
    ELSE
        RAISE EXCEPTION '[FAIL][10] cap returned % rows (want 50)', v_ct;
    END IF;
END $$;

RESET ROLE;
DO $$
BEGIN
    RAISE NOTICE '[S052] all assertions passed — list_my_gatherings() is caller-scoped, anon-locked, bounded, ordered, tier-count-correct';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S052 (s052) suite complete (transaction rolled back; no test data persisted) ---'
