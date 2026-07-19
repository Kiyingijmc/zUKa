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
--   [9]  RS061-F3: sync_offline_scans REDEEMED-fingerprint lookup is kind-scoped
--        too — a ['vip'] session syncing an already-CHECKED_IN STANDARD token
--        gets TOKEN_NOT_FOUND, NOT ALREADY_IN/DUPLICATE (no leak about tickets
--        outside the session's authority). Inverting that predicate must FAIL
--        this test.
--   [10] RS061-F3: download_scanner_manifest (the RPC the scanner actually calls)
--        returns the NARROWED ticket_hashes for a scoped session — the offline
--        parity claim asserted end-to-end, not just on the table
--   [11] RS061-F3: authorized_kinds is NOT client-readable — anon/authenticated
--        hold no SELECT on scanner_session (the column is security-relevant
--        metadata: it says which kinds a gate will refuse)
--   [12] RS061-F2: create_scanner_session REJECTS a PIN already in use by an
--        active session on the same gathering (check_violation) — PIN uniqueness
--        is what makes the kind scope an enforceable boundary. Same PIN on a
--        DIFFERENT gathering is still allowed.
--   [13] RS061-F1: an out-of-scope scan with a CORRECT PIN does NOT consume the
--        gathering-wide wrong-PIN throttle — no scanner_pin_attempt rows, and no
--        ZK423 after >10 out-of-scope scans in the window (a correct PIN is never
--        gated by the throttle, S013's core guarantee). A genuinely wrong PIN
--        still records.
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
     'standard', 'ISSUED', 'purchase', 20000, '61000000-0008-0008-0008-0000000000a8'),
    -- T_std_throttle: out-of-scope target for the F1 throttle probe (test 13)
    ('61000000-0011-0011-0011-000000000011',
     '61000000-4444-4444-4444-444444444444',
     '61000000-1111-1111-1111-111111111111', '61000000-1111-1111-1111-111111111111',
     'standard', 'ISSUED', 'purchase', 20000, '61000000-0011-0011-0011-0000000000b1');

-- Already-REDEEMED tickets for test [9] (RS061-F3): the redeemed-fingerprint
-- lookup in sync_offline_scans is only reachable when the live-token lookup
-- misses, i.e. qr_token is already NULL and redeemed_token_fp is set. Seeded in
-- that terminal state directly — the fp is over the CANONICAL lowercase uuid
-- text, exactly as both check-in paths compute it.
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id, ticket_type, status,
     provenance_origin, price_ugx, qr_token, redeemed_token_fp, redeemed_at)
VALUES
    -- T_std_redeemed: OUT of a ['vip'] session's scope → must stay TOKEN_NOT_FOUND
    ('61000000-0009-0009-0009-000000000009',
     '61000000-4444-4444-4444-444444444444',
     '61000000-1111-1111-1111-111111111111', '61000000-1111-1111-1111-111111111111',
     'standard', 'CHECKED_IN', 'purchase', 20000, NULL,
     encode(extensions.digest(('61000000-0009-0009-0009-0000000000a9'::uuid)::text, 'sha256'), 'hex'),
     now()),
    -- T_vip_redeemed: IN scope — control proving the lookup DOES resolve (ALREADY_IN)
    ('61000000-0010-0010-0010-000000000010',
     '61000000-4444-4444-4444-444444444444',
     '61000000-1111-1111-1111-111111111111', '61000000-1111-1111-1111-111111111111',
     'vip', 'CHECKED_IN', 'purchase', 50000, NULL,
     encode(extensions.digest(('61000000-0010-0010-0010-0000000000b0'::uuid)::text, 'sha256'), 'hex'),
     now());

DO $$
DECLARE v_t INT;
BEGIN
    SELECT count(*) INTO v_t FROM public.ticket
     WHERE gathering_id = '61000000-4444-4444-4444-444444444444';
    IF v_t = 11 THEN RAISE NOTICE '[SETUP] OK — 11 tickets';
    ELSE RAISE EXCEPTION '[SETUP][FAIL] tickets=% (want 11)', v_t; END IF;
END $$;

-- A SECOND gathering, same organiser — test [12] uses it to prove the PIN
-- uniqueness check is scoped to ONE gathering, not global.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('61000000-5555-5555-5555-555555555555',
     '61000000-3333-3333-3333-333333333333',
     '61000000-1111-1111-1111-111111111111',
     'Second Gathering S061', now() + interval '1 hour', now() + interval '5 hours',
     'LIVE', true, 'physical', ARRAY['concert'], 100);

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
-- [9] RS061-F3 — the REDEEMED-fingerprint lookup is kind-scoped too.
--     A ['vip'] session syncing an already-CHECKED_IN STANDARD token must get
--     TOKEN_NOT_FOUND, never ALREADY_IN/DUPLICATE (that would leak the existence
--     and state of a ticket outside the session's authority). The VIP control
--     proves the lookup itself resolves, so a green [9] cannot be an artefact of
--     the fingerprint simply never matching.
--     TEETH: invert or delete the kind predicate on the redeemed-fp SELECT and
--     the STANDARD arm below flips to ALREADY_IN → this test FAILS.
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE
    v_sid UUID;
    v_std_res public.sync_result;
    v_vip_res public.sync_result;
BEGIN
    v_sid := current_setting('s061.sync_sid')::uuid;   -- the ['vip'] session, PIN 400400

    -- Out-of-scope REDEEMED standard token
    SELECT result INTO v_std_res FROM public.sync_offline_scans(
        v_sid, '400400',
        jsonb_build_array(jsonb_build_object(
            'qr_token', '61000000-0009-0009-0009-0000000000a9',
            'local_result', 'CONFIRMED'))
    );

    -- In-scope REDEEMED vip token (control)
    SELECT result INTO v_vip_res FROM public.sync_offline_scans(
        v_sid, '400400',
        jsonb_build_array(jsonb_build_object(
            'qr_token', '61000000-0010-0010-0010-0000000000b0',
            'local_result', 'CONFIRMED'))
    );

    IF v_std_res = 'TOKEN_NOT_FOUND' AND v_vip_res = 'ALREADY_IN' THEN
        RAISE NOTICE '[PASS][9] redeemed-fp lookup kind-scoped — out-of-scope=TOKEN_NOT_FOUND, in-scope=ALREADY_IN (no state leak)';
    ELSE
        RAISE EXCEPTION '[FAIL][9] out_of_scope_redeemed=% in_scope_redeemed=% (want TOKEN_NOT_FOUND / ALREADY_IN)',
            v_std_res, v_vip_res;
    END IF;
END $$;

-- =====================================================================
-- [10] RS061-F3 — download_scanner_manifest inherits the narrowing.
--      Test [7] read scanner_manifest directly as postgres. This asserts the
--      offline-parity claim through the RPC the scanner actually calls, with the
--      scoped session's PIN, as anon.
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sid UUID;
BEGIN
    v_sid := public.create_scanner_session(
        '61000000-4444-4444-4444-444444444444', '500500', ARRAY['vip']);
    PERFORM public.generate_scanner_manifest(
        '61000000-4444-4444-4444-444444444444', v_sid, 100, 0.01, 24);
    PERFORM set_config('s061.dl_sid', v_sid::text, true);
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE
    v_sid UUID; v_hashes TEXT[]; v_vip_hash TEXT; v_std_hash TEXT;
BEGIN
    v_sid := current_setting('s061.dl_sid')::uuid;

    SELECT ticket_hashes INTO v_hashes
      FROM public.download_scanner_manifest(v_sid, '500500');

    v_vip_hash := encode(extensions.digest(
        ('61000000-0005-0005-0005-0000000000a5'::uuid)::text, 'sha256'), 'hex');  -- T_vip_manifest
    v_std_hash := encode(extensions.digest(
        ('61000000-0006-0006-0006-0000000000a6'::uuid)::text, 'sha256'), 'hex');  -- T_std_manifest

    IF v_hashes IS NOT NULL
       AND (v_vip_hash = ANY(v_hashes)) AND NOT (v_std_hash = ANY(v_hashes)) THEN
        RAISE NOTICE '[PASS][10] download_scanner_manifest returns the kind-narrowed hash set (offline parity end-to-end)';
    ELSE
        RAISE EXCEPTION '[FAIL][10] downloaded hashes: vip_present=% std_present=% count=%',
            (v_vip_hash = ANY(v_hashes)), (v_std_hash = ANY(v_hashes)),
            COALESCE(cardinality(v_hashes), -1);
    END IF;
END $$;

-- =====================================================================
-- [11] RS061-F3 — authorized_kinds is not client-readable.
--      scanner_session is REVOKE ALL from anon/authenticated (20260630170000:60);
--      nothing pinned that, and the new column tells a reader exactly which kinds
--      a gate will refuse. Pin it at the privilege level (the RLS policy is a
--      second layer beneath this).
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOL; v_auth BOOL; v_anon_col BOOL; v_auth_col BOOL;
BEGIN
    v_anon := has_table_privilege('anon', 'public.scanner_session', 'SELECT');
    v_auth := has_table_privilege('authenticated', 'public.scanner_session', 'SELECT');
    v_anon_col := has_column_privilege('anon', 'public.scanner_session', 'authorized_kinds', 'SELECT');
    v_auth_col := has_column_privilege('authenticated', 'public.scanner_session', 'authorized_kinds', 'SELECT');

    IF NOT v_anon AND NOT v_auth AND NOT v_anon_col AND NOT v_auth_col THEN
        RAISE NOTICE '[PASS][11] authorized_kinds not client-readable (no table or column SELECT for anon/authenticated)';
    ELSE
        RAISE EXCEPTION '[FAIL][11] scanner_session SELECT reachable — anon=% auth=% anon_col=% auth_col=%',
            v_anon, v_auth, v_anon_col, v_auth_col;
    END IF;
END $$;

-- =====================================================================
-- [12] RS061-F2 — PIN reuse across active sessions on ONE gathering is rejected.
--      This is the invariant the kind boundary rests on: check_in_ticket resolves
--      whichever active session matches the PIN, so a duplicate PIN would let an
--      unscoped session answer for a scoped one and void the scope silently.
--      Also asserts the check is per-gathering, not global.
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    -- '100100' is already live on gathering A (the ['vip'] session from test [4])
    PERFORM public.create_scanner_session(
        '61000000-4444-4444-4444-444444444444', '100100');
    RAISE EXCEPTION '[FAIL][12] duplicate PIN on the same gathering was ACCEPTED — kind scope is voidable';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE '[PASS][12] duplicate PIN on the same gathering rejected (check_violation)';
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '61000000-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sid UUID;
BEGIN
    -- Same PIN on a DIFFERENT gathering must still be allowed (the resolver only
    -- ever compares sessions within one gathering).
    v_sid := public.create_scanner_session(
        '61000000-5555-5555-5555-555555555555', '100100', ARRAY['vendor']);
    IF v_sid IS NOT NULL THEN
        RAISE NOTICE '[PASS][12b] same PIN on a DIFFERENT gathering still allowed (check is per-gathering)';
    ELSE
        RAISE EXCEPTION '[FAIL][12b] cross-gathering PIN reuse returned NULL';
    END IF;
END $$;

-- =====================================================================
-- [13] RS061-F1 — an out-of-scope scan does NOT consume the wrong-PIN throttle.
--      The kind is evaluated in plpgsql AFTER the session resolves on PIN alone,
--      so a CORRECT PIN never reaches _pin_throttle_assert/_note_failure. 12 > the
--      max of 10 out-of-scope scans in the window must therefore record ZERO
--      scanner_pin_attempt rows and never raise ZK423 — S013's "a correct PIN is
--      never gated by the throttle" survives for scoped sessions.
--      TEETH: move the kind back into the session-resolution WHERE clause and this
--      test FAILS twice over (10 attempt rows, then ZK423 on scan 11).
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_pre INT;
BEGIN
    SELECT count(*) INTO v_pre FROM public.scanner_pin_attempt
     WHERE throttle_key = '61000000-4444-4444-4444-444444444444';
    PERFORM set_config('s061.attempts_pre', v_pre::text, true);
END $$;

SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_i INT; v_rows INT;
BEGIN
    FOR v_i IN 1..12 LOOP
        BEGIN
            -- correct PIN '100100' (['vip'] session), STANDARD ticket = out of scope
            SELECT count(*) INTO v_rows FROM public.check_in_ticket(
                '61000000-0011-0011-0011-0000000000b1', '100100');
            IF v_rows <> 0 THEN
                RAISE EXCEPTION '[FAIL][13] out-of-scope scan #% returned % rows (want 0)', v_i, v_rows;
            END IF;
        EXCEPTION
            WHEN sqlstate 'ZK423' THEN
                RAISE EXCEPTION '[FAIL][13] out-of-scope scan #% raised ZK423 — a CORRECT PIN was gated by the throttle (S013 regression)', v_i;
        END;
    END LOOP;
END $$;

RESET ROLE;
DO $$
DECLARE v_pre INT; v_post INT; v_status TEXT;
BEGIN
    v_pre := current_setting('s061.attempts_pre')::int;
    SELECT count(*) INTO v_post FROM public.scanner_pin_attempt
     WHERE throttle_key = '61000000-4444-4444-4444-444444444444';
    SELECT status INTO v_status FROM public.ticket WHERE id = '61000000-0011-0011-0011-000000000011';

    IF v_post = v_pre AND v_status = 'ISSUED' THEN
        RAISE NOTICE '[PASS][13] 12 out-of-scope scans recorded ZERO PIN-failure attempts and never raised; ticket still ISSUED';
    ELSE
        RAISE EXCEPTION '[FAIL][13] scanner_pin_attempt rows %→% (want unchanged), ticket status=%',
            v_pre, v_post, v_status;
    END IF;
END $$;

-- [13b] A genuinely WRONG PIN still records a failure — the throttle is narrowed,
--       not disabled.
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.check_in_ticket(
        '61000000-0011-0011-0011-0000000000b1', '000000');   -- no session has this PIN
    IF v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][13b] wrong PIN returned % rows', v_rows;
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE v_pre INT; v_post INT;
BEGIN
    v_pre := current_setting('s061.attempts_pre')::int;
    SELECT count(*) INTO v_post FROM public.scanner_pin_attempt
     WHERE throttle_key = '61000000-4444-4444-4444-444444444444';
    IF v_post = v_pre + 1 THEN
        RAISE NOTICE '[PASS][13b] a genuinely wrong PIN still records one failure — throttle narrowed, not disabled';
    ELSE
        RAISE EXCEPTION '[FAIL][13b] attempts %→% (want +1)', v_pre, v_post;
    END IF;
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S061 suite complete (transaction rolled back; no test data persisted) ---'
