-- =====================================================================
-- S006 (scanner-checkin) — Scanner session + check-in verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260630170000_scanner_session.sql
--   20260630170001_fn_check_in_ticket.sql
--
-- Assertions:
--   [1]  create_scanner_session by organiser → succeeds (returns UUID)
--   [2]  check_in_ticket (anon, valid QR + correct PIN) → CHECKED_IN;
--        TicketCheckedIn + AttendanceSeedRecord events in domain_events
--   [3]  check_in_ticket double check-in → raises 23505 (already checked in)
--   [4]  check_in_ticket expired QR token → raises check_violation
--   [2c] HARD-FAIL: check-in nulls qr_token AND writes redeemed_token_fp (R012-F3)
--   [5]  check_in_ticket wrong PIN → EMPTY result (denied), ticket untouched (S013)
--   [6]  check_in_ticket valid PIN for wrong gathering → EMPTY result (S013)
--   [7]  check_in_ticket callable by anon with no JWT → succeeds
--   [8]  create_scanner_session by non-organiser → raises insufficient_privilege
--   [9]  scanner_session table not visible to anon (non-exposure)
--   [10] scanner_session table not visible to authenticated non-owner (non-exposure)
--   [11] discovery_feed() returns rows for anon (MVP Proof 2 non-regression)
--   [12] go_live + issue_ticket chain still works (MVP Proofs 1+3 non-regression)
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
--
-- CLEANUP POSTURE:
--   Entire suite runs inside ONE ROLLBACK transaction. No separate teardown
--   needed. domain_events rows (append-only ADR-015) and scanner_session rows
--   created during tests are disposed by ROLLBACK along with all other fixtures.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- FIXED UUIDs — chosen to not overlap with any production data; readable at
-- a glance when debugging. All are for S006 tests only.
-- =========================================================================
--   auth_a:           aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa
--   auth_b:           bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb
--   person_a:         11111111-1111-1111-1111-111111111111  (organiser of gathering_a)
--   person_b:         22222222-2222-2222-2222-222222222222  (organiser of gathering_b)
--   venue:            33333333-3333-3333-3333-333333333333
--   gathering_a:      44444444-4444-4444-4444-444444444444  (LIVE, organiser=A)
--   gathering_b:      55555555-5555-5555-5555-555555555555  (LIVE, organiser=B)
--   gathering_pub:    66666666-6666-6666-6666-666666666666  (PUBLISHED, organiser=A — for go_live test)
--   ticket_checkin:   77777777-7777-7777-7777-777777777777  qr=eeeeeeee-...
--   ticket_expired:   88888888-8888-8888-8888-888888888888  qr=ffffffff-... (expires in past)
--   ticket_pin_test:  99999999-9999-9999-9999-999999999999  qr=dddddddd-... (for wrong PIN / wrong gathering)
--   ticket_anon_test: cccccccc-cccc-cccc-cccc-cccccccccccc  qr=bbbbbbbb-... (for explicit anon test [7])

-- =====================================================================
-- SETUP (as postgres — owner + BYPASSRLS)
-- =====================================================================

INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111111111',
     'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
     'Person A', '+256700000001', true),
    ('22222222-2222-2222-2222-222222222222',
     'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
     'Person B', '+256700000002', true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('33333333-3333-3333-3333-333333333333', 'Nakivubo Stadium S006', 'nakivubo-s006', true);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('44444444-4444-4444-4444-444444444444',
     '33333333-3333-3333-3333-333333333333',
     '11111111-1111-1111-1111-111111111111',
     'Night Out Kampala S006', now() + interval '1 hour', now() + interval '1 hour' + interval '4 hours', 'LIVE', true, 'physical', ARRAY['concert']),
    ('55555555-5555-5555-5555-555555555555',
     '33333333-3333-3333-3333-333333333333',
     '22222222-2222-2222-2222-222222222222',
     'Side Event S006', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours', 'LIVE', true, 'physical', ARRAY['conference']),
    ('66666666-6666-6666-6666-666666666666',
     '33333333-3333-3333-3333-333333333333',
     '11111111-1111-1111-1111-111111111111',
     'Published Gathering S006', now() + interval '3 days', now() + interval '3 days' + interval '4 hours', 'PUBLISHED', true, 'physical', ARRAY['concert']);

-- Tickets use explicit qr_token UUIDs so tests can call check_in_ticket without
-- RETURNING plumbing across DO block boundaries.
INSERT INTO public.ticket
    (id, gathering_id, owner_id, original_purchaser_id,
     ticket_type, status, provenance_origin, price_ugx, qr_token)
VALUES
    -- ticket_checkin: happy-path check-in (tests [2] and [3])
    ('77777777-7777-7777-7777-777777777777',
     '44444444-4444-4444-4444-444444444444',
     '11111111-1111-1111-1111-111111111111',
     '11111111-1111-1111-1111-111111111111',
     'standard', 'ISSUED', 'purchase', 20000,
     'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'),

    -- ticket_expired: expires_at in the past (test [4])
    ('88888888-8888-8888-8888-888888888888',
     '44444444-4444-4444-4444-444444444444',
     '11111111-1111-1111-1111-111111111111',
     '11111111-1111-1111-1111-111111111111',
     'standard', 'ISSUED', 'purchase', 20000,
     'ffffffff-ffff-ffff-ffff-ffffffffffff'),

    -- ticket_pin_test: for wrong-PIN (test [5]) and wrong-gathering (test [6])
    ('99999999-9999-9999-9999-999999999999',
     '44444444-4444-4444-4444-444444444444',
     '11111111-1111-1111-1111-111111111111',
     '11111111-1111-1111-1111-111111111111',
     'standard', 'ISSUED', 'purchase', 20000,
     'dddddddd-dddd-dddd-dddd-dddddddddddd'),

    -- ticket_anon_test: for explicit anon-no-JWT test [7]
    ('cccccccc-cccc-cccc-cccc-cccccccccccc',
     '44444444-4444-4444-4444-444444444444',
     '11111111-1111-1111-1111-111111111111',
     '11111111-1111-1111-1111-111111111111',
     'standard', 'ISSUED', 'purchase', 0,
     'bbbbbbbb-bbbb-bbbb-0000-bbbbbbbbbbbb');

-- Set past expires_at on ticket_expired (cannot be set inline above with now()-based expr)
UPDATE public.ticket
   SET expires_at = now() - interval '1 hour'
 WHERE id = '88888888-8888-8888-8888-888888888888';

-- Confirm setup
DO $$
DECLARE
    v_persons INT; v_tickets INT; v_gatherings INT;
BEGIN
    SELECT count(*) INTO v_persons    FROM public.person
        WHERE id IN ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
    SELECT count(*) INTO v_gatherings FROM public.gathering
        WHERE id IN ('44444444-4444-4444-4444-444444444444',
                     '55555555-5555-5555-5555-555555555555',
                     '66666666-6666-6666-6666-666666666666');
    SELECT count(*) INTO v_tickets    FROM public.ticket
        WHERE id IN ('77777777-7777-7777-7777-777777777777',
                     '88888888-8888-8888-8888-888888888888',
                     '99999999-9999-9999-9999-999999999999',
                     'cccccccc-cccc-cccc-cccc-cccccccccccc');
    IF v_persons = 2 AND v_gatherings = 3 AND v_tickets = 4 THEN
        RAISE NOTICE '[SETUP] OK — 2 persons, 3 gatherings, 4 tickets';
    ELSE
        RAISE EXCEPTION '[SETUP][FAIL] persons=% gatherings=% tickets=%',
            v_persons, v_gatherings, v_tickets;
    END IF;
END $$;

-- =====================================================================
-- [1] create_scanner_session by organiser → succeeds
-- =====================================================================
-- person_a creates a session for gathering_a with PIN "123456".

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_session_id UUID;
BEGIN
    v_session_id := public.create_scanner_session(
        '44444444-4444-4444-4444-444444444444',
        '123456'
    );
    IF v_session_id IS NOT NULL THEN
        RAISE NOTICE '[PASS][1] create_scanner_session returned session_id %', v_session_id;
    ELSE
        RAISE EXCEPTION '[FAIL][1] create_scanner_session returned NULL';
    END IF;
END $$;

-- Verify the session row and ScannerSessionCreated event landed.
RESET ROLE;
DO $$
DECLARE v_sessions INT; v_events INT;
BEGIN
    SELECT count(*) INTO v_sessions
      FROM public.scanner_session
     WHERE gathering_id = '44444444-4444-4444-4444-444444444444'
       AND operator_person_id = '11111111-1111-1111-1111-111111111111'
       AND is_active = true;
    SELECT count(*) INTO v_events
      FROM public.domain_events
     WHERE event_type = 'ScannerSessionCreated'
       AND payload->>'gathering_id' = '44444444-4444-4444-4444-444444444444';
    IF v_sessions = 1 AND v_events = 1 THEN
        RAISE NOTICE '[PASS][1b] scanner_session row exists; ScannerSessionCreated event appended';
    ELSE
        RAISE EXCEPTION '[FAIL][1b] sessions=% events=% (expected 1 each)', v_sessions, v_events;
    END IF;
END $$;

-- =====================================================================
-- [2] check_in_ticket (anon, valid QR + correct PIN) → CHECKED_IN
--     TicketCheckedIn + AttendanceSeedRecord both appended
-- =====================================================================

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE
    v_ticket_id    UUID;
    v_person_id    UUID;
    v_gathering_id UUID;
    v_checked_at   TIMESTAMPTZ;
BEGIN
    SELECT ticket_id, person_id, gathering_id, checked_in_at
      INTO v_ticket_id, v_person_id, v_gathering_id, v_checked_at
      FROM public.check_in_ticket(
          'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee',
          '123456'
      );
    IF v_ticket_id = '77777777-7777-7777-7777-777777777777'
       AND v_person_id = '11111111-1111-1111-1111-111111111111'
       AND v_gathering_id = '44444444-4444-4444-4444-444444444444'
       AND v_checked_at IS NOT NULL
    THEN
        RAISE NOTICE '[PASS][2] check_in_ticket returned correct ticket_id/person_id/gathering_id';
    ELSE
        RAISE EXCEPTION '[FAIL][2] check_in_ticket returned ticket=% person=% gathering=%',
            v_ticket_id, v_person_id, v_gathering_id;
    END IF;
END $$;

-- Verify ticket transitioned and both events exist.
RESET ROLE;
DO $$
DECLARE v_status TEXT; v_checkedin_events INT; v_seed_events INT;
BEGIN
    SELECT status INTO v_status FROM public.ticket
        WHERE id = '77777777-7777-7777-7777-777777777777';
    SELECT count(*) INTO v_checkedin_events FROM public.domain_events
        WHERE event_type = 'TicketCheckedIn'
          AND aggregate_id = '77777777-7777-7777-7777-777777777777';
    SELECT count(*) INTO v_seed_events FROM public.domain_events
        WHERE event_type = 'AttendanceSeedRecord'
          AND aggregate_id = '77777777-7777-7777-7777-777777777777';
    IF v_status = 'CHECKED_IN' AND v_checkedin_events = 1 AND v_seed_events = 1 THEN
        RAISE NOTICE '[PASS][2b] ticket status=CHECKED_IN; TicketCheckedIn=1; AttendanceSeedRecord=1';
    ELSE
        RAISE EXCEPTION '[FAIL][2b] status=% TicketCheckedIn=% AttendanceSeedRecord=%',
            v_status, v_checkedin_events, v_seed_events;
    END IF;
END $$;

-- =====================================================================
-- [2c] HARD-FAIL (R012-F3 back-port): check-in NULLs qr_token AND writes
--      redeemed_token_fp = ADR-023 fp of the old token, atomically. A regression
--      that stops nulling the token (re-enabling replay) must abort CI.
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_qr UUID; v_fp TEXT; v_expect TEXT;
BEGIN
    v_expect := encode(extensions.digest(
        ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'::uuid)::text, 'sha256'), 'hex');
    SELECT qr_token, redeemed_token_fp INTO v_qr, v_fp
      FROM public.ticket WHERE id = '77777777-7777-7777-7777-777777777777';
    IF v_qr IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][2c] qr_token NOT nulled on check-in (got %)', v_qr;
    END IF;
    IF v_fp IS DISTINCT FROM v_expect THEN
        RAISE EXCEPTION '[FAIL][2c] redeemed_token_fp % <> ADR-023 fp % (fp-write regression)', v_fp, v_expect;
    END IF;
    RAISE NOTICE '[PASS][2c] check-in nulled qr_token AND wrote redeemed_token_fp (hard-fail)';
END $$;

-- =====================================================================
-- [3] check_in_ticket double check-in → the replayed token no longer resolves
--     HARD-FAIL (R012-F3): a replay of the nulled token must be rejected; if it
--     succeeds, abort CI.
-- =====================================================================
-- UPDATED for S012/C2 + ADR-023: check_in_ticket now NULLs qr_token on the
-- CHECKED_IN transition (Vol 14 Ch 4 — "Permanently nulled after check-in").
-- So a replay of the SAME token after check-in can no longer find the ticket
-- and raises no_data_found (P0002) — a STRONGER anti-replay guarantee than the
-- prior status-based unique_violation. The CHECKED_IN status guard (23505)
-- remains as defense-in-depth for any path still holding a live token.
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.check_in_ticket(
        'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee',
        '123456'
    );
    RAISE EXCEPTION '[FAIL][3] double check-in SUCCEEDED (nulled-token replay was admitted)';
EXCEPTION
    WHEN no_data_found THEN
        RAISE NOTICE '[PASS][3] double check-in blocked — nulled token no longer resolves (P0002)';
    WHEN unique_violation THEN
        RAISE NOTICE '[PASS][3] double check-in blocked — CHECKED_IN status guard (23505)';
END $$;

-- =====================================================================
-- [4] check_in_ticket expired QR token → raises check_violation
-- =====================================================================

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.check_in_ticket(
        'ffffffff-ffff-ffff-ffff-ffffffffffff',
        '123456'
    );
    RAISE EXCEPTION '[FAIL][4] expired QR check-in SUCCEEDED (should have raised check_violation)';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE '[PASS][4] expired QR token raised check_violation as expected';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCEEDED exception above is raise_exception (P0001), not
    -- check_violation, so it too propagates and aborts the suite.
END $$;

-- =====================================================================
-- [5] check_in_ticket wrong PIN → EMPTY result (denied), NOT a raise
--     S013 contract change: the PIN throttle requires the wrong-PIN path to
--     COMMIT a recorded failure (trap #3), so it denies by returning zero rows
--     instead of raising. The ticket must stay ISSUED. HARD-FAIL.
-- =====================================================================

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.check_in_ticket(
        'dddddddd-dddd-dddd-dddd-dddddddddddd',
        '999999'   -- wrong PIN — no session has this PIN for gathering_a
    );
    IF v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][5] wrong PIN returned % rows (want 0/denied, S013 contract)', v_rows;
    END IF;
END $$;
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.ticket
     WHERE id = '99999999-9999-9999-9999-999999999999';
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][5] wrong-PIN attempt mutated the ticket (status %)', v_status;
    END IF;
    RAISE NOTICE '[PASS][5] wrong PIN -> empty result, ticket untouched (S013 deny-by-return)';
END $$;

-- =====================================================================
-- [6] check_in_ticket valid PIN for wrong gathering → insufficient_privilege
--     person_b creates a session for gathering_b with PIN "654321".
--     Then scanning ticket_pin_test (which is for gathering_a) with PIN "654321"
--     fails because no session for gathering_a has that PIN.
-- =====================================================================

-- Create session for gathering_b (person_b is organiser).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sb UUID;
BEGIN
    v_sb := public.create_scanner_session(
        '55555555-5555-5555-5555-555555555555',
        '654321'
    );
    IF v_sb IS NOT NULL THEN
        RAISE NOTICE '[SETUP][6] scanner_session for gathering_b created: %', v_sb;
    ELSE
        RAISE EXCEPTION '[SETUP][6][FAIL] create_scanner_session for gathering_b returned NULL';
    END IF;
END $$;

-- Now try to check in ticket_pin_test (gathering_a) using PIN "654321" (gathering_b's PIN).
-- S013 contract: contextual-blind denial is now an EMPTY result, not a raise.
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_rows INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.check_in_ticket(
        'dddddddd-dddd-dddd-dddd-dddddddddddd',
        '654321'   -- valid PIN but for gathering_b, not gathering_a
    );
    IF v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][6] wrong-gathering PIN returned % rows (want 0 — contextual-blind)', v_rows;
    END IF;
    RAISE NOTICE '[PASS][6] valid PIN for wrong gathering -> empty result (contextual-blind ✓)';
END $$;

-- =====================================================================
-- [7] check_in_ticket callable by anon with NO JWT (no jwt claim sub set)
-- =====================================================================

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_uid UUID; v_ticket_id UUID;
BEGIN
    v_uid := auth.uid();   -- must be NULL — no JWT context
    SELECT ticket_id INTO v_ticket_id
      FROM public.check_in_ticket(
          'bbbbbbbb-bbbb-bbbb-0000-bbbbbbbbbbbb',
          '123456'
      );
    IF v_uid IS NULL AND v_ticket_id = 'cccccccc-cccc-cccc-cccc-cccccccccccc' THEN
        RAISE NOTICE '[PASS][7] check_in_ticket callable by anon with no JWT (auth.uid()=NULL ✓)';
    ELSE
        RAISE EXCEPTION '[FAIL][7] auth.uid()=% ticket_id=%', v_uid, v_ticket_id;
    END IF;
END $$;

-- =====================================================================
-- [8] create_scanner_session by non-organiser → insufficient_privilege
--     person_b (bbbbbbbb-...) tries to create a session for gathering_a
--     (organiser=person_a). Ownership guard must block this.
-- =====================================================================

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_scanner_session(
        '44444444-4444-4444-4444-444444444444',  -- gathering_a (organiser=person_a)
        '111111'
    );
    RAISE EXCEPTION '[FAIL][8] non-organiser create_scanner_session SUCCEEDED (impersonation not blocked)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][8] non-organiser create_scanner_session raised insufficient_privilege';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCEEDED exception above is raise_exception (P0001), not
    -- insufficient_privilege, so it too propagates and aborts the suite.
END $$;

-- =====================================================================
-- [9] scanner_session table not visible to anon (non-exposure)
-- =====================================================================

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.scanner_session;
    IF v_count = 0 THEN
        RAISE NOTICE '[PASS][9] anon sees 0 rows from scanner_session (REVOKE ALL + default-deny RLS)';
    ELSE
        RAISE EXCEPTION '[FAIL][9] anon saw % scanner_session rows (expected 0)', v_count;
    END IF;
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][9] anon denied on scanner_session (REVOKE ALL — non-exposure enforced)';
END $$;

-- =====================================================================
-- [10] scanner_session not visible to authenticated non-owner
-- =====================================================================

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';  -- person_b
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_count INT;
BEGIN
    -- person_b tries to read person_a's scanner sessions for gathering_a.
    SELECT count(*) INTO v_count FROM public.scanner_session
        WHERE gathering_id = '44444444-4444-4444-4444-444444444444';
    IF v_count = 0 THEN
        RAISE NOTICE '[PASS][10] authenticated non-owner sees 0 scanner_session rows (RLS / REVOKE)';
    ELSE
        RAISE EXCEPTION '[FAIL][10] authenticated non-owner saw % rows (expected 0)', v_count;
    END IF;
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE '[PASS][10] authenticated non-owner denied on scanner_session (REVOKE ALL)';
END $$;

-- =====================================================================
-- [11] discovery_feed() returns rows for anon (MVP Proof 2 non-regression)
-- =====================================================================

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.discovery_feed();
    IF v_count >= 1 THEN
        RAISE NOTICE '[PASS][11] discovery_feed() returns % row(s) for anon (MVP Proof 2 ✓)', v_count;
    ELSE
        RAISE EXCEPTION '[FAIL][11] discovery_feed() returned % rows for anon (expected >= 1)', v_count;
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][11] discovery_feed() raised for anon: % (%)', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- [12] MVP Proofs 1 + 3 non-regression: go_live and issue_ticket chain
--     Creates a fresh gathering (as postgres), publishes + goes live via
--     RPCs as person_a, then issues a ticket (MVP Proof 3), then checks
--     in (MVP Proof 1 complete loop).
-- =====================================================================

-- Set up a fresh DRAFT gathering for the end-to-end proof.
RESET ROLE;
DO $$
BEGIN
    INSERT INTO public.gathering
        (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
         gathering_medium, gathering_types)
    VALUES
        ('aaaabbbb-0000-0000-0000-000000000000',
         '33333333-3333-3333-3333-333333333333',
         '11111111-1111-1111-1111-111111111111',
         'E2E Proof S006', now() + interval '6 hours', now() + interval '6 hours' + interval '4 hours', 'DRAFT', false,
         'physical', ARRAY['concert']);
    RAISE NOTICE '[SETUP][12] Fresh DRAFT gathering created for end-to-end proof';

    -- S007 UPDATE: MVP Proof 3's issuance step now goes through the real
    -- payment flow (initiate_ticket_purchase → confirm_ticket_payment), so
    -- this fixture needs a gathering_tier row to purchase against. See the
    -- 12c rewrite below — the old direct issue_ticket(...) call this test
    -- used is gone (S007 20260630180003_fn_deprecate_issue_ticket.sql closes
    -- the direct-to-ISSUED path for authenticated callers, which is the
    -- MEDIUM finding S007 exists to fix).
    INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
    VALUES ('aaaabbbb-1111-1111-1111-000000000000',
            'aaaabbbb-0000-0000-0000-000000000000',
            'Standard', 15000, 10, true);
END $$;

-- Publish (MVP Proof 1 step 1)
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_gid UUID;
BEGIN
    v_gid := public.publish_gathering('aaaabbbb-0000-0000-0000-000000000000');
    IF v_gid IS NOT NULL THEN
        RAISE NOTICE '[PASS][12a] publish_gathering succeeded → %', v_gid;
    ELSE
        RAISE EXCEPTION '[FAIL][12a] publish_gathering returned NULL';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][12a] publish_gathering raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- Go Live (MVP Proof 1 — 60-second Go Live)
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_gid UUID;
BEGIN
    v_gid := public.go_live('aaaabbbb-0000-0000-0000-000000000000');
    IF v_gid IS NOT NULL THEN
        RAISE NOTICE '[PASS][12b] go_live succeeded → status=LIVE (MVP Proof 1 ✓)';
    ELSE
        RAISE EXCEPTION '[FAIL][12b] go_live returned NULL';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][12b] go_live raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- Issue ticket (MVP Proof 3 — 3-tap ticket)
-- S007 UPDATE: the old direct issue_ticket(...) call is gone (deprecated for
-- authenticated callers — Vol 14 Ch10 Rule 2, S007). MVP Proof 3 now proves
-- the real chain: initiate_ticket_purchase (buyer, PAYMENT_PENDING) →
-- confirm_ticket_payment (simulates the Flutterwave webhook, run as the
-- postgres superuser standing in for the webhook Edge Function's service_role
-- connection — see S007 test suite for the RPC's own dedicated coverage).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_ref TEXT; v_amt BIGINT; v_txref TEXT;
BEGIN
    SELECT ticket_id, ticket_ref, amount_ugx, tx_ref
      INTO v_tid, v_ref, v_amt, v_txref
      FROM public.initiate_ticket_purchase(
          'aaaabbbb-0000-0000-0000-000000000000',
          'aaaabbbb-1111-1111-1111-000000000000'
      );
    IF v_tid IS NOT NULL AND v_txref IS NOT NULL THEN
        RAISE NOTICE '[PASS][12c] initiate_ticket_purchase succeeded → ref=% amount=% (MVP Proof 3 step 1 ✓)', v_ref, v_amt;
        PERFORM set_config('s006_test.e2e_ticket_id', v_tid::text, true);
        PERFORM set_config('s006_test.e2e_tx_ref', v_txref, true);
    ELSE
        RAISE EXCEPTION '[FAIL][12c] initiate_ticket_purchase returned NULL ticket_id or tx_ref';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][12c] initiate_ticket_purchase raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- Simulate the Flutterwave webhook confirming payment (postgres superuser
-- stands in for the webhook Edge Function's service_role connection).
RESET ROLE;
DO $$
DECLARE v_tid UUID; v_status TEXT; v_qr UUID;
BEGIN
    SELECT ticket_id, status
      INTO v_tid, v_status
      FROM public.confirm_ticket_payment(
          current_setting('s006_test.e2e_tx_ref'),
          'flw-e2e-test-id', 'successful', 15000, 'UGX'
      );
    IF v_status = 'ISSUED' THEN
        SELECT qr_token INTO v_qr FROM public.ticket WHERE id = v_tid;
        RAISE NOTICE '[PASS][12c2] confirm_ticket_payment → ISSUED (MVP Proof 3 step 2 ✓)';
        PERFORM set_config('s006_test.e2e_qr', v_qr::text, true);
    ELSE
        RAISE EXCEPTION '[FAIL][12c2] confirm_ticket_payment returned status=%', v_status;
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][12c2] confirm_ticket_payment raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- Create scanner session for the e2e gathering and check in the ticket.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sid UUID;
BEGIN
    v_sid := public.create_scanner_session('aaaabbbb-0000-0000-0000-000000000000', '777777');
    IF v_sid IS NOT NULL THEN
        RAISE NOTICE '[PASS][12d] create_scanner_session for e2e gathering succeeded';
    ELSE
        RAISE EXCEPTION '[FAIL][12d] create_scanner_session for e2e returned NULL';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][12d] create_scanner_session raised % (%)', SQLSTATE, SQLERRM;
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_qr UUID; v_tid UUID;
BEGIN
    v_qr := current_setting('s006_test.e2e_qr')::uuid;
    SELECT ticket_id INTO v_tid
      FROM public.check_in_ticket(v_qr, '777777');
    IF v_tid IS NOT NULL THEN
        RAISE NOTICE '[PASS][12e] check_in_ticket succeeded for e2e ticket → full loop ✓';
        RAISE NOTICE '[PASS][12]  MVP Proofs 1+2+3 non-regression: all pass end-to-end';
    ELSE
        RAISE EXCEPTION '[FAIL][12e] check_in_ticket returned NULL for e2e ticket';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][12e] e2e check_in_ticket raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data (see header note).
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S006 suite complete (transaction rolled back; no test data persisted) ---'
