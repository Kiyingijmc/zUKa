-- =====================================================================
-- S039 (anon-revoke-vendor-tables) — vendor-table anon/PUBLIC SELECT lockdown
-- Suite file s031 (next sequential suite; suite counter, not session id —
--   RS038 added s030). Review owed: RS039.
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migration under test):
--   20260715130000_revoke_vendor_table_select_from_anon_public.sql
--     → REVOKE SELECT ON every public.vendor* table FROM anon + FROM PUBLIC
--       (GRANT SELECT … TO authenticated left byte-untouched)
--
-- Posture: demo-skeptic; effective-ACL truth read from the catalogue
-- (has_table_privilege / pg_class.relacl via aclexplode), NEVER the REVOKE text
-- (trap 1 — project_supabase_auto_grant: a REVOKE line can be present yet
-- ineffective, or a later GRANT can silently re-open the surface). Every check
-- RAISE EXCEPTIONs on failure — no NOTICE-only sink (trap 5).
--
-- ANTI-ROT (the durable substance of S039): the anon + PUBLIC checks enumerate
-- public.vendor* relations DYNAMICALLY (pg_class relkind IN ('r','p','v','m','f')
-- LIKE 'vendor%' — ordinary/partitioned tables PLUS views, matviews and foreign
-- tables, since an accidental anon-readable vendor* VIEW is the more likely future
-- leak and pg_graphql would publish it), so a FUTURE vendor relation that forgets
-- the lock is caught automatically with no edit to this file. A count floor guards
-- against a broken enumeration
-- vacuously passing over zero rows. This converts today's INCIDENTAL anon denial
-- (denied only by no-grant + RLS) into a pinned, drift-proof invariant — the same
-- rot class RNDS001 caught on seed_trust_profile after a "one-time all-locked" sweep.
--
-- Assertions:
--   [1] For EVERY public.vendor* table: has_table_privilege('anon', tbl,'SELECT')
--       is FALSE. Hard-fails listing any table anon can still read. (Floor: at
--       least the 14 tables known at S039 are enumerated — a zero-row loop cannot
--       pass silently.)
--   [2] For EVERY public.vendor* table: NO PUBLIC SELECT grant exists
--       (aclexplode(relacl) has no grantee=0 / privilege='SELECT' row) — the
--       vanilla-PUBLIC-grant trap (a PUBLIC grant leaks to anon even past a
--       role-specific revoke) stays shut.
--   [3] NON-REGRESSION: the 11 client-readable vendor tables STILL grant
--       authenticated SELECT (its RLS-gated read must survive this hygiene
--       migration). THREE vendor tables intentionally grant NO client table
--       SELECT and are excluded from this floor (covered by [1]/[2] for anon):
--         · vendor_company — table SELECT REVOKED from authenticated at
--           20260702120005:52; read is RPC-only via get_vendor_company(), which
--           masks momo_number/owner_person_id. Re-granting table SELECT to make
--           this test green would RE-OPEN that leak — do NOT (S039 zuka-security).
--         · vendor_fulfilment_manifest, vendor_order_fee_policy — back-office,
--           REVOKE ALL from client roles.
--
-- READ-ONLY: this suite performs no writes; it inspects the catalogue only.
-- Wrapped in BEGIN..ROLLBACK for house-convention symmetry (nothing to undo).
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- [1] anon holds NO SELECT on any public.vendor* table (dynamic + anti-rot).
-- =========================================================================
DO $$
DECLARE
    r        RECORD;
    v_count  INT := 0;
    v_bad    TEXT := '';
BEGIN
    FOR r IN
        SELECT c.oid, c.relname
          FROM pg_class c
          JOIN pg_namespace n ON n.oid = c.relnamespace
         WHERE n.nspname = 'public'
           AND c.relkind IN ('r','p','v','m','f') -- tables + views/matviews/foreign
           AND c.relname LIKE 'vendor%'
         ORDER BY c.relname
    LOOP
        v_count := v_count + 1;
        IF has_table_privilege('anon', r.oid, 'SELECT') THEN
            v_bad := v_bad || ' ' || r.relname;
        END IF;
    END LOOP;

    IF v_count < 14 THEN
        RAISE EXCEPTION '[FAIL][1] enumerated only % public.vendor* tables (expected >= 14) — enumeration broke; a zero/short loop must not pass silently', v_count;
    END IF;
    IF length(v_bad) > 0 THEN
        RAISE EXCEPTION '[FAIL][1] anon still holds SELECT on:%  — the vendor-table anon lockdown is breached', v_bad;
    END IF;

    RAISE NOTICE '[PASS][1] anon has NO SELECT on any of the % public.vendor* tables (dynamic sweep, anti-rot)', v_count;
END $$;

-- =========================================================================
-- [2] No PUBLIC SELECT grant on any public.vendor* table (the ACL trap).
--     A PUBLIC grant is grantee OID 0 in relacl (aclexplode); NULL relacl =
--     owner-only defaults = no PUBLIC grant.
-- =========================================================================
DO $$
DECLARE
    r        RECORD;
    v_count  INT := 0;
    v_bad    TEXT := '';
BEGIN
    FOR r IN
        SELECT c.oid, c.relname, c.relacl
          FROM pg_class c
          JOIN pg_namespace n ON n.oid = c.relnamespace
         WHERE n.nspname = 'public'
           AND c.relkind IN ('r','p','v','m','f') -- tables + views/matviews/foreign
           AND c.relname LIKE 'vendor%'
         ORDER BY c.relname
    LOOP
        v_count := v_count + 1;
        IF EXISTS (
            SELECT 1
              FROM aclexplode(r.relacl) a
             WHERE a.grantee = 0                  -- 0 = the PUBLIC pseudo-role
               AND a.privilege_type = 'SELECT'
        ) THEN
            v_bad := v_bad || ' ' || r.relname;
        END IF;
    END LOOP;

    IF v_count < 14 THEN
        RAISE EXCEPTION '[FAIL][2] enumerated only % public.vendor* tables (expected >= 14) — enumeration broke', v_count;
    END IF;
    IF length(v_bad) > 0 THEN
        RAISE EXCEPTION '[FAIL][2] a PUBLIC SELECT grant exists on:%  — the vanilla-PUBLIC-grant trap is open (leaks to anon past any role-specific revoke)', v_bad;
    END IF;

    RAISE NOTICE '[PASS][2] no PUBLIC SELECT grant on any of the % public.vendor* tables', v_count;
END $$;

-- =========================================================================
-- [3] NON-REGRESSION: the 11 client-readable vendor tables keep authenticated
--     SELECT (RLS-gated read must survive). Pinned floor — catches an
--     accidental REVOKE … FROM authenticated. THREE vendor tables are
--     deliberately client-table-unreadable and excluded (covered by [1]/[2]):
--     vendor_company (RPC-only via get_vendor_company(); table SELECT revoked at
--     20260702120005:52 — do NOT re-grant to green this test), and the two
--     back-office tables vendor_fulfilment_manifest + vendor_order_fee_policy.
-- =========================================================================
DO $$
DECLARE
    t        TEXT;
    v_bad    TEXT := '';
    v_client TEXT[] := ARRAY[
        'vendor_category', 'vendor_credential_fee',
        'vendor_event_menu', 'vendor_menu_item', 'vendor_order',
        'vendor_order_offline_scan_log', 'vendor_presence', 'vendor_team',
        'vendor_team_member', 'vendor_terms_acceptance', 'vendor_terms_template'
    ];
BEGIN
    FOREACH t IN ARRAY v_client LOOP
        IF NOT has_table_privilege('authenticated', 'public.' || t, 'SELECT') THEN
            v_bad := v_bad || ' ' || t;
        END IF;
    END LOOP;

    IF length(v_bad) > 0 THEN
        RAISE EXCEPTION '[FAIL][3] authenticated LOST SELECT on:%  — the client role''s RLS-gated read was regressed by the hygiene migration', v_bad;
    END IF;

    RAISE NOTICE '[PASS][3] all 11 client-readable vendor tables retain authenticated SELECT (non-regression); vendor_company excluded (RPC-only)';
END $$;

-- =========================================================================
-- [4] LOCKDOWN (symmetric with [3]): the 3 client-table-unreadable vendor
--     tables must hold NO `authenticated` table SELECT. vendor_company's table
--     SELECT was REVOKED from authenticated at 20260702120005:52 precisely to
--     stop non-owner team members reading the owner's momo_number /
--     owner_person_id (RLS filters ROWS, not COLUMNS — vendor_company_select_
--     owner_or_member at 20260702120002:97). A future `GRANT SELECT … TO
--     authenticated` on any of these would re-open that Crown-Jewel PII leak and
--     [1]/[2]/[3] would all stay green. This pins the authenticated-deny so the
--     regrant is caught. (S039 zuka-security MEDIUM.) Read is RPC-only via
--     get_vendor_company() — do NOT grant table SELECT to "fix" a read path.
-- =========================================================================
DO $$
DECLARE
    t        TEXT;
    v_bad    TEXT := '';
    v_locked TEXT[] := ARRAY['vendor_company','vendor_fulfilment_manifest','vendor_order_fee_policy'];
BEGIN
    FOREACH t IN ARRAY v_locked LOOP
        IF has_table_privilege('authenticated', 'public.' || t, 'SELECT') THEN
            v_bad := v_bad || ' ' || t;
        END IF;
    END LOOP;

    IF length(v_bad) > 0 THEN
        RAISE EXCEPTION '[FAIL][4] authenticated REGAINED table SELECT on:%  — re-opens the momo_number/owner_person_id leak 20260702120005 closed (RLS filters rows, not columns). vendor_company is RPC-only via get_vendor_company(); do NOT grant table SELECT to green this test.', v_bad;
    END IF;

    RAISE NOTICE '[PASS][4] the 3 client-table-unreadable vendor tables still deny authenticated table SELECT — momo_number/owner_person_id stays RPC-masked (symmetric lockdown)';
END $$;

ROLLBACK;
