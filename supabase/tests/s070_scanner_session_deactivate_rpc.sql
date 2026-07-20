-- =====================================================================
-- S070 (scanner-session-deactivate-rpc) — deactivate_scanner_session suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migration under test):
--   20260720120000_fn_deactivate_scanner_session.sql
-- Composes with (unchanged, exercised for the deactivation contract):
--   20260630170000_scanner_session.sql          (create_scanner_session, the table)
--   20260719160000_scanner_authorized_kinds.sql (create_scanner_session active-PIN
--                                                 uniqueness RS061-F2; check_in_ticket;
--                                                 sync_offline_scans)
--   20260704100002_pin_hardening_functions.sql  (download_scanner_manifest)
--
-- Assertions:
--   [1]  operator (session creator) deactivates → true; is_active flips to false;
--        exactly ONE ScannerSessionDeactivated event appended for that session
--   [1c] that event's contract is exact: ScannerSession/v1, recorded_by = operator's
--        Person, payload = {session_id, gathering_id, operator_person_id}, source tag
--   [2]  non-owner Person → insufficient_privilege; row unchanged; no event
--   [2m] missing session id → insufficient_privilege (non-disclosure: a missing row
--        and a non-owned row are indistinguishable — never no_data_found)
--   [3]  second deactivate on an already-inactive session → no-op true; STILL exactly
--        ONE ScannerSessionDeactivated event (no duplicate — idempotent)
--   [4a] post-deactivation check_in_ticket with that session's PIN → 0 rows, ticket
--        untouched (behaves exactly like the wrong-PIN case; no exception)
--   [4b] post-deactivation download_scanner_manifest with that PIN → 0 rows (no exception)
--   [4c] post-deactivation sync_offline_scans with that PIN → 0 rows (no exception)
--   [5a] active session on a gathering blocks reusing its PIN (RS061-F2 fires:
--        check_violation) — proving the guard the rotation test then clears is real
--   [5b] deactivate that session, then create_scanner_session for the SAME gathering
--        with the SAME PIN succeeds — rotation by composition (the active-PIN
--        uniqueness check no longer sees the retired session)
--   [6]  anon cannot call deactivate_scanner_session at all → insufficient_privilege
--        (REVOKE EXECUTE FROM PUBLIC, anon holds)
--   [7]  grant posture verified via has_function_privilege (NOT migration text):
--        anon=false, authenticated=true
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
--
-- CLEANUP POSTURE:
--   Entire suite runs inside ONE ROLLBACK transaction. domain_events rows
--   (append-only ADR-015) and scanner_session rows created here are disposed by
--   ROLLBACK along with all other fixtures. No separate teardown.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- FIXED UUIDs (S070 tests only; hex-safe; no overlap with production/S006).
--   auth_a:      70000000-0000-0000-0000-00000000000a
--   auth_b:      70000000-0000-0000-0000-00000000000b
--   person_a:    70000000-0000-0000-0000-0000000000a1  (organiser + operator)
--   person_b:    70000000-0000-0000-0000-0000000000b1  (non-owner)
--   venue:       70000000-0000-0000-0000-0000000000c0
--   gathering_a: 70000000-0000-0000-0000-0000000000d0  (LIVE, organiser=A)
--   ticket_scan: 70000000-0000-0000-0000-0000000000e0  qr=70000000-...-0000000000f0
-- =========================================================================

-- =====================================================================
-- SETUP (as postgres — owner + BYPASSRLS)
-- =====================================================================

INSERT INTO auth.users (id) VALUES
    ('70000000-0000-0000-0000-00000000000a'),
    ('70000000-0000-0000-0000-00000000000b');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('70000000-0000-0000-0000-0000000000a1',
     '70000000-0000-0000-0000-00000000000a',
     'Operator A S070', '+256700070001', true),
    ('70000000-0000-0000-0000-0000000000b1',
     '70000000-0000-0000-0000-00000000000b',
     'Person B S070', '+256700070002', true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('70000000-0000-0000-0000-0000000000c0', 'Gate Venue S070', 'gate-venue-s070', true);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('70000000-0000-0000-0000-0000000000d0',
     '70000000-0000-0000-0000-0000000000c0',
     '70000000-0000-0000-0000-0000000000a1',
     'Gate Night S070', now() + interval '1 hour', now() + interval '1 hour' + interval '4 hours',
     'LIVE', true, 'physical', ARRAY['concert']);

-- Live ISSUED ticket for the post-deactivation check_in_ticket test.
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id,
     ticket_type, status, provenance_origin, price_ugx, qr_token)
VALUES
    ('70000000-0000-0000-0000-0000000000e0',
     '70000000-0000-0000-0000-0000000000d0',
     '70000000-0000-0000-0000-0000000000a1',
     '70000000-0000-0000-0000-0000000000a1',
     'standard', 'ISSUED', 'purchase', 20000,
     '70000000-0000-0000-0000-0000000000f0');

DO $$
DECLARE v_persons INT; v_gatherings INT; v_tickets INT;
BEGIN
    SELECT count(*) INTO v_persons FROM public.person
        WHERE id IN ('70000000-0000-0000-0000-0000000000a1','70000000-0000-0000-0000-0000000000b1');
    SELECT count(*) INTO v_gatherings FROM public.gathering
        WHERE id = '70000000-0000-0000-0000-0000000000d0';
    SELECT count(*) INTO v_tickets FROM public.ticket
        WHERE id = '70000000-0000-0000-0000-0000000000e0';
    IF v_persons = 2 AND v_gatherings = 1 AND v_tickets = 1 THEN
        RAISE NOTICE '[SETUP] OK — 2 persons, 1 gathering, 1 ticket';
    ELSE
        RAISE EXCEPTION '[SETUP][FAIL] persons=% gatherings=% tickets=%',
            v_persons, v_gatherings, v_tickets;
    END IF;
END $$;

-- =====================================================================
-- [1] operator (creator) deactivates their own session → true; is_active=false;
--     exactly one ScannerSessionDeactivated event appended.
-- =====================================================================
-- person_a creates session1 (PIN 424242) then deactivates it.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '70000000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sid UUID; v_ok BOOLEAN;
BEGIN
    v_sid := public.create_scanner_session('70000000-0000-0000-0000-0000000000d0', '424242');
    PERFORM set_config('s070_test.session1', v_sid::text, true);

    v_ok := public.deactivate_scanner_session(v_sid);
    IF v_ok IS DISTINCT FROM true THEN
        RAISE EXCEPTION '[FAIL][1] deactivate_scanner_session returned % (want true)', v_ok;
    END IF;
    RAISE NOTICE '[PASS][1] operator deactivated own session % → true', v_sid;
END $$;

RESET ROLE;
DO $$
DECLARE
    v_active BOOLEAN; v_events INT;
    v_agg TEXT; v_ver INT; v_recorded_by UUID;
    v_p_session UUID; v_p_gathering UUID; v_p_operator UUID; v_src TEXT;
BEGIN
    SELECT is_active INTO v_active FROM public.scanner_session
     WHERE id = current_setting('s070_test.session1')::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type = 'ScannerSessionDeactivated'
       AND aggregate_id = current_setting('s070_test.session1')::uuid;
    IF NOT (v_active = false AND v_events = 1) THEN
        RAISE EXCEPTION '[FAIL][1b] is_active=% deactivated_events=% (want false, 1)', v_active, v_events;
    END IF;
    RAISE NOTICE '[PASS][1b] is_active=false; exactly one ScannerSessionDeactivated event';

    -- [1c] Enforce the event CONTRACT, not just its count: aggregate_type, version,
    -- recorded_by, and payload keys (session/gathering/operator) must be exactly the
    -- durable values — never a spoofable input. recorded_by = the operator's Person.
    SELECT aggregate_type, event_version, recorded_by,
           (payload->>'session_id')::uuid, (payload->>'gathering_id')::uuid,
           (payload->>'operator_person_id')::uuid, metadata->>'source'
      INTO v_agg, v_ver, v_recorded_by,
           v_p_session, v_p_gathering, v_p_operator, v_src
      FROM public.domain_events
     WHERE event_type = 'ScannerSessionDeactivated'
       AND aggregate_id = current_setting('s070_test.session1')::uuid;
    IF v_agg = 'ScannerSession'
       AND v_ver = 1
       AND v_recorded_by = '70000000-0000-0000-0000-0000000000a1'
       AND v_p_session   = current_setting('s070_test.session1')::uuid
       AND v_p_gathering = '70000000-0000-0000-0000-0000000000d0'
       AND v_p_operator  = '70000000-0000-0000-0000-0000000000a1'
       AND v_src = 'rpc:deactivate_scanner_session'
    THEN
        RAISE NOTICE '[PASS][1c] event contract exact — ScannerSession/v1, recorded_by=operator, payload session+gathering+operator, source tag';
    ELSE
        RAISE EXCEPTION '[FAIL][1c] event contract drift: agg=% ver=% recorded_by=% session=% gathering=% operator=% src=%',
            v_agg, v_ver, v_recorded_by, v_p_session, v_p_gathering, v_p_operator, v_src;
    END IF;
END $$;

-- =====================================================================
-- [2] non-owner Person → insufficient_privilege; row unchanged; no event.
-- =====================================================================
-- person_a creates session2 (still active); person_b tries to deactivate it.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '70000000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sid UUID;
BEGIN
    v_sid := public.create_scanner_session('70000000-0000-0000-0000-0000000000d0', '535353');
    PERFORM set_config('s070_test.session2', v_sid::text, true);
    RAISE NOTICE '[SETUP][2] session2 created % (active)', v_sid;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '70000000-0000-0000-0000-00000000000b';   -- person_b
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.deactivate_scanner_session(current_setting('s070_test.session2')::uuid);
    RAISE EXCEPTION '[FAIL][2] non-owner deactivate SUCCEEDED (ownership guard not enforced)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][2] non-owner deactivate raised insufficient_privilege';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCEEDED exception above is raise_exception (P0001), not
    -- insufficient_privilege, so it too propagates and aborts the suite.
END $$;

RESET ROLE;
DO $$
DECLARE v_active BOOLEAN; v_events INT;
BEGIN
    SELECT is_active INTO v_active FROM public.scanner_session
     WHERE id = current_setting('s070_test.session2')::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type = 'ScannerSessionDeactivated'
       AND aggregate_id = current_setting('s070_test.session2')::uuid;
    IF v_active = true AND v_events = 0 THEN
        RAISE NOTICE '[PASS][2b] session2 still active; no ScannerSessionDeactivated event';
    ELSE
        RAISE EXCEPTION '[FAIL][2b] is_active=% events=% (want true, 0)', v_active, v_events;
    END IF;
END $$;

-- =====================================================================
-- [2m] missing session id → insufficient_privilege (non-disclosure — NOT
--      no_data_found; a caller must not learn whether a session id exists).
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '70000000-0000-0000-0000-00000000000b';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.deactivate_scanner_session('70000000-0000-0000-0000-000000000999'::uuid);
    RAISE EXCEPTION '[FAIL][2m] deactivate of a nonexistent session SUCCEEDED';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][2m] missing session → insufficient_privilege (non-disclosure ✓)';
    WHEN no_data_found THEN
        RAISE EXCEPTION '[FAIL][2m] missing session leaked existence via no_data_found (want insufficient_privilege)';
END $$;

-- =====================================================================
-- [3] idempotent: second deactivate on the already-inactive session1 → true,
--     and STILL exactly one ScannerSessionDeactivated event (no duplicate).
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '70000000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ok BOOLEAN;
BEGIN
    v_ok := public.deactivate_scanner_session(current_setting('s070_test.session1')::uuid);
    IF v_ok IS DISTINCT FROM true THEN
        RAISE EXCEPTION '[FAIL][3] repeat deactivate returned % (want true no-op)', v_ok;
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE v_events INT;
BEGIN
    SELECT count(*) INTO v_events FROM public.domain_events
     WHERE event_type = 'ScannerSessionDeactivated'
       AND aggregate_id = current_setting('s070_test.session1')::uuid;
    IF v_events = 1 THEN
        RAISE NOTICE '[PASS][3] repeat deactivate is a no-op success — still exactly ONE event';
    ELSE
        RAISE EXCEPTION '[FAIL][3] ScannerSessionDeactivated event count=% after repeat (want 1)', v_events;
    END IF;
END $$;

-- =====================================================================
-- [4a] post-deactivation check_in_ticket with session1's PIN → 0 rows, ticket
--      untouched — identical to the wrong-PIN case, no exception. (session1 is
--      inactive; no active session on gathering_a carries PIN 424242.)
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.check_in_ticket(
        '70000000-0000-0000-0000-0000000000f0',   -- live qr token
        '424242'                                    -- deactivated session's PIN
    );
    IF v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][4a] check_in_ticket admitted % rows against a deactivated session (want 0)', v_rows;
    END IF;
END $$;
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.ticket
     WHERE id = '70000000-0000-0000-0000-0000000000e0';
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][4a] ticket mutated by a deactivated-session scan (status %)', v_status;
    END IF;
    RAISE NOTICE '[PASS][4a] deactivated session PIN → check_in_ticket empty, ticket untouched (wrong-PIN parity)';
END $$;

-- =====================================================================
-- [4b] post-deactivation download_scanner_manifest with that PIN → 0 rows.
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.download_scanner_manifest(
        current_setting('s070_test.session1')::uuid, '424242'
    );
    IF v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][4b] download_scanner_manifest returned % rows for a deactivated session (want 0)', v_rows;
    END IF;
    RAISE NOTICE '[PASS][4b] deactivated session → download_scanner_manifest empty (no exception)';
END $$;

-- =====================================================================
-- [4c] post-deactivation sync_offline_scans with that PIN → 0 rows.
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.sync_offline_scans(
        current_setting('s070_test.session1')::uuid,
        '424242',
        jsonb_build_array(
            jsonb_build_object('qr_token', '70000000-0000-0000-0000-0000000000f0',
                               'local_result', 'VALID')
        )
    );
    IF v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][4c] sync_offline_scans returned % rows for a deactivated session (want 0)', v_rows;
    END IF;
    RAISE NOTICE '[PASS][4c] deactivated session → sync_offline_scans empty (no exception)';
END $$;

-- Confirm the ticket is STILL ISSUED after all three deactivated-session reads.
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.ticket
     WHERE id = '70000000-0000-0000-0000-0000000000e0';
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][4] ticket no longer ISSUED after deactivated-session reads (status %)', v_status;
    END IF;
    RAISE NOTICE '[PASS][4] ticket remained ISSUED — a deactivated session admits nothing on any path';
END $$;

-- =====================================================================
-- [5] Rotation by composition. First prove the RS061-F2 active-PIN-uniqueness
--     guard is REAL (reusing an active PIN raises check_violation); then prove
--     deactivating clears it so the SAME PIN can be re-issued.
-- =====================================================================
-- [5a] create session_r1 (PIN 606060); a second create with the SAME PIN on the
--      same gathering must be rejected while session_r1 is active.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '70000000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sid UUID;
BEGIN
    v_sid := public.create_scanner_session('70000000-0000-0000-0000-0000000000d0', '606060');
    PERFORM set_config('s070_test.session_r1', v_sid::text, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '70000000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_scanner_session('70000000-0000-0000-0000-0000000000d0', '606060');
    RAISE EXCEPTION '[FAIL][5a] second active session reused PIN 606060 without a raise (RS061-F2 guard gone)';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE '[PASS][5a] active-PIN reuse blocked (check_violation) — RS061-F2 guard is real';
END $$;

-- [5b] deactivate session_r1, then re-create with the SAME PIN → succeeds.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '70000000-0000-0000-0000-00000000000a';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ok BOOLEAN; v_sid2 UUID;
BEGIN
    v_ok := public.deactivate_scanner_session(current_setting('s070_test.session_r1')::uuid);
    IF v_ok IS DISTINCT FROM true THEN
        RAISE EXCEPTION '[FAIL][5b] deactivate of session_r1 returned % (want true)', v_ok;
    END IF;

    -- Same PIN, same gathering — must now succeed (the retired session is ignored
    -- by the active-PIN-uniqueness check). This is PIN rotation by composition.
    v_sid2 := public.create_scanner_session('70000000-0000-0000-0000-0000000000d0', '606060');
    IF v_sid2 IS NULL OR v_sid2 = current_setting('s070_test.session_r1')::uuid THEN
        RAISE EXCEPTION '[FAIL][5b] rotation create returned % (want a fresh session id)', v_sid2;
    END IF;
    RAISE NOTICE '[PASS][5b] deactivate → re-create same PIN succeeded (rotation by composition ✓)';
END $$;

-- =====================================================================
-- [6] anon cannot call deactivate_scanner_session (REVOKE EXECUTE FROM PUBLIC, anon).
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.deactivate_scanner_session(current_setting('s070_test.session2')::uuid);
    RAISE EXCEPTION '[FAIL][6] anon called deactivate_scanner_session (EXECUTE not revoked)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][6] anon denied EXECUTE on deactivate_scanner_session';
END $$;

-- =====================================================================
-- [7] grant posture verified via has_function_privilege (NOT migration text):
--     anon=false (REVOKE FROM PUBLIC, anon held), authenticated=true.
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    v_anon := has_function_privilege('anon', 'public.deactivate_scanner_session(uuid)', 'EXECUTE');
    v_auth := has_function_privilege('authenticated', 'public.deactivate_scanner_session(uuid)', 'EXECUTE');
    IF v_anon = false AND v_auth = true THEN
        RAISE NOTICE '[PASS][7] has_function_privilege: anon=false, authenticated=true (grant posture ✓)';
    ELSE
        RAISE EXCEPTION '[FAIL][7] has_function_privilege anon=% authenticated=% (want false, true)', v_anon, v_auth;
    END IF;
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data (see header note).
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S070 suite complete (transaction rolled back; no test data persisted) ---'
