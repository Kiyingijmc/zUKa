-- =====================================================================
-- S079 (smart-bucket-credential-backend-sb-1) — person_bucket verification suite
-- =====================================================================
-- Suite file: s079 (session id = suite number here). Target: local Supabase
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Migration under test:
--   20260723100000_person_bucket.sql
--
-- Invariants asserted (PASS is a NOTICE; every FAIL RAISEs → non-zero exit):
--   [1] Effective ACL is real (non-vacuous, has_function_privilege): anon=false,
--       authenticated=true on ensure_person_bucket().
--   [2] anon ROLE is denied EXECUTE (insufficient_privilege).
--   [3] No-auth caller (auth.uid() NULL) is rejected by the body guard.
--   [4] Table ACL: PUBLIC/anon/authenticated hold NO direct INSERT/UPDATE/DELETE;
--       authenticated holds SELECT (trap #1 — proven, not inferred).
--   [5] RLS is ENABLED on person_bucket.
--   [6] Happy path: an authenticated-context caller provisions exactly one bucket
--       for their Person; bucket_id + nonce are non-null.
--   [7] Idempotent: a second call returns the SAME bucket_id and creates no 2nd row.
--   [8] RLS owner-scoping: as the authenticated ROLE with sub=U1, a SELECT returns
--       ONLY U1's bucket, never U2's.
--   [9] DPPA erasure path: the person_id FK is ON DELETE CASCADE (a person-erasure
--       takes the bucket with it).
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid.
--   Functional cases run as postgres (BYPASSRLS) with the sub GUC set. Role-based
--   ACL/RLS behaviour is asserted separately ([1],[2],[8]).
--
-- CLEANUP POSTURE: the whole suite is ONE transaction, ROLLED BACK at the end.
-- =====================================================================

\set ON_ERROR_STOP on

-- Fixtures:
--   U1 / P1 : the provisioning caller
--   U2 / P2 : the second Person (RLS isolation)
BEGIN;

INSERT INTO auth.users (id) VALUES
    ('a0000079-0001-0001-0001-000000000001'),
    ('a0000079-0002-0002-0002-000000000002');

INSERT INTO public.person (id, display_name, auth_user_id) VALUES
    ('b0000079-0001-0001-0001-000000000001', 'Bucket Tester 1', 'a0000079-0001-0001-0001-000000000001'),
    ('b0000079-0002-0002-0002-000000000002', 'Bucket Tester 2', 'a0000079-0002-0002-0002-000000000002');

-- =====================================================================
-- [1] Effective ACL is real (non-vacuous)
-- =====================================================================
DO $$
BEGIN
    IF has_function_privilege('anon', 'public.ensure_person_bucket()', 'EXECUTE') THEN
        RAISE EXCEPTION '[1][FAIL] anon has EXECUTE on ensure_person_bucket';
    END IF;
    IF NOT has_function_privilege('authenticated', 'public.ensure_person_bucket()', 'EXECUTE') THEN
        RAISE EXCEPTION '[1][FAIL] authenticated lacks EXECUTE on ensure_person_bucket';
    END IF;
    RAISE NOTICE '[PASS][1] effective ACL: anon=false, authenticated=true';
END $$;

-- =====================================================================
-- [2] anon ROLE denied EXECUTE
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.ensure_person_bucket();
    RAISE EXCEPTION '[2][FAIL] anon was able to call ensure_person_bucket';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][2] anon denied EXECUTE (insufficient_privilege)';
    WHEN OTHERS THEN
        RAISE EXCEPTION '[2][FAIL] anon got wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;
RESET ROLE;

-- =====================================================================
-- [3] No-auth caller (auth.uid() NULL) rejected by the body guard
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
DO $$
BEGIN
    PERFORM public.ensure_person_bucket();
    RAISE EXCEPTION '[3][FAIL] no-auth caller was not rejected';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][3] no-auth caller rejected (insufficient_privilege)';
    WHEN OTHERS THEN
        RAISE EXCEPTION '[3][FAIL] no-auth got wrong error: % (%)', SQLERRM, SQLSTATE;
END $$;

-- =====================================================================
-- [4] Table ACL (trap #1): no direct client writes; authenticated SELECT only
-- =====================================================================
DO $$
BEGIN
    IF has_table_privilege('anon', 'public.person_bucket', 'SELECT')
       OR has_table_privilege('anon', 'public.person_bucket', 'INSERT') THEN
        RAISE EXCEPTION '[4][FAIL] anon holds a direct grant on person_bucket';
    END IF;
    IF has_table_privilege('authenticated', 'public.person_bucket', 'INSERT')
       OR has_table_privilege('authenticated', 'public.person_bucket', 'UPDATE')
       OR has_table_privilege('authenticated', 'public.person_bucket', 'DELETE') THEN
        RAISE EXCEPTION '[4][FAIL] authenticated holds a direct write grant on person_bucket';
    END IF;
    IF NOT has_table_privilege('authenticated', 'public.person_bucket', 'SELECT') THEN
        RAISE EXCEPTION '[4][FAIL] authenticated lacks SELECT on person_bucket';
    END IF;
    RAISE NOTICE '[PASS][4] table ACL: authenticated SELECT-only, no client writes, anon none';
END $$;

-- =====================================================================
-- [5] RLS enabled
-- =====================================================================
DO $$
BEGIN
    IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.person_bucket'::regclass) THEN
        RAISE EXCEPTION '[5][FAIL] RLS is not enabled on person_bucket';
    END IF;
    RAISE NOTICE '[PASS][5] RLS enabled on person_bucket';
END $$;

-- =====================================================================
-- [6] Happy path: provision exactly one bucket for P1
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000079-0001-0001-0001-000000000001';
DO $$
DECLARE v_bucket UUID; v_count INT; v_nonce TEXT;
BEGIN
    v_bucket := public.ensure_person_bucket();
    IF v_bucket IS NULL THEN
        RAISE EXCEPTION '[6][FAIL] ensure_person_bucket returned NULL';
    END IF;
    SELECT count(*) INTO v_count FROM public.person_bucket
        WHERE person_id = 'b0000079-0001-0001-0001-000000000001';
    IF v_count <> 1 THEN
        RAISE EXCEPTION '[6][FAIL] expected exactly 1 bucket for P1, found %', v_count;
    END IF;
    SELECT nonce INTO v_nonce FROM public.person_bucket WHERE bucket_id = v_bucket;
    IF v_nonce IS NULL OR length(v_nonce) = 0 THEN
        RAISE EXCEPTION '[6][FAIL] bucket nonce is empty';
    END IF;
    RAISE NOTICE '[PASS][6] provisioned one bucket for P1 (bucket_id=%, nonce present)', v_bucket;
END $$;

-- =====================================================================
-- [7] Idempotent: second call returns the SAME bucket_id, no 2nd row
-- =====================================================================
SET LOCAL "request.jwt.claim.sub" TO 'a0000079-0001-0001-0001-000000000001';
DO $$
DECLARE v_first UUID; v_second UUID; v_count INT;
BEGIN
    SELECT bucket_id INTO v_first FROM public.person_bucket
        WHERE person_id = 'b0000079-0001-0001-0001-000000000001';
    v_second := public.ensure_person_bucket();
    IF v_second <> v_first THEN
        RAISE EXCEPTION '[7][FAIL] second call returned a different bucket_id (% vs %)', v_second, v_first;
    END IF;
    SELECT count(*) INTO v_count FROM public.person_bucket
        WHERE person_id = 'b0000079-0001-0001-0001-000000000001';
    IF v_count <> 1 THEN
        RAISE EXCEPTION '[7][FAIL] idempotency broke — % rows for P1', v_count;
    END IF;
    RAISE NOTICE '[PASS][7] idempotent: same bucket_id, still exactly one row';
END $$;

-- =====================================================================
-- [8] RLS owner-scoping: authenticated ROLE sub=U1 sees ONLY U1's bucket
-- =====================================================================
-- Provision P2's bucket first (as postgres/BYPASSRLS context, sub=U2).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'a0000079-0002-0002-0002-000000000002';
SELECT public.ensure_person_bucket();

-- Now read as the authenticated ROLE with sub=U1.
SET LOCAL "request.jwt.claim.sub" TO 'a0000079-0001-0001-0001-000000000001';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_visible INT; v_own INT;
BEGIN
    SELECT count(*) INTO v_visible FROM public.person_bucket;
    SELECT count(*) INTO v_own FROM public.person_bucket
        WHERE person_id = 'b0000079-0001-0001-0001-000000000001';
    IF v_visible <> 1 OR v_own <> 1 THEN
        RAISE EXCEPTION '[8][FAIL] RLS leak — U1 sees % rows (own=%), expected 1/1', v_visible, v_own;
    END IF;
    RAISE NOTICE '[PASS][8] RLS owner-scoping: U1 sees only U1''s bucket';
END $$;
RESET ROLE;

-- =====================================================================
-- [9] DPPA erasure: person_id FK is ON DELETE CASCADE
-- =====================================================================
DO $$
DECLARE v_delrule "char";
BEGIN
    SELECT confdeltype INTO v_delrule
      FROM pg_constraint
     WHERE conrelid = 'public.person_bucket'::regclass
       AND contype = 'f'
       AND confrelid = 'public.person'::regclass;
    IF v_delrule IS DISTINCT FROM 'c' THEN
        RAISE EXCEPTION '[9][FAIL] person_id FK is not ON DELETE CASCADE (confdeltype=%)', v_delrule;
    END IF;
    RAISE NOTICE '[PASS][9] person_id FK is ON DELETE CASCADE (DPPA erasure path)';
END $$;

ROLLBACK;

\echo '========================================================='
\echo 'S079 person_bucket suite: all assertions passed (rolled back).'
\echo '========================================================='
