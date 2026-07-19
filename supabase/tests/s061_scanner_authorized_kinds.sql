-- =====================================================================
-- S061 (scanner-authorized-kinds) — default-deny KIND scope verification
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migration under test):
--   20260719160000_scanner_authorized_kinds.sql
--
-- Assertions:
--   [1]  create_scanner_session with a valid kinds array → row.authorized_kinds
--        stored; ScannerSessionCreated event payload carries authorized_kinds
--   [2]  create_scanner_session with an UNKNOWN kind → check_violation (loud)
--   [3]  create_scanner_session with an EMPTY array → check_violation
--   [4]  scoped ['vip'] session admits a VIP ticket → CHECKED_IN
--   [5]  scoped ['vip'] session scanning a STANDARD ticket → EMPTY result
--        (0 rows, no raise), ticket stays ISSUED  (out-of-scope deny)
--   [5b] ONE-BIT: a wrong PIN on the same ticket yields the SAME shape (0 rows,
--        no raise) — out-of-scope kind is indistinguishable from a wrong PIN
--   [6]  NULL-scope (unscoped) session admits EVERY kind (staff + standard)
--        → CHECKED_IN  (backward-compat regression)
--   [7]  generate_scanner_manifest for a ['vip'] session narrows ticket_hashes:
--        the VIP token's hash IS present; a STANDARD token's hash is NOT
--   [8]  sync_offline_scans offline BYPASS closed: a ['vip'] session syncing a
--        STANDARD ISSUED token → TOKEN_NOT_FOUND (ticket stays ISSUED); a VIP
--        token → CONFIRMED
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
--
-- CLEANUP POSTURE: whole suite runs inside ONE ROLLBACK transaction.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =====================================================================
-- SETUP (as postgres — owner + BYPASSRLS)
-- =====================================================================
INSERT INTO auth.users (id) VALUES
    ('61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('61000000-1111-1111-1111-111111111111',
     '61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
     'Organiser S061', '+256700061001', true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('61000000-3333-3333-3333-333333333333', 'Nakivubo S061', 'nakivubo-s061', true);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('61000000-4444-4444-4444-444444444444',
     '61000000-3333-3333-3333-333333333333',
     '61000000-1111-1111-1111-111111111111',
     'Kind Scope Night S061', now() + interval '1 hour', now() + interval '5 hours',
     'LIVE', true, 'physical', ARRAY['concert'], 500);

-- Tickets across kinds, each with an explicit qr_token.
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token)
VALUES
    -- T_vip_online: admitted by ['vip'] session (test 4)
    ('61000000-0001-0001-0001-000000000001',
     '61000000-4444-4444-4444-444444444444',
     '61000000-1111-1111-1111-111111111111', '61000000-1111-1111-1111-111111111111',
     'vip', 'ISSUED', 'purchase', 50000, '61000000-0001-0001-0001-0000000000a1'),
    -- T_std_scope: out-of-scope for ['vip'] (test 5 + 5b) — must stay ISSUED
    ('61000000-0002-0002-0002-000000000002',
     '61000000-4444-4444-4444-444444444444',
     '61000000-1111-1111-1111-111111111111', '61000000-1111-1111-1111-111111111111',
     'standard', 'ISSUED', 'purchase', 20000, '61000000-0002-0002-0002-0000000000a2'),
    -- T_staff_null: admitted by NULL-scope session (test 6)
    ('61000000-0003-0003-0003-000000000003',
     '61000000-4444-4444-4444-444444444444',
     '61000000-1111-1111-1111-111111111111', '61000000-1111-1111-1111-111111111111',
     'staff', 'ISSUED', 'comp_issue', 0, '61000000-0003-0003-0003-0000000000a3'),
    -- T_std_null: admitted by NULL-scope session (test 6)
    ('61000000-0004-0004-0004-000000000004',
     '61000000-4444-4444-4444-444444444444',
     '61000000-1111-1111-1111-111111111111', '61000000-1111-1111-1111-111111111111',
     'standard', 'ISSUED', 'purchase', 20000, '61000000-0004-0004-0004-0000000000a4'),
    -- T_vip_manifest: in-scope for the manifest (test 7)
    ('61000000-0005-0005-0005-000000000005',
     '61000000-4444-4444-4444-444444444444',
     '61000000-1111-1111-1111-111111111111', '61000000-1111-1111-1111-111111111111',
     'vip', 'ISSUED', 'purchase', 50000, '61000000-0005-0005-0005-0000000000a5'),
    -- T_std_manifest: out-of-scope for the manifest (test 7) — hash must be absent
    ('61000000-0006-0006-0006-000000000006',
     '61000000-4444-4444-4444-444444444444',
     '61000000-1111-1111-1111-111111111111', '61000000-1111-1111-1111-111111111111',
     'standard', 'ISSUED', 'purchase', 20000, '61000000-0006-0006-0006-0000000000a6'),
    -- T_vip_sync: CONFIRMED via offline sync (test 8)
    ('61000000-0007-0007-0007-000000000007',
     '61000000-4444-4444-4444-444444444444',
     '61000000-1111-1111-1111-111111111111', '61000000-1111-1111-1111-111111111111',
     'vip', 'ISSUED', 'purchase', 50000, '61000000-0007-0007-0007-0000000000a7'),
    -- T_std_sync: out-of-scope offline (test 8) — must NOT be admitted
    ('61000000-0008-0008-0008-000000000008',
     '61000000-4444-4444-4444-444444444444',
     '61000000-1111-1111-1111-111111111111', '61000000-1111-1111-1111-111111111111',
     'standard', 'ISSUED', 'purchase', 20000, '61000000-0008-0008-0008-0000000000a8');

DO $$
DECLARE v_t INT;
BEGIN
    SELECT count(*) INTO v_t FROM public.ticket
     WHERE gathering_id = '61000000-4444-4444-4444-444444444444';
    IF v_t = 8 THEN RAISE NOTICE '[SETUP] OK — 8 tickets';
    ELSE RAISE EXCEPTION '[SETUP][FAIL] tickets=% (want 8)', v_t; END IF;
END $$;

-- =====================================================================
-- [1] create_scanner_session with a valid kinds array
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sid UUID; v_kinds TEXT[]; v_evt INT;
BEGIN
    v_sid := public.create_scanner_session(
        '61000000-4444-4444-4444-444444444444', '111111', ARRAY['vip','staff']);
    RESET ROLE;
    SELECT authorized_kinds INTO v_kinds FROM public.scanner_session WHERE id = v_sid;
    SELECT count(*) INTO v_evt FROM public.domain_events
     WHERE event_type = 'ScannerSessionCreated'
       AND aggregate_id = v_sid
       AND payload->'authorized_kinds' = '["vip","staff"]'::jsonb;
    IF v_kinds = ARRAY['vip','staff'] AND v_evt = 1 THEN
        RAISE NOTICE '[PASS][1] authorized_kinds stored + carried in ScannerSessionCreated payload';
    ELSE
        RAISE EXCEPTION '[FAIL][1] kinds=% event_matches=%', v_kinds, v_evt;
    END IF;
END $$;

-- =====================================================================
-- [2] unknown kind → check_violation
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_scanner_session(
        '61000000-4444-4444-4444-444444444444', '222222', ARRAY['vip','wizard']);
    RAISE EXCEPTION '[FAIL][2] unknown kind was ACCEPTED (should raise check_violation)';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE '[PASS][2] unknown kind rejected loudly (check_violation)';
END $$;

-- =====================================================================
-- [3] empty array → check_violation
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_scanner_session(
        '61000000-4444-4444-4444-444444444444', '333333', ARRAY[]::text[]);
    RAISE EXCEPTION '[FAIL][3] empty kinds array was ACCEPTED (should raise check_violation)';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE '[PASS][3] empty kinds array rejected (check_violation — never match-nothing)';
END $$;

-- =====================================================================
-- [4] scoped ['vip'] session admits a VIP ticket
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sid UUID;
BEGIN
    -- Session scoped to vip only, PIN 100100
    v_sid := public.create_scanner_session(
        '61000000-4444-4444-4444-444444444444', '100100', ARRAY['vip']);
    PERFORM set_config('s061.vip_sid', v_sid::text, true);
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_tid UUID; v_status TEXT;
BEGIN
    SELECT ticket_id INTO v_tid FROM public.check_in_ticket(
        '61000000-0001-0001-0001-0000000000a1', '100100');
    RESET ROLE;
    SELECT status INTO v_status FROM public.ticket WHERE id = '61000000-0001-0001-0001-000000000001';
    IF v_tid = '61000000-0001-0001-0001-000000000001' AND v_status = 'CHECKED_IN' THEN
        RAISE NOTICE '[PASS][4] vip-scoped session admitted the VIP ticket (CHECKED_IN)';
    ELSE
        RAISE EXCEPTION '[FAIL][4] tid=% status=%', v_tid, v_status;
    END IF;
END $$;

-- =====================================================================
-- [5] scoped ['vip'] session scanning a STANDARD ticket → EMPTY (deny), ISSUED
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT; v_status TEXT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.check_in_ticket(
        '61000000-0002-0002-0002-0000000000a2', '100100');  -- correct PIN, wrong kind
    RESET ROLE;
    SELECT status INTO v_status FROM public.ticket WHERE id = '61000000-0002-0002-0002-000000000002';
    IF v_rows = 0 AND v_status = 'ISSUED' THEN
        RAISE NOTICE '[PASS][5] out-of-scope kind denied by empty result; ticket untouched (ISSUED)';
    ELSE
        RAISE EXCEPTION '[FAIL][5] out-of-scope scan returned % rows, status=% (want 0 rows / ISSUED)', v_rows, v_status;
    END IF;
END $$;

-- =====================================================================
-- [5b] ONE-BIT: wrong PIN on the SAME ticket → SAME shape (0 rows, no raise)
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT; v_status TEXT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.check_in_ticket(
        '61000000-0002-0002-0002-0000000000a2', '000000');  -- wrong PIN (no session)
    RESET ROLE;
    SELECT status INTO v_status FROM public.ticket WHERE id = '61000000-0002-0002-0002-000000000002';
    IF v_rows = 0 AND v_status = 'ISSUED' THEN
        RAISE NOTICE '[PASS][5b] wrong PIN yields identical 0-row deny — out-of-scope is indistinguishable';
    ELSE
        RAISE EXCEPTION '[FAIL][5b] wrong-PIN scan returned % rows, status=% (one-bit rule broken)', v_rows, v_status;
    END IF;
END $$;

-- =====================================================================
-- [6] NULL-scope session admits EVERY kind (staff + standard) — regression
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sid UUID;
BEGIN
    -- Unscoped: no 3rd arg (2-arg backward-compat call) — must resolve to NULL scope.
    v_sid := public.create_scanner_session('61000000-4444-4444-4444-444444444444', '200200');
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_staff UUID; v_std UUID; v_s1 TEXT; v_s2 TEXT;
BEGIN
    SELECT ticket_id INTO v_staff FROM public.check_in_ticket(
        '61000000-0003-0003-0003-0000000000a3', '200200');  -- staff
    SELECT ticket_id INTO v_std   FROM public.check_in_ticket(
        '61000000-0004-0004-0004-0000000000a4', '200200');  -- standard
    RESET ROLE;
    SELECT status INTO v_s1 FROM public.ticket WHERE id = '61000000-0003-0003-0003-000000000003';
    SELECT status INTO v_s2 FROM public.ticket WHERE id = '61000000-0004-0004-0004-000000000004';
    IF v_staff IS NOT NULL AND v_std IS NOT NULL AND v_s1 = 'CHECKED_IN' AND v_s2 = 'CHECKED_IN' THEN
        RAISE NOTICE '[PASS][6] NULL-scope session admitted staff + standard (backward-compat ✓)';
    ELSE
        RAISE EXCEPTION '[FAIL][6] staff=% std=% s1=% s2=%', v_staff, v_std, v_s1, v_s2;
    END IF;
END $$;

-- =====================================================================
-- [7] manifest narrowed: ['vip'] session → VIP hash present, STANDARD hash absent
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_sid UUID; v_mid UUID; v_hashes TEXT[];
    v_vip_hash TEXT; v_std_hash TEXT;
BEGIN
    v_sid := public.create_scanner_session(
        '61000000-4444-4444-4444-444444444444', '300300', ARRAY['vip']);
    v_mid := public.generate_scanner_manifest(
        '61000000-4444-4444-4444-444444444444', v_sid, 100, 0.01, 24);

    RESET ROLE;
    SELECT ticket_hashes INTO v_hashes FROM public.scanner_manifest WHERE id = v_mid;
    v_vip_hash := encode(extensions.digest(
        ('61000000-0005-0005-0005-0000000000a5'::uuid)::text, 'sha256'), 'hex');  -- T_vip_manifest
    v_std_hash := encode(extensions.digest(
        ('61000000-0006-0006-0006-0000000000a6'::uuid)::text, 'sha256'), 'hex');  -- T_std_manifest

    IF (v_vip_hash = ANY(v_hashes)) AND NOT (v_std_hash = ANY(v_hashes)) THEN
        RAISE NOTICE '[PASS][7] manifest ticket_hashes narrowed to vip scope — VIP present, STANDARD absent';
    ELSE
        RAISE EXCEPTION '[FAIL][7] vip_present=% std_present=% (want t/f) hash_count=%',
            (v_vip_hash = ANY(v_hashes)), (v_std_hash = ANY(v_hashes)), cardinality(v_hashes);
    END IF;
END $$;

-- =====================================================================
-- [8] sync_offline_scans offline BYPASS closed
--     ['vip'] session: STANDARD token → TOKEN_NOT_FOUND (ISSUED); VIP → CONFIRMED
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sid UUID;
BEGIN
    v_sid := public.create_scanner_session(
        '61000000-4444-4444-4444-444444444444', '400400', ARRAY['vip']);
    PERFORM set_config('s061.sync_sid', v_sid::text, true);
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE
    v_sid UUID;
    v_std_res  public.sync_result;
    v_vip_res  public.sync_result;
    v_std_status TEXT;
BEGIN
    v_sid := current_setting('s061.sync_sid')::uuid;

    -- Out-of-scope STANDARD token submitted straight to sync (the bypass attempt)
    SELECT result INTO v_std_res FROM public.sync_offline_scans(
        v_sid, '400400',
        jsonb_build_array(jsonb_build_object(
            'qr_token', '61000000-0008-0008-0008-0000000000a8',
            'local_result', 'CONFIRMED'))
    );

    -- In-scope VIP token
    SELECT result INTO v_vip_res FROM public.sync_offline_scans(
        v_sid, '400400',
        jsonb_build_array(jsonb_build_object(
            'qr_token', '61000000-0007-0007-0007-0000000000a7',
            'local_result', 'CONFIRMED'))
    );

    RESET ROLE;
    SELECT status INTO v_std_status FROM public.ticket WHERE id = '61000000-0008-0008-0008-000000000008';

    IF v_std_res = 'TOKEN_NOT_FOUND' AND v_std_status = 'ISSUED' AND v_vip_res = 'CONFIRMED' THEN
        RAISE NOTICE '[PASS][8] offline bypass closed — STANDARD=TOKEN_NOT_FOUND (ISSUED), VIP=CONFIRMED';
    ELSE
        RAISE EXCEPTION '[FAIL][8] std_res=% std_status=% vip_res=% (want TOKEN_NOT_FOUND/ISSUED/CONFIRMED)',
            v_std_res, v_std_status, v_vip_res;
    END IF;
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S061 suite complete (transaction rolled back; no test data persisted) ---'
