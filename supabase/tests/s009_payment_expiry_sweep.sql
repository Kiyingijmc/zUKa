-- =====================================================================
-- S009 (payment-expiry-sweep) — pg_cron PAYMENT_PENDING expiry suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260702100000_fn_expire_pending_tickets.sql
--   20260702100001_schedule_expire_pending_tickets_cron.sql
--
-- Posture: demo-skeptic. Every "can" gets its "cannot". Status transitions
-- and capacity changes are checked directly against the ticket/gathering_tier
-- rows, not inferred from a lack of exception.
--
-- Assertions:
--   [1] PAYMENT_PENDING ticket older than TTL (30min default) → EXPIRED;
--       gathering_tier.tickets_sold decrements by 1
--   [2] PAYMENT_PENDING ticket younger than TTL → untouched (still
--       PAYMENT_PENDING, capacity still reserved)
--   [3] already-ISSUED ticket (even if its created_at is old) → untouched
--   [4] already-FAILED ticket (even if its created_at is old) → untouched
--   [5] PaymentIntentExpired persisted for the [1] ticket — queried back,
--       not assumed — with the expected payload shape
--   [6] No PaymentIntentExpired emitted for the untouched tickets ([2]/[3]/[4])
--   [7] RACE: confirm_ticket_payment lands on a ticket that is already past
--       the TTL, BEFORE the sweep runs on it → ticket ends ISSUED, never
--       EXPIRED; capacity stays reserved (not released); no expiry event.
--       Proves "payment confirmation wins if it gets there first" (this
--       session's plan-gate commitment) via the real ordering the row-lock
--       protocol guarantees: whichever transaction commits first wins, and
--       the second transaction's own status predicate excludes the row.
--   [8] Grant check: anon and authenticated have NO EXECUTE on
--       expire_pending_tickets (only a superuser-equivalent caller —
--       pg_cron's job role locally — can invoke it)
--   [9] pg_cron job registered: name, schedule (*/5 * * * *), command, active
--
-- Non-regression:
--   [10] Full chain: create_tier → publish_gathering → go_live →
--        initiate_ticket_purchase → confirm_ticket_payment →
--        create_scanner_session → check_in_ticket (MVP Proofs 1+2+3) —
--        proves S009 did not disturb the existing purchase/check-in flow.
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
--
-- CLEANUP POSTURE: entire suite runs inside ONE ROLLBACK transaction.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- FIXED UUIDs (suffix ...0009)
--   auth_a / person_a: organiser
--   auth_b / person_b: buyer
--   g1: LIVE gathering, discoverable, hosts 5 tiers (one per scenario, so
--       capacity changes on one tier never contaminate another)
-- =========================================================================

INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0009'),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0009'),
    ('cccccccc-cccc-cccc-cccc-cccccccc0009');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111110009',
     'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0009', 'Organiser S009', '+256700000301', true),
    ('22222222-2222-2222-2222-222222220009',
     'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0009', 'Buyer S009', '+256700000302', true),
    -- S010 patch: dedicated e2e buyer for section [10]. The [1]-[7] fixtures
    -- above already spend the original Buyer's S010 rate-limit budget (5
    -- initiate_ticket_purchase calls in setup), so section [10]'s own
    -- purchase call needs a Person that hasn't touched that budget — same
    -- pattern S007 used when it patched s006's suite for its own schema
    -- change (see S007 session record).
    ('33333333-cccc-cccc-cccc-cccccccc0009',
     'cccccccc-cccc-cccc-cccc-cccccccc0009', 'E2E Buyer S009', '+256700000303', true);

INSERT INTO public.venue (id, name, slug, is_active, geo)
VALUES
    ('33333333-3333-3333-3333-333333330009'::uuid, 'Venue KLA S009', 'venue-kla-s009', true,
     ST_SetSRID(ST_MakePoint(32.5825, 0.3476), 4326)::geography);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('44444444-0009-0000-0000-000000000001'::uuid,
     '33333333-3333-3333-3333-333333330009'::uuid, '11111111-1111-1111-1111-111111110009',
     'Sweep Test S009', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours', 'LIVE', true, 'physical', ARRAY['concert']);

INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
VALUES
    ('55555555-0009-0000-0000-000000000001'::uuid, '44444444-0009-0000-0000-000000000001'::uuid, 'Old-PP',   5000, 10, true), -- [1]
    ('55555555-0009-0000-0000-000000000002'::uuid, '44444444-0009-0000-0000-000000000001'::uuid, 'Young-PP', 5000, 10, true), -- [2]
    ('55555555-0009-0000-0000-000000000003'::uuid, '44444444-0009-0000-0000-000000000001'::uuid, 'Old-ISSUED', 5000, 10, true), -- [3]
    ('55555555-0009-0000-0000-000000000004'::uuid, '44444444-0009-0000-0000-000000000001'::uuid, 'Old-FAILED', 5000, 10, true), -- [4]
    ('55555555-0009-0000-0000-000000000005'::uuid, '44444444-0009-0000-0000-000000000001'::uuid, 'Race',       5000, 10, true); -- [7]

DO $$
DECLARE v_persons INT; v_venues INT; v_gatherings INT; v_tiers INT;
BEGIN
    SELECT count(*) INTO v_persons FROM public.person WHERE id::text LIKE '%0009';
    SELECT count(*) INTO v_venues FROM public.venue WHERE slug LIKE '%-s009';
    SELECT count(*) INTO v_gatherings FROM public.gathering WHERE title LIKE '%S009';
    SELECT count(*) INTO v_tiers FROM public.gathering_tier
        WHERE gathering_id IN (SELECT id FROM public.gathering WHERE title LIKE '%S009');
    RAISE NOTICE '[SETUP] persons=% venues=% gatherings=% tiers=% (expect 2, 1, 1, 5)',
        v_persons, v_venues, v_gatherings, v_tiers;
END $$;

-- =========================================================================
-- Buyer purchases against all 5 tiers, then we manipulate each ticket into
-- its target starting state before the sweep runs once at the end.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0009';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0009-0000-0000-000000000001'::uuid, '55555555-0009-0000-0000-000000000001'::uuid);
    PERFORM set_config('s009.t1', v_tid::text, true);
    PERFORM set_config('s009.t1_txref', v_txref, true);

    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0009-0000-0000-000000000001'::uuid, '55555555-0009-0000-0000-000000000002'::uuid);
    PERFORM set_config('s009.t2', v_tid::text, true);

    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0009-0000-0000-000000000001'::uuid, '55555555-0009-0000-0000-000000000003'::uuid);
    PERFORM set_config('s009.t3', v_tid::text, true);
    PERFORM set_config('s009.t3_txref', v_txref, true);

    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0009-0000-0000-000000000001'::uuid, '55555555-0009-0000-0000-000000000004'::uuid);
    PERFORM set_config('s009.t4', v_tid::text, true);
    PERFORM set_config('s009.t4_txref', v_txref, true);

    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0009-0000-0000-000000000001'::uuid, '55555555-0009-0000-0000-000000000005'::uuid);
    PERFORM set_config('s009.t5', v_tid::text, true);
    PERFORM set_config('s009.t5_txref', v_txref, true);

    RAISE NOTICE '[SETUP] 5 PAYMENT_PENDING tickets created: t1=% t2=% t3=% t4=% t5=%',
        current_setting('s009.t1'), current_setting('s009.t2'),
        current_setting('s009.t3'), current_setting('s009.t4'), current_setting('s009.t5');
END $$;

-- t3 → confirm successful (ISSUED); t4 → confirm failed (FAILED). Both then
-- backdated so an incorrect sweep (one that ignores status) would be exposed.
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.confirm_ticket_payment(
        current_setting('s009.t3_txref'), 'flw-s009-t3', 'successful', 5000, 'UGX');
    IF v_status <> 'ISSUED' THEN
        RAISE NOTICE '[SETUP][WARN] t3 confirm expected ISSUED, got %', v_status;
    END IF;

    SELECT status INTO v_status FROM public.confirm_ticket_payment(
        current_setting('s009.t4_txref'), 'flw-s009-t4', 'failed', 5000, 'UGX');
    IF v_status <> 'FAILED' THEN
        RAISE NOTICE '[SETUP][WARN] t4 confirm expected FAILED, got %', v_status;
    END IF;
END $$;

-- Backdate created_at on t1, t3, t4, t5 to 45 minutes ago (past the 30-min
-- default TTL). t2 stays at "now" (well within TTL).
RESET ROLE;
UPDATE public.ticket SET created_at = now() - interval '45 minutes'
    WHERE id::text IN (
        current_setting('s009.t1'), current_setting('s009.t3'),
        current_setting('s009.t4'), current_setting('s009.t5')
    );

-- =========================================================================
-- [7] RACE — before the sweep runs at all, confirm_ticket_payment lands on
--     t5 (already past TTL, still PAYMENT_PENDING). This is the ordering the
--     row-lock protocol guarantees decides the outcome: whichever call
--     reaches the row first and commits wins. Here confirm goes first.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.confirm_ticket_payment(
        current_setting('s009.t5_txref'), 'flw-s009-t5-race', 'successful', 5000, 'UGX');
    IF v_status = 'ISSUED' THEN
        RAISE NOTICE '[SETUP][7] t5 confirmed ISSUED before sweep ran (race precondition set)';
    ELSE
        RAISE NOTICE '[SETUP][WARN][7] t5 confirm expected ISSUED, got %', v_status;
    END IF;
END $$;

-- =========================================================================
-- Run the sweep once, for all fixtures above, at the default 30-minute TTL.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_expired_count INT;
BEGIN
    SELECT expired_count INTO v_expired_count FROM public.expire_pending_tickets();
    PERFORM set_config('s009.expired_count', v_expired_count::text, true);
    RAISE NOTICE '[SWEEP] expire_pending_tickets() ran, expired_count=%', v_expired_count;
END $$;

-- =====================================================================
-- [1] t1: old PAYMENT_PENDING → EXPIRED; tier1 tickets_sold released to 0
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_status TEXT; v_sold INT;
BEGIN
    SELECT status INTO v_status FROM public.ticket WHERE id = current_setting('s009.t1')::uuid;
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '55555555-0009-0000-0000-000000000001'::uuid;
    IF v_status = 'EXPIRED' AND v_sold = 0 THEN
        RAISE NOTICE '[PASS][1] old PAYMENT_PENDING ticket → EXPIRED, tier tickets_sold released to 0';
    ELSE
        RAISE EXCEPTION '[FAIL][1] status=% tickets_sold=% (expected EXPIRED, 0)', v_status, v_sold;
    END IF;
END $$;

-- =====================================================================
-- [2] t2: young PAYMENT_PENDING → untouched, capacity still reserved
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_status TEXT; v_sold INT;
BEGIN
    SELECT status INTO v_status FROM public.ticket WHERE id = current_setting('s009.t2')::uuid;
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '55555555-0009-0000-0000-000000000002'::uuid;
    IF v_status = 'PAYMENT_PENDING' AND v_sold = 1 THEN
        RAISE NOTICE '[PASS][2] young PAYMENT_PENDING ticket untouched (still PAYMENT_PENDING, capacity still reserved)';
    ELSE
        RAISE EXCEPTION '[FAIL][2] status=% tickets_sold=% (expected PAYMENT_PENDING, 1)', v_status, v_sold;
    END IF;
END $$;

-- =====================================================================
-- [3] t3: already-ISSUED (with old created_at) → untouched
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.ticket WHERE id = current_setting('s009.t3')::uuid;
    IF v_status = 'ISSUED' THEN
        RAISE NOTICE '[PASS][3] already-ISSUED ticket (old created_at) untouched by sweep';
    ELSE
        RAISE EXCEPTION '[FAIL][3] status=% (expected ISSUED — sweep must only touch PAYMENT_PENDING)', v_status;
    END IF;
END $$;

-- =====================================================================
-- [4] t4: already-FAILED (with old created_at) → untouched
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT status INTO v_status FROM public.ticket WHERE id = current_setting('s009.t4')::uuid;
    IF v_status = 'FAILED' THEN
        RAISE NOTICE '[PASS][4] already-FAILED ticket (old created_at) untouched by sweep';
    ELSE
        RAISE EXCEPTION '[FAIL][4] status=% (expected FAILED — sweep must only touch PAYMENT_PENDING)', v_status;
    END IF;
END $$;

-- =====================================================================
-- [5] PaymentIntentExpired persisted for t1, correct payload
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_events INT; v_agg_type TEXT; v_tier_id UUID; v_ttl INT;
BEGIN
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE event_type = 'PaymentIntentExpired'
          AND aggregate_id = current_setting('s009.t1')::uuid;
    SELECT aggregate_type, (payload->>'tier_id')::uuid, (payload->>'ttl_minutes')::int
      INTO v_agg_type, v_tier_id, v_ttl
      FROM public.domain_events
        WHERE event_type = 'PaymentIntentExpired'
          AND aggregate_id = current_setting('s009.t1')::uuid;
    IF v_events = 1 AND v_agg_type = 'Ticket'
       AND v_tier_id = '55555555-0009-0000-0000-000000000001'::uuid
       AND v_ttl = 30 THEN
        RAISE NOTICE '[PASS][5] PaymentIntentExpired persisted for t1 (aggregate_type=Ticket, tier_id correct, ttl_minutes=30)';
    ELSE
        RAISE EXCEPTION '[FAIL][5] events=% aggregate_type=% tier_id=% ttl=%', v_events, v_agg_type, v_tier_id, v_ttl;
    END IF;
END $$;

-- =====================================================================
-- [6] No PaymentIntentExpired for the untouched tickets (t2, t3, t4)
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_events INT;
BEGIN
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE event_type = 'PaymentIntentExpired'
          AND aggregate_id::text IN (
              current_setting('s009.t2'), current_setting('s009.t3'), current_setting('s009.t4')
          );
    IF v_events = 0 THEN
        RAISE NOTICE '[PASS][6] no PaymentIntentExpired emitted for t2/t3/t4 (untouched tickets)';
    ELSE
        RAISE EXCEPTION '[FAIL][6] % unexpected PaymentIntentExpired event(s) for untouched tickets', v_events;
    END IF;
END $$;

-- =====================================================================
-- [7] RACE outcome: t5 ends ISSUED (payment won), capacity stays reserved,
--     no expiry event — even though t5's created_at was past the TTL.
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_status TEXT; v_sold INT; v_events INT;
BEGIN
    SELECT status INTO v_status FROM public.ticket WHERE id = current_setting('s009.t5')::uuid;
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '55555555-0009-0000-0000-000000000005'::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE event_type = 'PaymentIntentExpired' AND aggregate_id = current_setting('s009.t5')::uuid;
    IF v_status = 'ISSUED' AND v_sold = 1 AND v_events = 0 THEN
        RAISE NOTICE '[PASS][7] RACE: payment-confirmed-first ticket ends ISSUED, never EXPIRED — capacity stays reserved (not released), no expiry event, despite being past TTL';
    ELSE
        RAISE EXCEPTION '[FAIL][7] status=% tickets_sold=% expiry_events=% (expected ISSUED, 1, 0)', v_status, v_sold, v_events;
    END IF;
END $$;

-- =====================================================================
-- [8] Grant check: anon and authenticated have NO EXECUTE
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_anon BOOLEAN; v_auth BOOLEAN;
BEGIN
    SELECT has_function_privilege('anon',
        'public.expire_pending_tickets(int)', 'EXECUTE') INTO v_anon;
    SELECT has_function_privilege('authenticated',
        'public.expire_pending_tickets(int)', 'EXECUTE') INTO v_auth;
    IF v_anon = false AND v_auth = false THEN
        RAISE NOTICE '[PASS][8] anon EXECUTE=false, authenticated EXECUTE=false (sweep is not a caller-facing surface)';
    ELSE
        RAISE EXCEPTION '[FAIL][8] anon=% authenticated=% (expected both false)', v_anon, v_auth;
    END IF;
END $$;

-- =====================================================================
-- [9] pg_cron job registered: name, schedule, command, active
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_schedule TEXT; v_command TEXT; v_active BOOLEAN; v_rows INT;
BEGIN
    SELECT count(*), max(schedule), max(command), bool_and(active)
      INTO v_rows, v_schedule, v_command, v_active
      FROM cron.job WHERE jobname = 'expire-pending-tickets';
    -- S029 (ruling ①): the canonical cron command now passes the 90-minute TTL
    -- override (R009-F2 — webhook retry tail). Was expire_pending_tickets() (30).
    IF v_rows = 1 AND v_schedule = '*/5 * * * *'
       AND v_command = 'SELECT public.expire_pending_tickets(90);'
       AND v_active THEN
        RAISE NOTICE '[PASS][9] pg_cron job "expire-pending-tickets" registered: schedule=%, command carries 90-min TTL (S029), active=true', v_schedule;
    ELSE
        RAISE EXCEPTION '[FAIL][9] rows=% schedule=% command=% active=%', v_rows, v_schedule, v_command, v_active;
    END IF;
END $$;

-- =====================================================================
-- [10] Full-chain non-regression: create_tier → publish_gathering →
--      go_live → initiate_ticket_purchase → confirm_ticket_payment →
--      create_scanner_session → check_in_ticket (MVP Proofs 1+2+3).
-- =====================================================================
RESET ROLE;
DO $$
BEGIN
    INSERT INTO public.gathering
        (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
    VALUES
        ('44444444-0009-0000-0000-000000000002'::uuid,
         '33333333-3333-3333-3333-333333330009'::uuid, '11111111-1111-1111-1111-111111110009',
         'E2E Proof S009', now() + interval '4 hours', now() + interval '4 hours' + interval '4 hours', 'DRAFT', false, 'physical', ARRAY['concert']);
    RAISE NOTICE '[SETUP][10] fresh DRAFT gathering for e2e proof';
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0009';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tier UUID;
BEGIN
    v_tier := public.create_tier('44444444-0009-0000-0000-000000000002'::uuid, 'Standard', 20000, 10, gen_random_uuid());
    PERFORM set_config('s009.e2e_tier', v_tier::text, true);
    PERFORM public.publish_gathering('44444444-0009-0000-0000-000000000002'::uuid);
    PERFORM public.go_live('44444444-0009-0000-0000-000000000002'::uuid);
    RAISE NOTICE '[PASS][10a] create_tier + publish_gathering + go_live succeeded (MVP Proof 1)';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][10a] raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- S010 patch: use the dedicated e2e buyer (cccccccc...0009), not the original
-- Buyer (bbbbbbbb...0009) — the latter already spent its 5-call/10-minute
-- rate-limit budget in this suite's own [1]-[7] setup (t1-t5), so a 6th call
-- from that same Person here would be correctly rejected by S010's velocity
-- check, not a real regression.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0009';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref
      FROM public.initiate_ticket_purchase(
          '44444444-0009-0000-0000-000000000002'::uuid,
          current_setting('s009.e2e_tier')::uuid
      );
    PERFORM set_config('s009.e2e_ticket', v_tid::text, true);
    PERFORM set_config('s009.e2e_txref', v_txref, true);
    RAISE NOTICE '[PASS][10b] initiate_ticket_purchase succeeded (MVP Proof 3 step 1)';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][10b] raised % (%)', SQLSTATE, SQLERRM;
END $$;

RESET ROLE;
DO $$
DECLARE v_status TEXT; v_qr UUID;
BEGIN
    SELECT status INTO v_status FROM public.confirm_ticket_payment(
        current_setting('s009.e2e_txref'), 'flw-s009-e2e', 'successful', 20000, 'UGX'
    );
    SELECT qr_token INTO v_qr FROM public.ticket WHERE id = current_setting('s009.e2e_ticket')::uuid;
    IF v_status = 'ISSUED' AND v_qr IS NOT NULL THEN
        PERFORM set_config('s009.e2e_qr', v_qr::text, true);
        RAISE NOTICE '[PASS][10c] confirm_ticket_payment → ISSUED (MVP Proof 3 step 2)';
    ELSE
        RAISE EXCEPTION '[FAIL][10c] status=% qr=%', v_status, v_qr;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0009';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_scanner_session('44444444-0009-0000-0000-000000000002'::uuid, '135791');
    RAISE NOTICE '[PASS][10d] create_scanner_session succeeded';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][10d] raised % (%)', SQLSTATE, SQLERRM;
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT ticket_id INTO v_tid
      FROM public.check_in_ticket(current_setting('s009.e2e_qr')::uuid, '135791');
    IF v_tid IS NOT NULL THEN
        RAISE NOTICE '[PASS][10e] check_in_ticket succeeded — full loop OK (MVP Proofs 1+2+3 non-regression)';
    ELSE
        RAISE EXCEPTION '[FAIL][10e] check_in_ticket returned NULL';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][10e] raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data. The pg_cron job registration
-- itself ([9]) was NOT rolled back — it was applied by the migration outside
-- this suite's transaction, as expected (pg_cron job rows are not part of
-- the schema-under-test's application data).
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S009 suite complete (transaction rolled back; no test data persisted) ---'
