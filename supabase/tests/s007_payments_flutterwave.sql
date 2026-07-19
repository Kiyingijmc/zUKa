-- =====================================================================
-- S007 (payments-flutterwave) — Payments integration verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260630180000_gathering_tier.sql
--   20260630180001_fn_initiate_ticket_purchase.sql
--   20260630180002_fn_confirm_ticket_payment.sql
--   20260630180003_fn_deprecate_issue_ticket.sql
--
-- IMPORTANT — what this suite does NOT cover:
--   The flutterwave-webhook and initiate-flutterwave-payment Edge Functions
--   (signature validation, Flutterwave HTTP calls) run in Deno, not Postgres.
--   Their pure logic (signature compare, payload parsing) is covered by
--   supabase/functions/flutterwave-webhook/verify.test.ts. No live Flutterwave
--   sandbox credentials were available in this build environment — the actual
--   webhook payload shape is UNVERIFIED against a real event (see index.ts
--   header, S007 session record watch-outs). This suite proves the SQL side
--   of the contract: given verified inputs (as the webhook function would
--   pass after its own checks), does the ticket state machine behave correctly.
--
-- Assertions:
--   [1]  initiate_ticket_purchase signature has no price parameter (structural)
--   [2]  initiate_ticket_purchase creates PAYMENT_PENDING with tier's server price
--   [3]  initiate_ticket_purchase emits PaymentIntentCreated
--   [4]  initiate_ticket_purchase reserves a gathering_tier.tickets_sold slot
--   [5]  initiate_ticket_purchase on a sold-out tier → check_violation
--   [6]  initiate_ticket_purchase on an inactive tier → check_violation
--   [7]  initiate_ticket_purchase requires authentication (anon → insufficient_privilege)
--   [8]  confirm_ticket_payment(successful) → ISSUED; PaymentIntentVerified + TicketPurchased
--   [9]  confirm_ticket_payment double-call (same tx_ref) → idempotent no-op
--   [10] confirm_ticket_payment(failed) → FAILED; slot released; PaymentIntentFailed
--   [11] confirm_ticket_payment amount/currency mismatch → data_exception; no state change
--   [12] confirm_ticket_payment not callable by authenticated (insufficient_privilege)
--   [13] confirm_ticket_payment not callable by anon (insufficient_privilege)
--   [14] confirm_ticket_payment IS callable by service_role (grant check)
--   [15] issue_ticket direct call blocked for authenticated (deprecated path closed)
--   [16] issue_ticket bypass works for service_role with p_bypass_payment=true
--   [17] gathering_tier: anon sees active tier of discoverable gathering
--   [18] gathering_tier: anon does NOT see inactive tier or non-discoverable gathering's tier
--   [19] gathering_tier: organiser sees own inactive tier
--   [20] gathering_tier: no client role can INSERT (default-deny)
--   [21] discovery_feed() non-regression (MVP Proof 2)
--   [22] Full chain non-regression: go_live → initiate_ticket_purchase →
--        confirm_ticket_payment → check_in_ticket (MVP Proofs 1+2+3)
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
--
-- CLEANUP POSTURE: entire suite runs inside ONE ROLLBACK transaction.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- FIXED UUIDs (suffix ...0007 to avoid confusion with other sessions' fixtures)
--   auth_a / person_a:  organiser
--   auth_b / person_b:  buyer
--   venue
--   gathering_live:     LIVE, organiser=A, discoverable=true
--   gathering_hidden:   LIVE, organiser=A, discoverable=false
--   tier_active:        gathering_live, active, capacity=2, price=15000
--   tier_inactive:      gathering_live, is_active=false, price=15000
--   tier_soldout:       gathering_live, active, capacity=0, price=15000
--   tier_hidden:        gathering_hidden, active, price=15000
-- =========================================================================

INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0007'),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0007');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111110007',
     'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0007', 'Organiser S007', '+256700000101', true),
    ('22222222-2222-2222-2222-222222220007',
     'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0007', 'Buyer S007', '+256700000102', true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('33333333-3333-3333-3333-333333330007', 'Venue S007', 'venue-s007', true);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('44444444-4444-4444-4444-444444440007',
     '33333333-3333-3333-3333-333333330007', '11111111-1111-1111-1111-111111110007',
     'Live Discoverable S007', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours', 'LIVE', true, 'physical', ARRAY['concert']),
    ('55555555-5555-5555-5555-555555550007',
     '33333333-3333-3333-3333-333333330007', '11111111-1111-1111-1111-111111110007',
     'Live Hidden S007', now() + interval '2 hours', now() + interval '2 hours' + interval '4 hours', 'LIVE', false, 'physical', ARRAY['concert']);

INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, tickets_sold, is_active)
VALUES
    ('66666666-6666-6666-6666-666666660007', '44444444-4444-4444-4444-444444440007', 'Standard', 15000, 2, 0, true),
    ('77777777-7777-7777-7777-777777770007', '44444444-4444-4444-4444-444444440007', 'Retired', 15000, 5, 0, false),
    ('88888888-8888-8888-8888-888888880007', '44444444-4444-4444-4444-444444440007', 'SoldOut',  15000, 0, 0, true),
    ('99999999-9999-9999-9999-999999990007', '55555555-5555-5555-5555-555555550007', 'Hidden',   15000, 5, 0, true);

DO $$
DECLARE v_persons INT; v_gatherings INT; v_tiers INT;
BEGIN
    SELECT count(*) INTO v_persons FROM public.person
        WHERE id IN ('11111111-1111-1111-1111-111111110007','22222222-2222-2222-2222-222222220007');
    SELECT count(*) INTO v_gatherings FROM public.gathering
        WHERE id IN ('44444444-4444-4444-4444-444444440007','55555555-5555-5555-5555-555555550007');
    SELECT count(*) INTO v_tiers FROM public.gathering_tier
        WHERE gathering_id IN ('44444444-4444-4444-4444-444444440007','55555555-5555-5555-5555-555555550007');
    IF v_persons = 2 AND v_gatherings = 2 AND v_tiers = 4 THEN
        RAISE NOTICE '[SETUP] OK — 2 persons, 2 gatherings, 4 tiers';
    ELSE
        RAISE EXCEPTION '[SETUP][FAIL] persons=% gatherings=% tiers=%', v_persons, v_gatherings, v_tiers;
    END IF;
END $$;

-- =====================================================================
-- [1] initiate_ticket_purchase signature has no price parameter (structural)
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_args TEXT;
BEGIN
    SELECT pg_get_function_arguments(oid) INTO v_args
      FROM pg_proc WHERE proname = 'initiate_ticket_purchase';
    IF v_args ILIKE '%price%' THEN
        RAISE EXCEPTION '[FAIL][1] initiate_ticket_purchase signature contains a price parameter: %', v_args;
    ELSE
        RAISE NOTICE '[PASS][1] initiate_ticket_purchase has no caller-supplied price parameter (args: %)', v_args;
    END IF;
END $$;

-- =====================================================================
-- [2]-[4] initiate_ticket_purchase happy path: PAYMENT_PENDING, server price,
--         PaymentIntentCreated, tickets_sold reserved
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0007';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_ref TEXT; v_amt BIGINT; v_txref TEXT;
BEGIN
    SELECT ticket_id, ticket_ref, amount_ugx, tx_ref
      INTO v_tid, v_ref, v_amt, v_txref
      FROM public.initiate_ticket_purchase(
          '44444444-4444-4444-4444-444444440007',
          '66666666-6666-6666-6666-666666660007'
      );
    IF v_tid IS NOT NULL AND v_amt = 15000 AND v_txref IS NOT NULL THEN
        RAISE NOTICE '[PASS][2] initiate_ticket_purchase → ticket=% amount=% (server-derived) tx_ref=%', v_tid, v_amt, v_txref;
        PERFORM set_config('s007_test.ticket_a', v_tid::text, true);
        PERFORM set_config('s007_test.txref_a', v_txref, true);
    ELSE
        RAISE EXCEPTION '[FAIL][2] unexpected result ticket=% amount=% tx_ref=%', v_tid, v_amt, v_txref;
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE v_status TEXT; v_events INT; v_sold INT;
BEGIN
    SELECT status INTO v_status FROM public.ticket
        WHERE id = current_setting('s007_test.ticket_a')::uuid;
    SELECT count(*) INTO v_events FROM public.domain_events
        WHERE event_type = 'PaymentIntentCreated'
          AND aggregate_id = current_setting('s007_test.ticket_a')::uuid;
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
        WHERE id = '66666666-6666-6666-6666-666666660007';
    IF v_status = 'PAYMENT_PENDING' AND v_events = 1 AND v_sold = 1 THEN
        RAISE NOTICE '[PASS][3-4] status=PAYMENT_PENDING; PaymentIntentCreated=1; tier tickets_sold=1 (reserved)';
    ELSE
        RAISE EXCEPTION '[FAIL][3-4] status=% events=% tickets_sold=%', v_status, v_events, v_sold;
    END IF;
END $$;

-- =====================================================================
-- [5] initiate_ticket_purchase on sold-out tier (capacity=0) → check_violation
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0007';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.initiate_ticket_purchase(
        '44444444-4444-4444-4444-444444440007',
        '88888888-8888-8888-8888-888888880007'
    );
    RAISE EXCEPTION '[FAIL][5] sold-out tier purchase SUCCEEDED (should raise ZK410)';
EXCEPTION
    WHEN SQLSTATE 'ZK410' THEN
        RAISE NOTICE '[PASS][5] sold-out tier raised ZK410 as expected (S029 sold-out code, was check_violation)';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCEEDED exception above is raise_exception (P0001), not
    -- ZK410, so it too propagates and aborts the suite.
END $$;

-- =====================================================================
-- [6] initiate_ticket_purchase on inactive tier → check_violation
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0007';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.initiate_ticket_purchase(
        '44444444-4444-4444-4444-444444440007',
        '77777777-7777-7777-7777-777777770007'
    );
    RAISE EXCEPTION '[FAIL][6] inactive tier purchase SUCCEEDED (should raise check_violation)';
EXCEPTION
    WHEN check_violation THEN
        RAISE NOTICE '[PASS][6] inactive tier raised check_violation as expected';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCEEDED exception above is raise_exception (P0001), not
    -- check_violation, so it too propagates and aborts the suite.
END $$;

-- =====================================================================
-- [7] initiate_ticket_purchase requires authentication
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.initiate_ticket_purchase(
        '44444444-4444-4444-4444-444444440007',
        '66666666-6666-6666-6666-666666660007'
    );
    RAISE EXCEPTION '[FAIL][7] anon initiate_ticket_purchase SUCCEEDED (should be denied)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][7] anon denied on initiate_ticket_purchase (insufficient_privilege)';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCEEDED exception above is raise_exception (P0001), not
    -- insufficient_privilege, so it too propagates and aborts the suite.
END $$;

-- =====================================================================
-- [8] confirm_ticket_payment(successful) → ISSUED; events appended
--     Run as postgres (superuser stand-in for the webhook's service_role call).
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_tid UUID; v_status TEXT; v_already BOOLEAN;
BEGIN
    SELECT ticket_id, status, already_processed
      INTO v_tid, v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s007_test.txref_a'), 'flw-test-1', 'successful', 15000, 'UGX'
      );
    IF v_status = 'ISSUED' AND v_already = false THEN
        RAISE NOTICE '[PASS][8] confirm_ticket_payment(successful) → ISSUED';
    ELSE
        RAISE EXCEPTION '[FAIL][8] status=% already_processed=%', v_status, v_already;
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE v_verified INT; v_purchased INT;
BEGIN
    SELECT count(*) INTO v_verified FROM public.domain_events
        WHERE event_type = 'PaymentIntentVerified'
          AND aggregate_id = current_setting('s007_test.ticket_a')::uuid;
    SELECT count(*) INTO v_purchased FROM public.domain_events
        WHERE event_type = 'TicketPurchased'
          AND aggregate_id = current_setting('s007_test.ticket_a')::uuid;
    IF v_verified = 1 AND v_purchased = 1 THEN
        RAISE NOTICE '[PASS][8b] PaymentIntentVerified=1; TicketPurchased=1';
    ELSE
        RAISE EXCEPTION '[FAIL][8b] PaymentIntentVerified=% TicketPurchased=%', v_verified, v_purchased;
    END IF;
END $$;

-- =====================================================================
-- [9] confirm_ticket_payment double-call (same tx_ref) → idempotent no-op
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_verified_count INT;
BEGIN
    SELECT status, already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s007_test.txref_a'), 'flw-test-1', 'successful', 15000, 'UGX'
      );
    SELECT count(*) INTO v_verified_count FROM public.domain_events
        WHERE event_type = 'PaymentIntentVerified'
          AND aggregate_id = current_setting('s007_test.ticket_a')::uuid;
    IF v_status = 'ISSUED' AND v_already = true AND v_verified_count = 1 THEN
        RAISE NOTICE '[PASS][9] double webhook delivery is a no-op (already_processed=true; no duplicate event)';
    ELSE
        RAISE EXCEPTION '[FAIL][9] status=% already_processed=% verified_event_count=% (expected 1, no duplicate)',
            v_status, v_already, v_verified_count;
    END IF;
END $$;

-- =====================================================================
-- [10] confirm_ticket_payment(failed) on a fresh ticket → FAILED; slot released
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0007';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref
      FROM public.initiate_ticket_purchase(
          '44444444-4444-4444-4444-444444440007',
          '66666666-6666-6666-6666-666666660007'
      );
    PERFORM set_config('s007_test.ticket_b', v_tid::text, true);
    PERFORM set_config('s007_test.txref_b', v_txref, true);
    RAISE NOTICE '[SETUP][10] second PAYMENT_PENDING ticket created for failure test: %', v_tid;
END $$;

RESET ROLE;
DO $$
DECLARE v_sold_before INT; v_sold_after INT; v_status TEXT; v_failed_events INT;
BEGIN
    SELECT tickets_sold INTO v_sold_before FROM public.gathering_tier
        WHERE id = '66666666-6666-6666-6666-666666660007';

    PERFORM public.confirm_ticket_payment(
        current_setting('s007_test.txref_b'), 'flw-test-2', 'failed', 15000, 'UGX'
    );

    SELECT status INTO v_status FROM public.ticket
        WHERE id = current_setting('s007_test.ticket_b')::uuid;
    SELECT tickets_sold INTO v_sold_after FROM public.gathering_tier
        WHERE id = '66666666-6666-6666-6666-666666660007';
    SELECT count(*) INTO v_failed_events FROM public.domain_events
        WHERE event_type = 'PaymentIntentFailed'
          AND aggregate_id = current_setting('s007_test.ticket_b')::uuid;

    IF v_status = 'FAILED' AND v_sold_after = v_sold_before - 1 AND v_failed_events = 1 THEN
        RAISE NOTICE '[PASS][10] failed payment → FAILED; slot released (sold %→%); PaymentIntentFailed=1',
            v_sold_before, v_sold_after;
    ELSE
        RAISE EXCEPTION '[FAIL][10] status=% sold_before=% sold_after=% failed_events=%',
            v_status, v_sold_before, v_sold_after, v_failed_events;
    END IF;
END $$;

-- =====================================================================
-- [11] confirm_ticket_payment amount/currency mismatch → data_exception
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0007';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref
      FROM public.initiate_ticket_purchase(
          '44444444-4444-4444-4444-444444440007',
          '66666666-6666-6666-6666-666666660007'
      );
    PERFORM set_config('s007_test.ticket_c', v_tid::text, true);
    PERFORM set_config('s007_test.txref_c', v_txref, true);
END $$;

-- zuka-security/zuka-reviewer finding (S007, HIGH — fixed): this branch used
-- to RAISE EXCEPTION, which rolled back the PaymentIntentFailed event it had
-- just inserted in the same transaction — the audit trail silently lost the
-- one event a mismatch most needs. Fixed: no exception; the RPC returns
-- status='MISMATCH' and the event now actually commits. This assertion checks
-- both the non-exception contract AND that the event persists — the original
-- version of this test only checked the exception and the ticket status,
-- which is exactly how the rollback bug shipped unnoticed.
RESET ROLE;
DO $$
DECLARE v_status TEXT; v_ticket_status TEXT; v_failed_events INT;
BEGIN
    SELECT status INTO v_status FROM public.confirm_ticket_payment(
        current_setting('s007_test.txref_c'), 'flw-test-3', 'successful', 999, 'UGX'  -- wrong amount
    );
    SELECT status INTO v_ticket_status FROM public.ticket
        WHERE id = current_setting('s007_test.ticket_c')::uuid;
    SELECT count(*) INTO v_failed_events FROM public.domain_events
        WHERE event_type = 'PaymentIntentFailed'
          AND aggregate_id = current_setting('s007_test.ticket_c')::uuid
          AND payload->>'reason' = 'amount_or_currency_mismatch';

    IF v_status = 'MISMATCH' AND v_ticket_status = 'PAYMENT_PENDING' AND v_failed_events = 1 THEN
        RAISE NOTICE '[PASS][11] amount mismatch → MISMATCH (no exception); ticket remains PAYMENT_PENDING (no false ISSUE); PaymentIntentFailed=1 COMMITTED (not rolled back)';
    ELSE
        RAISE EXCEPTION '[FAIL][11] rpc_status=% ticket_status=% failed_events=% (expected MISMATCH, PAYMENT_PENDING, 1)',
            v_status, v_ticket_status, v_failed_events;
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][11] raised % (%) — expected no exception (returns MISMATCH instead)', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- [12]-[13] confirm_ticket_payment grant checks — not callable by client roles
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0007';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.confirm_ticket_payment('anything', 'flw-x', 'successful', 15000, 'UGX');
    RAISE EXCEPTION '[FAIL][12] authenticated called confirm_ticket_payment SUCCESSFULLY (must be webhook-only)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][12] authenticated denied on confirm_ticket_payment';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCESSFULLY exception above is raise_exception (P0001), not
    -- insufficient_privilege, so it too propagates and aborts the suite.
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
BEGIN
    PERFORM public.confirm_ticket_payment('anything', 'flw-x', 'successful', 15000, 'UGX');
    RAISE EXCEPTION '[FAIL][13] anon called confirm_ticket_payment SUCCESSFULLY (must be webhook-only)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][13] anon denied on confirm_ticket_payment';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCESSFULLY exception above is raise_exception (P0001), not
    -- insufficient_privilege, so it too propagates and aborts the suite.
END $$;

-- =====================================================================
-- [14] confirm_ticket_payment IS callable by service_role (grant check)
-- =====================================================================
RESET ROLE;
DO $$
DECLARE v_has_priv BOOLEAN;
BEGIN
    SELECT has_function_privilege('service_role',
        'public.confirm_ticket_payment(text,text,text,bigint,text)', 'EXECUTE')
      INTO v_has_priv;
    IF v_has_priv THEN
        RAISE NOTICE '[PASS][14] service_role retains EXECUTE on confirm_ticket_payment';
    ELSE
        RAISE EXCEPTION '[FAIL][14] service_role does NOT have EXECUTE on confirm_ticket_payment — webhook will be unable to call it';
    END IF;
END $$;

-- =====================================================================
-- [15] issue_ticket direct call blocked for authenticated
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0007';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.issue_ticket(
        '44444444-4444-4444-4444-444444440007', 'standard', 15000, 'purchase'
    );
    RAISE EXCEPTION '[FAIL][15] authenticated issue_ticket SUCCEEDED (deprecated path not closed)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][15] authenticated denied on issue_ticket (deprecated path closed)';
    WHEN undefined_function THEN
        RAISE NOTICE '[PASS][15] authenticated call used dropped 4-arg signature (undefined_function) — old direct path gone';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCEEDED exception above is raise_exception (P0001), not
    -- insufficient_privilege/undefined_function, so it too propagates and aborts the suite.
END $$;

-- =====================================================================
-- [16] issue_ticket bypass works for service_role with p_bypass_payment=true
--      NOTE: SET LOCAL ROLE alone does not simulate a real service_role call —
--      the migration's guard reads request.jwt.claim.role (the GUC PostgREST
--      actually sets from the JWT for a real service_role request, same
--      pattern auth.uid() relies on via request.jwt.claim.sub elsewhere in
--      this codebase). Both must be set to accurately simulate PostgREST's
--      behavior — a raw `SET LOCAL ROLE service_role` with no claim GUC is
--      not what a real service_role-authenticated PostgREST call looks like.
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.role" TO 'service_role';
SET LOCAL ROLE service_role;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT ticket_id INTO v_tid
      FROM public.issue_ticket(
          '44444444-4444-4444-4444-444444440007', 'comp', 0, 'comp_issue', true
      );
    IF v_tid IS NOT NULL THEN
        RAISE NOTICE '[PASS][16] service_role bypass issuance succeeded → %', v_tid;
    ELSE
        RAISE EXCEPTION '[FAIL][16] service_role bypass returned NULL';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][16] service_role bypass raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- [17]-[18] gathering_tier RLS: anon visibility
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_active INT; v_inactive INT; v_hidden INT;
BEGIN
    SELECT count(*) INTO v_active FROM public.gathering_tier
        WHERE id = '66666666-6666-6666-6666-666666660007';
    SELECT count(*) INTO v_inactive FROM public.gathering_tier
        WHERE id = '77777777-7777-7777-7777-777777770007';
    SELECT count(*) INTO v_hidden FROM public.gathering_tier
        WHERE id = '99999999-9999-9999-9999-999999990007';
    IF v_active = 1 AND v_inactive = 0 AND v_hidden = 0 THEN
        RAISE NOTICE '[PASS][17-18] anon sees active/discoverable tier only (active=1, inactive=0, hidden-gathering=0)';
    ELSE
        RAISE EXCEPTION '[FAIL][17-18] active=% inactive=% hidden=% (expected 1,0,0)', v_active, v_inactive, v_hidden;
    END IF;
END $$;

-- =====================================================================
-- [19] gathering_tier: organiser sees own inactive tier
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0007';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_inactive INT;
BEGIN
    SELECT count(*) INTO v_inactive FROM public.gathering_tier
        WHERE id = '77777777-7777-7777-7777-777777770007';
    IF v_inactive = 1 THEN
        RAISE NOTICE '[PASS][19] organiser sees own inactive tier';
    ELSE
        RAISE EXCEPTION '[FAIL][19] organiser saw % rows for own inactive tier (expected 1)', v_inactive;
    END IF;
END $$;

-- =====================================================================
-- [20] gathering_tier: no client role can INSERT
-- =====================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0007';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    INSERT INTO public.gathering_tier (gathering_id, tier_name, price_ugx)
    VALUES ('44444444-4444-4444-4444-444444440007', 'Rogue', 1000);
    RAISE EXCEPTION '[FAIL][20] authenticated INSERT on gathering_tier SUCCEEDED (must be admin-only)';
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE '[PASS][20] authenticated denied INSERT on gathering_tier (default-deny)';
    -- any OTHER error propagates → hard-fail (wrong rejection mechanism is a regression);
    -- the deliberate [FAIL] SUCCEEDED exception above is raise_exception (P0001), not
    -- insufficient_privilege, so it too propagates and aborts the suite.
END $$;

-- =====================================================================
-- [21] discovery_feed() non-regression (MVP Proof 2)
-- =====================================================================
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_count INT;
BEGIN
    SELECT count(*) INTO v_count FROM public.discovery_feed();
    IF v_count >= 1 THEN
        RAISE NOTICE '[PASS][21] discovery_feed() returns % row(s) for anon (MVP Proof 2 ✓)', v_count;
    ELSE
        RAISE EXCEPTION '[FAIL][21] discovery_feed() returned % rows (expected >= 1)', v_count;
    END IF;
END $$;

-- =====================================================================
-- [22] Full chain non-regression: go_live → initiate_ticket_purchase →
--      confirm_ticket_payment → check_in_ticket (MVP Proofs 1+2+3)
-- =====================================================================
RESET ROLE;
DO $$
BEGIN
    INSERT INTO public.gathering
        (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
         gathering_medium, gathering_types)
    VALUES
        ('aaaa0007-0000-0000-0000-000000000000',
         '33333333-3333-3333-3333-333333330007', '11111111-1111-1111-1111-111111110007',
         'S007 E2E Proof', now() + interval '4 hours', now() + interval '4 hours' + interval '4 hours', 'DRAFT', false, 'physical', ARRAY['concert']);
    INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
    VALUES ('bbbb0007-0000-0000-0000-000000000000',
            'aaaa0007-0000-0000-0000-000000000000', 'Standard', 20000, 10, true);
    RAISE NOTICE '[SETUP][22] fresh DRAFT gathering + tier for e2e proof';
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0007';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.publish_gathering('aaaa0007-0000-0000-0000-000000000000');
    PERFORM public.go_live('aaaa0007-0000-0000-0000-000000000000');
    RAISE NOTICE '[PASS][22a] publish_gathering + go_live succeeded (MVP Proof 1)';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][22a] raised % (%)', SQLSTATE, SQLERRM;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0007';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref
      FROM public.initiate_ticket_purchase(
          'aaaa0007-0000-0000-0000-000000000000',
          'bbbb0007-0000-0000-0000-000000000000'
      );
    PERFORM set_config('s007_test.e2e_ticket', v_tid::text, true);
    PERFORM set_config('s007_test.e2e_txref', v_txref, true);
    RAISE NOTICE '[PASS][22b] initiate_ticket_purchase succeeded (MVP Proof 3 step 1)';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][22b] raised % (%)', SQLSTATE, SQLERRM;
END $$;

RESET ROLE;
DO $$
DECLARE v_status TEXT; v_qr UUID;
BEGIN
    SELECT status INTO v_status FROM public.confirm_ticket_payment(
        current_setting('s007_test.e2e_txref'), 'flw-e2e', 'successful', 20000, 'UGX'
    );
    SELECT qr_token INTO v_qr FROM public.ticket
        WHERE id = current_setting('s007_test.e2e_ticket')::uuid;
    IF v_status = 'ISSUED' AND v_qr IS NOT NULL THEN
        PERFORM set_config('s007_test.e2e_qr', v_qr::text, true);
        RAISE NOTICE '[PASS][22c] confirm_ticket_payment → ISSUED (MVP Proof 3 step 2)';
    ELSE
        RAISE EXCEPTION '[FAIL][22c] status=% qr=%', v_status, v_qr;
    END IF;
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0007';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.create_scanner_session('aaaa0007-0000-0000-0000-000000000000', '778899');
    RAISE NOTICE '[PASS][22d] create_scanner_session succeeded';
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][22d] raised % (%)', SQLSTATE, SQLERRM;
END $$;

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SET LOCAL ROLE anon;
DO $$
DECLARE v_qr UUID; v_tid UUID;
BEGIN
    v_qr := current_setting('s007_test.e2e_qr')::uuid;
    SELECT ticket_id INTO v_tid FROM public.check_in_ticket(v_qr, '778899');
    IF v_tid IS NOT NULL THEN
        RAISE NOTICE '[PASS][22e] check_in_ticket succeeded — full loop ✓';
        RAISE NOTICE '[PASS][22] MVP Proofs 1+2+3 non-regression through the REAL payment flow: all pass';
    ELSE
        RAISE EXCEPTION '[FAIL][22e] check_in_ticket returned NULL';
    END IF;
EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '[FAIL][22e] raised % (%)', SQLSTATE, SQLERRM;
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes all test data.
-- =====================================================================
RESET ROLE;
ROLLBACK;

\echo '--- S007 suite complete (transaction rolled back; no test data persisted) ---'
