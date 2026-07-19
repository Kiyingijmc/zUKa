-- =====================================================================
-- S057 (poster-media-pipeline) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S057 (poster-media-pipeline).
-- Suite number: s057 is the next free suite (highest committed is s056).
--
-- Scope (migrations under test):
--   20260718120000_gathering_poster_media.sql
--     bucket gathering-poster (public read, 96KiB cap) · gathering.poster_object_path
--     + poster_updated_at · storage.objects RLS (public read, organiser-only write)
--   20260718120001_fn_attach_gathering_poster.sql
--     attach_gathering_poster / clear_gathering_poster (SECURITY DEFINER, auth.uid()-
--     bound, ≤80KB budget enforced, event-after-row)
--   20260718120002_gathering_detail_poster_path.sql
--     gathering_detail now surfaces poster_object_path (serve path)
--
-- Posture: demo-skeptic (S010+). Every assertion RAISE EXCEPTIONs on failure so a
--   broken invariant aborts the run non-zero. PASS is a NOTICE; FAIL is an EXCEPTION.
--   The suite is self-contained: it seeds its own auth.users/person/gathering and
--   storage.objects fixtures, exercises the invariants, and asserts them with teeth.
--
-- Assertions:
--   [1]  Grant lock (4-role): attach/clear EXECUTE = anon:f authenticated:t service_role:f.
--   [2]  gathering_detail exposes poster_object_path; NULL before any attach.
--   [3]  Happy path: organiser attaches a ≤80KB object -> path set, exactly 1
--        GatheringPosterAttached event, gathering_detail now returns the path.
--   [4]  Over-budget (>80KB) attach -> ZK413; path UNCHANGED; NO new event (the
--        event-after-row proof: a failed attach emits nothing).
--   [5]  Non-organiser (other authed Person) attach -> insufficient_privilege; no change.
--   [6]  anon attach -> permission denied (42501) — the EXECUTE lock holds.
--   [7]  Path not under the gathering's folder -> check_violation.
--   [8]  No uploaded object at the path -> no_data_found.
--   [9]  Disallowed mime -> check_violation.
--   [10] Organiser clear -> poster_object_path NULL + GatheringPosterCleared event.
--   [11] Non-organiser clear -> insufficient_privilege; no change.
--   [12] Storage RLS on storage.objects: owner INSERT allowed · non-owner authed INSERT
--        denied · anon INSERT denied · anon SELECT allowed (public zero-login read).
-- =====================================================================
\set ON_ERROR_STOP on
SET search_path = public, extensions;

-- Whole suite runs in ONE transaction (so SET LOCAL ROLE/GUCs take effect) and
-- ROLLBACKs at the end — fixtures never persist; re-runnable on a shared DB.
BEGIN;

-- =====================================================================
-- FIXTURES
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);

INSERT INTO auth.users (id) VALUES
    ('a0570000-0000-0000-0000-0000000000a1'),   -- organiser of g1
    ('a0570000-0000-0000-0000-0000000000b1');   -- other Person (non-organiser)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('00570000-0000-0000-0000-0000000000a1','a0570000-0000-0000-0000-0000000000a1','Org S057','+256700000571',true),
    ('00570000-0000-0000-0000-0000000000b1','a0570000-0000-0000-0000-0000000000b1','Other S057','+256700000572',true);

-- g1: PUBLISHED + discoverable so gathering_detail (anon zero-login) returns it.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('90570000-0000-0000-0000-000000000001', NULL, '00570000-0000-0000-0000-0000000000a1',
     'S057 poster host', now() + interval '2 hours', now() + interval '6 hours',
     'PUBLISHED', true, 'digital', ARRAY['concert']);

-- Seed storage objects as postgres (bypasses RLS) so the RPC's existence/size/mime
-- checks have something to read. metadata mirrors what the Storage API records.
INSERT INTO storage.objects (bucket_id, name, owner, metadata) VALUES
    ('gathering-poster','90570000-0000-0000-0000-000000000001/valid.jpg',
        'a0570000-0000-0000-0000-0000000000a1', '{"size":74000,"mimetype":"image/jpeg"}'::jsonb),
    ('gathering-poster','90570000-0000-0000-0000-000000000001/over.jpg',
        'a0570000-0000-0000-0000-0000000000a1', '{"size":90000,"mimetype":"image/jpeg"}'::jsonb),
    ('gathering-poster','90570000-0000-0000-0000-000000000001/bad.gif',
        'a0570000-0000-0000-0000-0000000000a1', '{"size":50000,"mimetype":"image/gif"}'::jsonb);

-- =====================================================================
-- [1] Grant lock (4-role) on both new SECURITY DEFINER functions.
-- =====================================================================
DO $$
DECLARE fn TEXT;
BEGIN
    FOREACH fn IN ARRAY ARRAY[
        'public.attach_gathering_poster(uuid,text)',
        'public.clear_gathering_poster(uuid)'
    ] LOOP
        IF has_function_privilege('anon', fn, 'execute') THEN
            RAISE EXCEPTION '[FAIL][1] anon can EXECUTE % — must be revoked', fn;
        END IF;
        IF NOT has_function_privilege('authenticated', fn, 'execute') THEN
            RAISE EXCEPTION '[FAIL][1] authenticated cannot EXECUTE % — must be granted', fn;
        END IF;
        IF has_function_privilege('service_role', fn, 'execute') THEN
            RAISE EXCEPTION '[FAIL][1] service_role can EXECUTE % — should not (client roles only)', fn;
        END IF;
    END LOOP;
    RAISE NOTICE '[PASS][1] attach/clear grant lock: anon:f authenticated:t service_role:f';
END $$;

-- =====================================================================
-- [2] gathering_detail exposes poster_object_path; NULL before any attach.
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_path TEXT; v_found BOOLEAN;
BEGIN
    SELECT poster_object_path, true INTO v_path, v_found
      FROM public.gathering_detail('90570000-0000-0000-0000-000000000001');
    IF NOT COALESCE(v_found,false) THEN
        RAISE EXCEPTION '[FAIL][2] gathering_detail returned no row for a discoverable gathering';
    END IF;
    IF v_path IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][2] poster_object_path should be NULL before attach, got %', v_path;
    END IF;
    RAISE NOTICE '[PASS][2] gathering_detail surfaces poster_object_path (NULL pre-attach)';
END $$;

-- =====================================================================
-- [3] Happy path: organiser attaches a ≤80KB object.
--   The RPC call runs as authenticated; the durable-state + event verification runs
--   as the owner role (authenticated has no SELECT on domain_events, by design).
-- =====================================================================
RESET ROLE;
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" TO 'a0570000-0000-0000-0000-0000000000a1';
DO $$
DECLARE v_ret TEXT;
BEGIN
    SELECT poster_object_path INTO v_ret
      FROM public.attach_gathering_poster(
            '90570000-0000-0000-0000-000000000001',
            '90570000-0000-0000-0000-000000000001/valid.jpg');
    IF v_ret <> '90570000-0000-0000-0000-000000000001/valid.jpg' THEN
        RAISE EXCEPTION '[FAIL][3] attach returned % (want valid.jpg path)', v_ret;
    END IF;
    RAISE NOTICE '[PASS][3] organiser attach returned the path';
END $$;

RESET ROLE;   -- verify durable state + emitted event as the owner
DO $$
DECLARE v_ev INT;
BEGIN
    IF (SELECT poster_object_path FROM public.gathering WHERE id = '90570000-0000-0000-0000-000000000001')
        IS DISTINCT FROM '90570000-0000-0000-0000-000000000001/valid.jpg' THEN
        RAISE EXCEPTION '[FAIL][3] gathering.poster_object_path not set';
    END IF;
    SELECT count(*) INTO v_ev FROM public.domain_events
     WHERE aggregate_id = '90570000-0000-0000-0000-000000000001'
       AND event_type = 'GatheringPosterAttached';
    IF v_ev <> 1 THEN
        RAISE EXCEPTION '[FAIL][3] expected exactly 1 GatheringPosterAttached event, got %', v_ev;
    END IF;
    RAISE NOTICE '[PASS][3a] durable path set + exactly 1 event emitted';
END $$;

-- [3b] serve path: gathering_detail (anon) now returns the poster path.
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_path TEXT;
BEGIN
    SELECT poster_object_path INTO v_path
      FROM public.gathering_detail('90570000-0000-0000-0000-000000000001');
    IF v_path IS DISTINCT FROM '90570000-0000-0000-0000-000000000001/valid.jpg' THEN
        RAISE EXCEPTION '[FAIL][3b] gathering_detail poster path = % (want valid.jpg)', v_path;
    END IF;
    RAISE NOTICE '[PASS][3b] serve path: gathering_detail returns the attached poster to anon';
END $$;

-- =====================================================================
-- [4] Over-budget (>80KB) attach -> ZK413; path UNCHANGED; NO new event.
-- =====================================================================
-- The valid poster from [3] is still attached; a rejected over-budget attach must
-- leave BOTH the path (still valid.jpg) and the event count (still exactly 1) intact —
-- the absolute-value assertion is stronger than a before/after delta.
RESET ROLE;
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" TO 'a0570000-0000-0000-0000-0000000000a1';
DO $$
BEGIN
    BEGIN
        PERFORM public.attach_gathering_poster(
            '90570000-0000-0000-0000-000000000001',
            '90570000-0000-0000-0000-000000000001/over.jpg');
        RAISE EXCEPTION '[FAIL][4] over-budget attach SUCCEEDED — budget not enforced';
    EXCEPTION WHEN SQLSTATE 'ZK413' THEN
        RAISE NOTICE '[PASS][4] over-budget attach -> ZK413';
    END;
END $$;

RESET ROLE;   -- prove no side effect landed (event-after-row) as the owner
DO $$
DECLARE v_path TEXT; v_ev INT;
BEGIN
    SELECT poster_object_path INTO v_path FROM public.gathering WHERE id='90570000-0000-0000-0000-000000000001';
    IF v_path IS DISTINCT FROM '90570000-0000-0000-0000-000000000001/valid.jpg' THEN
        RAISE EXCEPTION '[FAIL][4] poster path changed to % on a rejected attach', v_path;
    END IF;
    SELECT count(*) INTO v_ev FROM public.domain_events
     WHERE aggregate_id='90570000-0000-0000-0000-000000000001' AND event_type='GatheringPosterAttached';
    IF v_ev <> 1 THEN
        RAISE EXCEPTION '[FAIL][4] event count is % (should stay 1) — a rejected attach emitted an event', v_ev;
    END IF;
    RAISE NOTICE '[PASS][4a] rejected attach: path still valid.jpg, still exactly 1 event';
END $$;

-- =====================================================================
-- [5] Non-organiser (other authed Person) attach -> insufficient_privilege.
-- =====================================================================
RESET ROLE;
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" TO 'a0570000-0000-0000-0000-0000000000b1';   -- not the organiser
DO $$
BEGIN
    BEGIN
        PERFORM public.attach_gathering_poster(
            '90570000-0000-0000-0000-000000000001',
            '90570000-0000-0000-0000-000000000001/valid.jpg');
        RAISE EXCEPTION '[FAIL][5] non-organiser attach SUCCEEDED';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][5] non-organiser attach denied (insufficient_privilege)';
    END;
END $$;

-- =====================================================================
-- [6] anon attach -> permission denied on EXECUTE (42501).
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    BEGIN
        PERFORM public.attach_gathering_poster(
            '90570000-0000-0000-0000-000000000001',
            '90570000-0000-0000-0000-000000000001/valid.jpg');
        RAISE EXCEPTION '[FAIL][6] anon could EXECUTE attach_gathering_poster';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][6] anon attach denied at EXECUTE (42501)';
    END;
END $$;

-- =====================================================================
-- [7]-[9] input-shape guards (as the organiser).
-- =====================================================================
RESET ROLE;
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" TO 'a0570000-0000-0000-0000-0000000000a1';
DO $$
BEGIN
    -- [7] path not under this gathering's folder.
    BEGIN
        PERFORM public.attach_gathering_poster(
            '90570000-0000-0000-0000-000000000001',
            'ffffffff-0000-0000-0000-000000000099/x.jpg');
        RAISE EXCEPTION '[FAIL][7] attach accepted a path outside the gathering folder';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][7] path-not-under-gathering -> check_violation';
    END;

    -- [8] no uploaded object at the path.
    BEGIN
        PERFORM public.attach_gathering_poster(
            '90570000-0000-0000-0000-000000000001',
            '90570000-0000-0000-0000-000000000001/nope.jpg');
        RAISE EXCEPTION '[FAIL][8] attach accepted a non-existent object';
    EXCEPTION WHEN no_data_found THEN
        RAISE NOTICE '[PASS][8] missing object -> no_data_found';
    END;

    -- [9] disallowed mime.
    BEGIN
        PERFORM public.attach_gathering_poster(
            '90570000-0000-0000-0000-000000000001',
            '90570000-0000-0000-0000-000000000001/bad.gif');
        RAISE EXCEPTION '[FAIL][9] attach accepted a disallowed mime (image/gif)';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE '[PASS][9] disallowed mime -> check_violation';
    END;
END $$;

-- =====================================================================
-- [10] Organiser clear -> path NULL + GatheringPosterCleared event.
--      (the valid poster from [3] is still attached.)
-- =====================================================================
RESET ROLE;
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" TO 'a0570000-0000-0000-0000-0000000000a1';
DO $$
BEGIN
    PERFORM public.clear_gathering_poster('90570000-0000-0000-0000-000000000001');
    RAISE NOTICE '[PASS][10] organiser clear called';
END $$;

RESET ROLE;   -- verify cleared state + takedown event as the owner
DO $$
DECLARE v_ev INT;
BEGIN
    IF (SELECT poster_object_path FROM public.gathering WHERE id='90570000-0000-0000-0000-000000000001') IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][10] poster_object_path not cleared';
    END IF;
    SELECT count(*) INTO v_ev FROM public.domain_events
     WHERE aggregate_id='90570000-0000-0000-0000-000000000001' AND event_type='GatheringPosterCleared';
    IF v_ev <> 1 THEN
        RAISE EXCEPTION '[FAIL][10] expected 1 GatheringPosterCleared event, got %', v_ev;
    END IF;
    RAISE NOTICE '[PASS][10a] cleared: path NULL + takedown event';
END $$;

-- =====================================================================
-- [11] Non-organiser clear -> insufficient_privilege.
-- =====================================================================
RESET ROLE;
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" TO 'a0570000-0000-0000-0000-0000000000b1';
DO $$
BEGIN
    BEGIN
        PERFORM public.clear_gathering_poster('90570000-0000-0000-0000-000000000001');
        RAISE EXCEPTION '[FAIL][11] non-organiser clear SUCCEEDED';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][11] non-organiser clear denied (insufficient_privilege)';
    END;
END $$;

-- =====================================================================
-- [12] Storage RLS on storage.objects: the write-gate + public read.
-- =====================================================================
-- 12a · owner INSERT allowed (organiser, under their gathering folder).
RESET ROLE;
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" TO 'a0570000-0000-0000-0000-0000000000a1';
DO $$
BEGIN
    INSERT INTO storage.objects (bucket_id, name, metadata)
    VALUES ('gathering-poster','90570000-0000-0000-0000-000000000001/rls-owner.jpg',
            '{"size":1000,"mimetype":"image/jpeg"}'::jsonb);
    RAISE NOTICE '[PASS][12a] owner organiser can INSERT under their gathering folder';
EXCEPTION WHEN insufficient_privilege OR check_violation THEN
    RAISE EXCEPTION '[FAIL][12a] owner organiser INSERT was blocked by RLS';
END $$;

-- 12b · non-owner authed INSERT denied (other Person, under g1's folder).
RESET ROLE;
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" TO 'a0570000-0000-0000-0000-0000000000b1';
DO $$
BEGIN
    INSERT INTO storage.objects (bucket_id, name, metadata)
    VALUES ('gathering-poster','90570000-0000-0000-0000-000000000001/rls-intruder.jpg',
            '{"size":1000,"mimetype":"image/jpeg"}'::jsonb);
    RAISE EXCEPTION '[FAIL][12b] a non-organiser wrote under someone else''s gathering folder';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][12b] non-owner authed INSERT denied by RLS';
END $$;

-- 12c · anon INSERT denied.
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    INSERT INTO storage.objects (bucket_id, name, metadata)
    VALUES ('gathering-poster','90570000-0000-0000-0000-000000000001/rls-anon.jpg',
            '{"size":1000,"mimetype":"image/jpeg"}'::jsonb);
    RAISE EXCEPTION '[FAIL][12c] anon wrote to the poster bucket';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][12c] anon INSERT denied by RLS';
END $$;

-- 12d · anon direct-table SELECT is DENIED (enumeration blocked). Public serve of a
--   known poster is via the bucket's public endpoint (asserted by public=true below),
--   which does NOT consult RLS — so zero-login serve holds WITHOUT an anon SELECT
--   policy, while path enumeration of unpublished posters is closed (zuka-security S057).
SET LOCAL ROLE anon;
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct FROM storage.objects
     WHERE bucket_id='gathering-poster'
       AND name='90570000-0000-0000-0000-000000000001/valid.jpg';
    IF v_ct <> 0 THEN
        RAISE EXCEPTION '[FAIL][12d] anon could enumerate poster objects (got % rows) — enumeration leak', v_ct;
    END IF;
    RAISE NOTICE '[PASS][12d] anon direct-table SELECT denied (no enumeration)';
END $$;

-- 12e · the serve mechanism: the bucket is public (known-URL zero-login serve).
RESET ROLE;
DO $$
BEGIN
    IF NOT (SELECT public FROM storage.buckets WHERE id='gathering-poster') THEN
        RAISE EXCEPTION '[FAIL][12e] gathering-poster bucket is not public — zero-login serve broken';
    END IF;
    RAISE NOTICE '[PASS][12e] bucket public=true (zero-login serve via public endpoint)';
END $$;

-- 12f · organiser CAN direct-select their own gathering's poster object.
RESET ROLE;
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" TO 'a0570000-0000-0000-0000-0000000000a1';
DO $$
DECLARE v_ct INT;
BEGIN
    SELECT count(*) INTO v_ct FROM storage.objects
     WHERE bucket_id='gathering-poster'
       AND name='90570000-0000-0000-0000-000000000001/valid.jpg';
    IF v_ct <> 1 THEN
        RAISE EXCEPTION '[FAIL][12f] owner organiser could not select their own poster (got % rows)', v_ct;
    END IF;
    RAISE NOTICE '[PASS][12f] owner organiser can select their own poster object';
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);

DO $$ BEGIN RAISE NOTICE '===== S057 poster-media-pipeline suite: ALL ASSERTIONS PASSED ====='; END $$;

ROLLBACK;
