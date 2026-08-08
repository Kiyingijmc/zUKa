-- =====================================================================
-- S010 (rate-limiting-purchase-initiation) — velocity check suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260702110000_domain_events_velocity_idx.sql
--   20260702110001_fn_initiate_ticket_purchase_rate_limit.sql
--
-- Posture: demo-skeptic. Every "can" gets its "cannot". Rejections are
-- checked by SQLSTATE, not by a generic caught exception; capacity and event
-- counts are checked directly against gathering_tier/domain_events, not
-- inferred from a lack of exception. zuka-tester review (this session):
-- every assertion below RAISE EXCEPTIONs on failure (not just RAISE NOTICE
-- '[FAIL]') so a broken invariant aborts the script with a non-zero exit —
-- "green" is machine-enforced, not dependent on a human reading NOTICE
-- output.
--
-- Plan-gate under test: key = person_id, window = 10 minutes, threshold = 5
-- PaymentIntentCreated events/window, rejection ERRCODE = 'ZK429'.
--
-- Assertions:
--   [1] Buyer A: 5 calls within the window all succeed (under threshold) —
--       5 tickets created, gathering_tier.tickets_sold += 5, 5
--       PaymentIntentCreated events recorded for Buyer A
--   [2] Buyer A: 6th call in the same window is rejected with the distinct
--       ERRCODE 'ZK429' (not a generic exception) — tickets_sold and event
--       count both stay unchanged (no partial state; check happens before
--       the capacity reservation)
--   [3] Buyer B: 5 calls succeed independently WHILE Buyer A is still
--       rate-limited — proves per-Person isolation (A being limited does not
--       block B)
--   [4] Window reset: Buyer A's original 5 PaymentIntentCreated events are
--       backdated past the 10-minute window (domain_events' append-only
--       triggers are disabled for this single test-only manipulation, then
--       immediately re-enabled — the suite rolls back regardless; see S009
--       precedent of manipulating recorded timestamps instead of a real
--       wall-clock wait). Buyer A then calls again and succeeds — the limit
--       is per-window, not a permanent lockout.
--   [5] Grant regression: authenticated=true, anon=false EXECUTE on the
--       modified initiate_ticket_purchase (unchanged from S007, re-verified
--       after CREATE OR REPLACE)
--   [7] Filter proof: a Person with 5 non-PaymentIntentCreated events
--       recorded in-window is NOT rate-limited — the event_type filter is
--       load-bearing, not incidental (zuka-tester review, this session)
--
-- Non-regression:
--   [8] Full chain: create_tier → publish_gathering → go_live →
--       initiate_ticket_purchase → confirm_ticket_payment →
--       create_scanner_session → check_in_ticket (MVP Proofs 1+2+3) — proves
--       S010 did not disturb the existing purchase/check-in flow for a
--       first-time caller (well under the velocity threshold).
--
-- Note: the pg_advisory_xact_lock concurrency fix (zuka-security review, this
-- session) is exercised ~11 times above but never truly CONTENDED — proving
-- it actually serializes concurrent same-Person calls needs two simultaneous
-- sessions, which this single-transaction suite cannot express. Flagged as
-- discovered work for a future session, not built here (scope discipline).
--
-- Bible registry check (PaymentIntentFailed, ScannerSessionCreated present in
-- Vol 14 Ch15) is a docs grep/read-back, run separately outside this SQL
-- suite — recorded in the session's Definition of Done, not duplicated here.
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
--
-- CLEANUP POSTURE: entire suite runs inside ONE ROLLBACK transaction.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- FIXED UUIDs (suffix ...0010)
--   auth_a / person_a: organiser
--   auth_b / person_b: Buyer A (rate-limit subject)
--   auth_c / person_c: Buyer B (independence control)
--   g1: LIVE gathering, discoverable, one high-capacity tier shared by both
--       buyers (isolation is about person_id, not tier boundaries)
-- =========================================================================

INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0010'),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0010'),
    ('cccccccc-cccc-cccc-cccc-cccccccc0010'),
    ('dddddddd-dddd-dddd-dddd-dddddddd0010'),
    ('eeeeeeee-eeee-eeee-eeee-eeeeeeee0010');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111110010',
     'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0010', 'Organiser S010', '+256700000401', true),
    ('22222222-2222-2222-2222-222222220010',
     'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0010', 'Buyer A S010', '+256700000402', true),
    ('33333333-4444-4444-4444-444444440010',
     'cccccccc-cccc-cccc-cccc-cccccccc0010', 'Buyer B S010', '+256700000403', true),
    ('55555555-6666-6666-6666-666666660010',
     'dddddddd-dddd-dddd-dddd-dddddddd0010', 'E2E Buyer S010', '+256700000404', true),
    ('77777777-8888-8888-8888-888888880010',
     'eeeeeeee-eeee-eeee-eeee-eeeeeeee0010', 'Filter Buyer S010', '+256700000405', true);

INSERT INTO public.venue (id, name, slug, is_active, geo)
VALUES
    ('44444444-4444-4444-4444-444444440010'::uuid, 'Venue KLA S010', 'venue-kla-s010', true,
     ST_SetSRID(ST_MakePoint(32.5825, 0.3476), 4326)::geography);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('55555555-0010-0000-0000-000000000001'::uuid,
     '44444444-4444-4444-4444-444444440010'::uuid, '11111111-1111-1111-1111-111111110010',
     'Velocity Test S010', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours', 'LIVE', true, 'physical', ARRAY['concert']);

INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
VALUES
    ('66666666-0010-0000-0000-000000000001'::uuid, '55555555-0010-0000-0000-000000000001'::uuid,
     'RateLimit', 5000, 50, true);

DO $$
DECLARE v_persons INT; v_venues INT; v_gatherings INT; v_tiers INT;
BEGIN
    SELECT count(*) INTO v_persons FROM public.person WHERE id::text LIKE '%0010';
    SELECT count(*) INTO v_venues FROM public.venue WHERE slug LIKE '%-s010';
    SELECT count(*) INTO v_gatherings FROM public.gathering WHERE title LIKE '%S010';
    SELECT count(*) INTO v_tiers FROM public.gathering_tier
        WHERE gathering_id IN (SELECT id FROM public.gathering WHERE title LIKE '%S010');
    RAISE NOTICE '[SETUP] persons=% venues=% gatherings=% tiers=% (expect 4, 1, 1, 1)',
        v_persons, v_venues, v_gatherings, v_tiers;
END $$;

-- =========================================================================
-- [1] Buyer A: 5 calls within the window — all succeed (under threshold)
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0010';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT; v_ok_count INT := 0; i INT;
BEGIN
    FOR i IN 1..5 LOOP
        BEGIN
            SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
                '55555555-0010-0000-0000-000000000001'::uuid,
                '66666666-0010-0000-0000-000000000001'::uuid);
            v_ok_count := v_ok_count + 1;
        EXCEPTION
            -- ZK429 is the ONE tolerated outcome, and only because assertion
            -- [1] exists to prove it does NOT happen here: all five calls are
            -- under the threshold. Counting it (rather than re-raising) keeps
            -- the ok_count<5 diagnosis available if the limiter ever fires
            -- early — that is this suite's actual subject.
            WHEN SQLSTATE 'ZK429' THEN
                RAISE NOTICE '[SETUP][WARN] Buyer A call % hit the limiter early (ZK429)', i;
            -- Anything else is an upstream break, not a rate-limiting result,
            -- and MUST abort with its true SQLSTATE.
            --
            -- This used to swallow every exception into a NOTICE and report
            -- only `ok_count=0`. When the N-1 guard (ORR §2.1) began raising
            -- ZK426 on initiate_ticket_purchase, this suite failed as
            -- "[FAIL][1] ok_count=0 tickets_sold=0 events=0" with the real
            -- cause demoted to a NOTICE — sending the reader into the
            -- rate-limiting logic for a defect that had nothing to do with it.
            -- A test that hides the SQLSTATE that broke it costs more than it
            -- saves.
            WHEN OTHERS THEN
                RAISE EXCEPTION
                  '[FAIL][1][SETUP] Buyer A call % of 5 raised % (%) — not a rate-limiting outcome; all five are under the threshold',
                  i, SQLSTATE, SQLERRM;
        END;
    END LOOP;
    PERFORM set_config('s010.a_ok_count', v_ok_count::text, true);
    RAISE NOTICE '[SETUP] Buyer A: % of 5 calls succeeded', v_ok_count;
END $$;

RESET ROLE;
DO $$
DECLARE v_sold INT; v_events INT; v_ok TEXT;
BEGIN
    v_ok := current_setting('s010.a_ok_count');
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '66666666-0010-0000-0000-000000000001'::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE recorded_by = '22222222-2222-2222-2222-222222220010'::uuid
          AND event_type = 'PaymentIntentCreated';
    IF v_ok = '5' AND v_sold = 5 AND v_events = 5 THEN
        RAISE NOTICE '[PASS][1] Buyer A: 5/5 calls under threshold succeeded, tickets_sold=5, 5 PaymentIntentCreated events';
    ELSE
        RAISE EXCEPTION '[FAIL][1] ok_count=% tickets_sold=% events=% (expected 5, 5, 5)', v_ok, v_sold, v_events;
    END IF;
END $$;

-- =========================================================================
-- [2] Buyer A: 6th call in the same window — rejected with ZK429, no
--     partial state (tickets_sold and event count unchanged)
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0010';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_sqlstate TEXT;
BEGIN
    BEGIN
        PERFORM public.initiate_ticket_purchase(
            '55555555-0010-0000-0000-000000000001'::uuid,
            '66666666-0010-0000-0000-000000000001'::uuid);
        PERFORM set_config('s010.a_6th_sqlstate', 'NO_EXCEPTION_RAISED', true);
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_sqlstate = RETURNED_SQLSTATE;
        PERFORM set_config('s010.a_6th_sqlstate', v_sqlstate, true);
    END;
END $$;

RESET ROLE;
DO $$
DECLARE v_state TEXT; v_sold INT; v_events INT;
BEGIN
    v_state := current_setting('s010.a_6th_sqlstate');
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '66666666-0010-0000-0000-000000000001'::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE recorded_by = '22222222-2222-2222-2222-222222220010'::uuid
          AND event_type = 'PaymentIntentCreated';
    IF v_state = 'ZK429' AND v_sold = 5 AND v_events = 5 THEN
        RAISE NOTICE '[PASS][2] Buyer A 6th call rejected with distinct ERRCODE ZK429; tickets_sold still 5, events still 5 (no partial state)';
    ELSE
        RAISE EXCEPTION '[FAIL][2] sqlstate=% tickets_sold=% events=% (expected ZK429, 5, 5)', v_state, v_sold, v_events;
    END IF;
END $$;

-- =========================================================================
-- [3] Buyer B: 5 calls succeed independently while Buyer A is still limited
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0010';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT; v_ok_count INT := 0; i INT;
BEGIN
    FOR i IN 1..5 LOOP
        BEGIN
            SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
                '55555555-0010-0000-0000-000000000001'::uuid,
                '66666666-0010-0000-0000-000000000001'::uuid);
            v_ok_count := v_ok_count + 1;
        EXCEPTION
            -- Same posture as the Buyer A loop. ZK429 is tolerated and counted
            -- because assertion [3] proves Buyer B is NOT limited by Buyer A's
            -- exhausted window — a ZK429 here is the very regression this
            -- suite is designed to catch, so it must reach the assertion
            -- rather than abort the run.
            WHEN SQLSTATE 'ZK429' THEN
                RAISE NOTICE '[SETUP][WARN] Buyer B call % hit the limiter (ZK429) — per-Person isolation may be broken', i;
            -- Anything else is an upstream break; abort with its true SQLSTATE
            -- instead of reporting a misleading ok_count.
            WHEN OTHERS THEN
                RAISE EXCEPTION
                  '[FAIL][3][SETUP] Buyer B call % of 5 raised % (%) — not a rate-limiting outcome',
                  i, SQLSTATE, SQLERRM;
        END;
    END LOOP;
    PERFORM set_config('s010.b_ok_count', v_ok_count::text, true);
END $$;

RESET ROLE;
DO $$
DECLARE v_sold INT; v_events_b INT; v_events_a INT; v_ok TEXT;
BEGIN
    v_ok := current_setting('s010.b_ok_count');
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '66666666-0010-0000-0000-000000000001'::uuid;
    SELECT count(*) INTO v_events_b FROM public.domain_events
        WHERE recorded_by = '33333333-4444-4444-4444-444444440010'::uuid
          AND event_type = 'PaymentIntentCreated';
    SELECT count(*) INTO v_events_a FROM public.domain_events
        WHERE recorded_by = '22222222-2222-2222-2222-222222220010'::uuid
          AND event_type = 'PaymentIntentCreated';
    IF v_ok = '5' AND v_sold = 10 AND v_events_b = 5 AND v_events_a = 5 THEN
        RAISE NOTICE '[PASS][3] Buyer B: 5/5 calls succeeded while Buyer A remained at its own limit — per-Person isolation proven (tickets_sold=10 total, A=5 events, B=5 events)';
    ELSE
        RAISE EXCEPTION '[FAIL][3] ok_count=% tickets_sold=% events_a=% events_b=% (expected 5, 10, 5, 5)', v_ok, v_sold, v_events_a, v_events_b;
    END IF;
END $$;

-- =========================================================================
-- [4] Window reset: backdate Buyer A's 5 events past the 10-minute window,
--     then Buyer A calls again and succeeds — the limit is per-window, not
--     a permanent lockout. domain_events is append-only (ADR-015); its
--     UPDATE-blocking trigger is disabled for this single, test-only
--     manipulation and immediately re-enabled (the whole suite rolls back
--     regardless — no production data is ever touched this way).
-- =========================================================================
RESET ROLE;
ALTER TABLE public.domain_events DISABLE TRIGGER domain_events_no_update;

UPDATE public.domain_events
   SET occurred_at = now() - interval '11 minutes'
 WHERE recorded_by = '22222222-2222-2222-2222-222222220010'::uuid
   AND event_type = 'PaymentIntentCreated';

ALTER TABLE public.domain_events ENABLE TRIGGER domain_events_no_update;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0010';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    BEGIN
        SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
            '55555555-0010-0000-0000-000000000001'::uuid,
            '66666666-0010-0000-0000-000000000001'::uuid);
        PERFORM set_config('s010.a_post_reset_result', 'OK', true);
    EXCEPTION WHEN OTHERS THEN
        PERFORM set_config('s010.a_post_reset_result', SQLSTATE, true);
    END;
END $$;

RESET ROLE;
DO $$
DECLARE v_result TEXT; v_sold INT; v_events_recent INT;
BEGIN
    v_result := current_setting('s010.a_post_reset_result');
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '66666666-0010-0000-0000-000000000001'::uuid;
    SELECT count(*) INTO v_events_recent FROM public.domain_events
        WHERE recorded_by = '22222222-2222-2222-2222-222222220010'::uuid
          AND event_type = 'PaymentIntentCreated'
          AND occurred_at > now() - interval '10 minutes';
    -- tickets_sold: 5 (A) + 5 (B) + 1 (A's post-reset call) = 11
    IF v_result = 'OK' AND v_sold = 11 AND v_events_recent = 1 THEN
        RAISE NOTICE '[PASS][4] Buyer A succeeded again after the window rolled off the old events — limit is per-window, not a permanent lockout (tickets_sold=11, 1 event now inside the fresh window)';
    ELSE
        RAISE EXCEPTION '[FAIL][4] result=% tickets_sold=% recent_events=% (expected OK, 11, 1)', v_result, v_sold, v_events_recent;
    END IF;
END $$;

-- =========================================================================
-- [5] Grant regression: authenticated=true, anon=false on the modified
--     initiate_ticket_purchase (unchanged from S007, re-verified after
--     CREATE OR REPLACE in this session's migration)
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    SELECT has_function_privilege('anon',
        'public.initiate_ticket_purchase(uuid, uuid, uuid)', 'EXECUTE') INTO v_anon;
    SELECT has_function_privilege('authenticated',
        'public.initiate_ticket_purchase(uuid, uuid, uuid)', 'EXECUTE') INTO v_auth;
    IF v_anon = false AND v_auth = true THEN
        RAISE NOTICE '[PASS][5] grants unchanged after CREATE OR REPLACE: anon EXECUTE=false, authenticated EXECUTE=true';
    ELSE
        RAISE EXCEPTION '[FAIL][5] anon=% authenticated=% (expected false, true)', v_anon, v_auth;
    END IF;
END $$;

-- =========================================================================
-- [7] Filter proof (zuka-tester review, this session): the velocity check
--     must count only event_type = 'PaymentIntentCreated', not any event
--     recorded_by this Person. Seed 5 NON-matching events for a fresh
--     Person, all inside the window, then prove that Person can still
--     purchase — if the function's event_type filter were ever dropped or
--     widened, this assertion would catch it (a suite with only matching
--     events in every fixture cannot distinguish "filter present" from
--     "filter silently removed").
-- =========================================================================
RESET ROLE;
INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, payload, recorded_by)
SELECT 'Ticket', gen_random_uuid(), 'PaymentIntentExpired', '{}'::jsonb,
       '77777777-8888-8888-8888-888888880010'::uuid
FROM generate_series(1, 5);

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'eeeeeeee-eeee-eeee-eeee-eeeeeeee0010';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '55555555-0010-0000-0000-000000000001'::uuid,
        '66666666-0010-0000-0000-000000000001'::uuid);
    IF v_tid IS NOT NULL THEN
        RAISE NOTICE '[PASS][7] Person with 5 non-PaymentIntentCreated events in-window still purchased successfully — event_type filter is load-bearing, not incidental';
    ELSE
        RAISE EXCEPTION '[FAIL][7] initiate_ticket_purchase returned no ticket_id';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][7] unexpectedly raised % (%) — event_type filter may be missing/wrong', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- [8] Full-chain non-regression: create_tier → publish_gathering →
--     go_live → initiate_ticket_purchase → confirm_ticket_payment →
--     create_scanner_session → check_in_ticket (MVP Proofs 1+2+3), for a
--     fresh Person well under the velocity threshold.
-- =====================================================================
RESET ROLE;
DO $$
BEGIN
    INSERT INTO public.gathering
        (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
    VALUES
        ('55555555-0010-0000-0000-000000000002'::uuid,
         '44444444-4444-4444-4444-444444440010'::uuid, '11111111-1111-1111-1111-111111110010',
         'E2E Proof S010', now() + interval '4 hours', now() + interval '4 hours' + interval '4 hours', 'DRAFT', false, 'physical', ARRAY['concert']);
    RAISE NOTICE '[SETUP][8] fresh DRAFT gathering for e2e proof';
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0010';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tier UUID;
BEGIN
    v_tier := public.create_tier('55555555-0010-0000-0000-000000000002'::uuid, 'Standard', 20000, 10, gen_random_uuid());
    PERFORM set_config('s010.e2e_tier', v_tier::text, true);
    PERFORM public.publish_gathering('55555555-0010-0000-0000-000000000002'::uuid);
    PERFORM public.go_live('55555555-0010-0000-0000-000000000002'::uuid);
    RAISE NOTICE '[PASS][8a] create_tier + publish_gathering + go_live succeeded (MVP Proof 1)';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][8a] raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- Fresh, never-before-seen Person (well under the velocity threshold) — [3]
-- already proved Buyer B is deliberately AT its own 5/window limit by this
-- point in the suite, so reusing it here would conflate "e2e chain broke"
-- with "rate limit correctly still active"; a fresh caller isolates the two.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0010';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref
      FROM public.initiate_ticket_purchase(
          '55555555-0010-0000-0000-000000000002'::uuid,
          current_setting('s010.e2e_tier')::uuid
      );
    PERFORM set_config('s010.e2e_ticket', v_tid::text, true);
    PERFORM set_config('s010.e2e_txref', v_txref, true);
    RAISE NOTICE '[PASS][8b] initiate_ticket_purchase succeeded (MVP Proof 3 step 1)';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][8b] raised % (%)', SQLSTATE, SQLERRM;
END $$;

RESET ROLE;
DO $$
DECLARE v_status TEXT; v_qr UUID;
BEGIN
    SELECT status INTO v_status FROM public.confirm_ticket_payment(
        current_setting('s010.e2e_txref'), 'flw-s010-e2e', 'successful', 20000, 'UGX'
    );
    SELECT qr_token INTO v_qr FROM public.ticket WHERE id = current_setting('s010.e2e_ticket')::uuid;
    IF v_status = 'ISSUED' AND v_qr IS NOT NULL THEN
        PERFORM set_config('s010.e2e_qr', v_qr::text, true);
        RAISE NOTICE '[PASS][8c] confirm_ticket_payment → ISSUED (MVP Proof 3 step 2)';
    ELSE
        RAISE EXCEPTION '[FAIL][8c] status=% qr=%', v_status, v_qr;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0010';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_scanner_session('55555555-0010-0000-0000-000000000002'::uuid, '246810');
    RAISE NOTICE '[PASS][8d] create_scanner_session succeeded';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][8d] raised % (%)', SQLSTATE, SQLERRM;
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT ticket_id INTO v_tid
      FROM public.check_in_ticket(current_setting('s010.e2e_qr')::uuid, '246810');
    IF v_tid IS NOT NULL THEN
        RAISE NOTICE '[PASS][8e] check_in_ticket succeeded — full loop OK (MVP Proofs 1+2+3 non-regression)';
    ELSE
        RAISE EXCEPTION '[FAIL][8e] check_in_ticket returned NULL';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][8e] raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data, including the pg_cron-adjacent
-- domain_events timestamp manipulation in [4].
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S010 suite complete (transaction rolled back; no test data persisted) ---'
