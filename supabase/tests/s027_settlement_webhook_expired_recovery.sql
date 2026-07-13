-- =====================================================================
-- s027 — S030 (settlement-webhook-expired-recovery) suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260713100000_ticket_status_refund_queued.sql
--   20260713100001_fn_confirm_ticket_payment_expired_recovery.sql
--   20260713100002_fn_settle_commission_debt_psp_assert.sql
--   20260713100003_fn_mark_ticket_refund_executed.sql
--   20260713100004_fn_my_tickets_refund_queued_visible.sql
--   20260713100005_revoke_retrofit_pre_discipline_tables.sql
--
-- Posture: demo-skeptic; every assertion RAISE EXCEPTIONs on failure (trap 5 —
-- no NOTICE-only sinks). States and capacity are read back from the rows,
-- never inferred from the absence of an exception. Effective ACLs asserted
-- via has_function_privilege / has_table_privilege (trap 1), never REVOKE text.
--
-- Assertions:
--   [1]  EXPIRED + successful, tier has room → resurrected to ISSUED;
--        exactly ONE capacity slot re-taken; issued_at set;
--        PaymentIntentVerified + TicketPurchased + TicketResurrected all
--        persisted (undercount guard: TicketPurchased fires on resurrection)
--   [2]  EXPIRED + successful, tier now FULL → REFUND_QUEUED (never a silent
--        drop); capacity untouched; PaidTicketRefundQueued payload is
--        human-executable (flw_transaction_id, amount_ugx, currency,
--        queued_at, reason='tier_full_at_recovery')
--   [3]  EXPIRED + failed → idempotent no-op; status stays EXPIRED; NO
--        capacity decrement (no double-release); NO new events
--   [4]  HIGH-1 replay guard: an EXPIRED ticket that was ALREADY PAID once
--        (PaymentIntentVerified exists — the future gift-expiry shape) is
--        REFUSED resurrection, fail-loud
--   [5]  MISMATCH on recovery: wrong amount → 'MISMATCH' return, ticket stays
--        EXPIRED, no transition, PaymentIntentFailed persisted (flag event
--        commits — trap 3 posture held)
--   [6]  A1: NULL-tier EXPIRED ticket (no capacity constraint) → resurrected
--        to ISSUED with no tier touched
--   [7]  MED-2 tier-gone: tier row deleted between sweep and recovery →
--        REFUND_QUEUED with reason='tier_missing_at_recovery', never silent
--   [8]  A2: replay against REFUND_QUEUED → no-op (both 'successful' and
--        'failed'), no new events
--   [9]  Dequeue: mark_ticket_refund_executed REFUND_QUEUED → REFUNDED +
--        TicketRefundExecuted(refund_ref); capacity untouched; idempotent
--        replay; refuses wrong-status / empty ref / unknown ticket
--   [10] A2: replay against REFUNDED → no-op
--   [11] A2c: replay against CHECKED_IN → no-op (door-sale duplicate
--        delivery), no new events
--   [12] my_tickets: REFUND_QUEUED visible to its OWNER with that status;
--        invisible to another authenticated Person (both directions)
--   [13] R018-F1 settle_commission_debt:
--        a. 1-arg no-proof signature is a dead hard-fail stub
--        b. UNDER-PAYMENT REJECTED — debt stays, no settlement row (the S018
--           function would have cleared this: the teeth of R018-F1)
--        c. empty payment_ref / non-positive amount rejected
--        d. exact payment → cleared; settlement row carries payment_ref;
--           VendorCompanyUnlocked emitted (trigger unchanged)
--        e. same-ref same-company replay → idempotent no-op; EXACTLY ONE
--           settlement row exists
--        f. same-ref DIFFERENT-company → fail-loud integrity signal; victim
--           company's debt untouched
--        g. over-payment → settles exactly the outstanding (excess is
--           PSP-side reconciliation, founder-ruled)
--        h. already-cleared company + fresh ref → no-op, no row
--   [14] Effective ACLs: confirm/settle(1-arg)/settle(3-arg)/
--        mark_ticket_refund_executed all NO-EXECUTE for anon+authenticated,
--        EXECUTE for service_role (where granted); my_tickets authenticated-
--        only; the six retrofit tables have NO TRUNCATE/TRIGGER/REFERENCES
--        for anon or authenticated (ruling ④)
--   [15] Non-regression: the plain PAYMENT_PENDING purchase→confirm→ISSUED
--        path still works end-to-end
--
-- auth.uid() on this stack = current_setting('request.jwt.claim.sub', true)::uuid
--
-- CLEANUP POSTURE: entire suite runs inside ONE ROLLBACK transaction.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- FIXED UUIDs (suffix ...0027)
-- =========================================================================

INSERT INTO auth.users (id) VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0027'),  -- organiser
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0027'),  -- buyer1
    ('cccccccc-cccc-cccc-cccc-cccccccc0027'),  -- buyer2
    ('dddddddd-dddd-dddd-dddd-dddddddd0027');  -- buyer3

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('11111111-1111-1111-1111-111111110027',
     'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaa0027', 'Organiser S027', '+256700002701', true),
    ('22222222-2222-2222-2222-222222220027',
     'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0027', 'Buyer1 S027', '+256700002702', true),
    ('77777777-7777-7777-7777-777777770027',
     'cccccccc-cccc-cccc-cccc-cccccccc0027', 'Buyer2 S027', '+256700002703', true),
    ('88888888-8888-8888-8888-888888880027',
     'dddddddd-dddd-dddd-dddd-dddddddd0027', 'Buyer3 S027', '+256700002704', true);

INSERT INTO public.venue (id, name, slug, is_active, geo)
VALUES
    ('33333333-3333-3333-3333-333333330027'::uuid, 'Venue KLA S027', 'venue-kla-s027', true,
     ST_SetSRID(ST_MakePoint(32.5825, 0.3476), 4326)::geography);

INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_type)
VALUES
    ('44444444-0027-0000-0000-000000000001'::uuid,
     '33333333-3333-3333-3333-333333330027'::uuid, '11111111-1111-1111-1111-111111110027',
     'Recovery Test S027', now() + interval '2 hours', now() + interval '6 hours', 'LIVE', true, 'physical', 'concert');

INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
VALUES
    ('55555555-0027-0000-0000-000000000001'::uuid, '44444444-0027-0000-0000-000000000001'::uuid, 'Room',      5000, 10, true), -- [1]
    ('55555555-0027-0000-0000-000000000002'::uuid, '44444444-0027-0000-0000-000000000001'::uuid, 'Full',      5000,  1, true), -- [2]
    ('55555555-0027-0000-0000-000000000003'::uuid, '44444444-0027-0000-0000-000000000001'::uuid, 'FailedNoop',5000, 10, true), -- [3]
    ('55555555-0027-0000-0000-000000000004'::uuid, '44444444-0027-0000-0000-000000000001'::uuid, 'OncePaid',  5000, 10, true), -- [4]
    ('55555555-0027-0000-0000-000000000005'::uuid, '44444444-0027-0000-0000-000000000001'::uuid, 'Mismatch',  5000, 10, true), -- [5]
    ('55555555-0027-0000-0000-000000000006'::uuid, '44444444-0027-0000-0000-000000000001'::uuid, 'TierGone',  5000, 10, true), -- [7]
    ('55555555-0027-0000-0000-000000000007'::uuid, '44444444-0027-0000-0000-000000000001'::uuid, 'NonReg',    5000, 10, true); -- [15]

-- Vendor fixtures for [13] — accrual inserts flip fee_cleared false via the
-- S018 derivation trigger (asserted in setup).
INSERT INTO public.vendor_company (id, name, owner_person_id)
VALUES
    ('66666666-0027-0000-0000-000000000001'::uuid, 'Vendor A S027', '11111111-1111-1111-1111-111111110027'),
    ('66666666-0027-0000-0000-000000000002'::uuid, 'Vendor B S027', '11111111-1111-1111-1111-111111110027');

INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx, source_gathering_id)
VALUES
    ('66666666-0027-0000-0000-000000000001'::uuid, 'accrual', 60000, NULL),
    ('66666666-0027-0000-0000-000000000001'::uuid, 'accrual', 40000, NULL),  -- v1 outstanding = 100000
    ('66666666-0027-0000-0000-000000000002'::uuid, 'accrual',  5000, NULL);  -- v2 outstanding = 5000

DO $$
DECLARE v_c1 BOOLEAN; v_c2 BOOLEAN;
BEGIN
    SELECT vc.fee_cleared INTO v_c1 FROM public.vendor_company vc
     WHERE vc.id = '66666666-0027-0000-0000-000000000001';
    SELECT vc.fee_cleared INTO v_c2 FROM public.vendor_company vc
     WHERE vc.id = '66666666-0027-0000-0000-000000000002';
    IF v_c1 OR v_c2 THEN
        RAISE EXCEPTION '[FAIL][SETUP] accruals did not lock the vendor companies (v1=%, v2=%)', v_c1, v_c2;
    END IF;
    RAISE NOTICE '[SETUP] vendor companies locked by accruals (v1 outstanding=100000, v2=5000)';
END $$;

-- =========================================================================
-- Buyer initiates (≤3 per Person — S010 budget is 5/10min). tx_refs stashed
-- in tx-local GUCs.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0027';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0027-0000-0000-000000000001'::uuid, '55555555-0027-0000-0000-000000000001'::uuid);
    PERFORM set_config('s027.tA', v_tid::text, true);
    PERFORM set_config('s027.tA_txref', v_txref, true);

    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0027-0000-0000-000000000001'::uuid, '55555555-0027-0000-0000-000000000002'::uuid);
    PERFORM set_config('s027.tB', v_tid::text, true);
    PERFORM set_config('s027.tB_txref', v_txref, true);

    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0027-0000-0000-000000000001'::uuid, '55555555-0027-0000-0000-000000000003'::uuid);
    PERFORM set_config('s027.tC', v_tid::text, true);
    PERFORM set_config('s027.tC_txref', v_txref, true);
END $$;

RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0027';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0027-0000-0000-000000000001'::uuid, '55555555-0027-0000-0000-000000000004'::uuid);
    PERFORM set_config('s027.tD', v_tid::text, true);
    PERFORM set_config('s027.tD_txref', v_txref, true);

    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0027-0000-0000-000000000001'::uuid, '55555555-0027-0000-0000-000000000005'::uuid);
    PERFORM set_config('s027.tE', v_tid::text, true);
    PERFORM set_config('s027.tE_txref', v_txref, true);

    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0027-0000-0000-000000000001'::uuid, '55555555-0027-0000-0000-000000000006'::uuid);
    PERFORM set_config('s027.tG', v_tid::text, true);
    PERFORM set_config('s027.tG_txref', v_txref, true);
END $$;

-- =========================================================================
-- [4] fixture: tD is confirmed PAID (PaymentIntentVerified persists), then
-- manipulated to EXPIRED — the future gift-expiry shape (paid once, expired
-- later, original tx_ref still in attributes).
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT cp.status INTO v_status
      FROM public.confirm_ticket_payment(
          current_setting('s027.tD_txref'), 'flw-s027-d', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][SETUP-4] tD confirm expected ISSUED, got %', v_status;
    END IF;
END $$;
UPDATE public.ticket SET status = 'EXPIRED'
 WHERE id = current_setting('s027.tD')::uuid;

-- Backdate the still-PENDING fixtures past the 90-min TTL and run the REAL
-- sweep (recovery must invert what the sweep actually does, so the sweep
-- creates the EXPIRED states — no hand-forged expiry).
UPDATE public.ticket SET created_at = now() - interval '3 hours'
 WHERE id IN (current_setting('s027.tA')::uuid, current_setting('s027.tB')::uuid,
              current_setting('s027.tC')::uuid, current_setting('s027.tE')::uuid,
              current_setting('s027.tG')::uuid);

SELECT public.expire_pending_tickets(90);

DO $$
DECLARE v_bad INT; v_sold INT;
BEGIN
    SELECT count(*) INTO v_bad FROM public.ticket t
     WHERE t.id IN (current_setting('s027.tA')::uuid, current_setting('s027.tB')::uuid,
                    current_setting('s027.tC')::uuid, current_setting('s027.tE')::uuid,
                    current_setting('s027.tG')::uuid)
       AND t.status <> 'EXPIRED';
    IF v_bad <> 0 THEN
        RAISE EXCEPTION '[FAIL][SETUP-SWEEP] % fixture tickets not EXPIRED after sweep', v_bad;
    END IF;
    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0027-0000-0000-000000000001';
    IF v_sold <> 0 THEN
        RAISE EXCEPTION '[FAIL][SETUP-SWEEP] tier Room tickets_sold=% after sweep (expect 0)', v_sold;
    END IF;
    RAISE NOTICE '[SETUP] sweep produced the 5 EXPIRED fixtures; capacity released';
END $$;

-- Fill tier 'Full' (cap 1) with buyer2 AFTER the sweep released tB's slot —
-- the recovery for tB must then find the tier genuinely full.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0027';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_txref TEXT;
BEGIN
    SELECT tx_ref INTO v_txref FROM public.initiate_ticket_purchase(
        '44444444-0027-0000-0000-000000000001'::uuid, '55555555-0027-0000-0000-000000000002'::uuid);
    PERFORM set_config('s027.tB2_txref', v_txref, true);
END $$;
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT cp.status INTO v_status FROM public.confirm_ticket_payment(
        current_setting('s027.tB2_txref'), 'flw-s027-b2', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][SETUP-2] tier-fill confirm expected ISSUED, got %', v_status;
    END IF;
END $$;

-- Tier-gone fixture: delete the TierGone row AFTER its ticket expired.
DELETE FROM public.gathering_tier WHERE id = '55555555-0027-0000-0000-000000000006';

-- [6] fixture: NULL-tier EXPIRED ticket with a tx_ref (no tier_id attribute —
-- the A1 shape; direct-seeded, no rate-limit spend).
INSERT INTO public.ticket (id, gathering_id, owner_id, original_purchaser_id,
                           ticket_type, status, provenance_origin, price_ugx, attributes)
VALUES ('99999999-0027-0000-0000-000000000001'::uuid,
        '44444444-0027-0000-0000-000000000001'::uuid,
        '22222222-2222-2222-2222-222222220027', '22222222-2222-2222-2222-222222220027',
        'standard', 'EXPIRED', 'purchase', 5000,
        jsonb_build_object('tx_ref', 'ZKA-S027NULLTIER'));

-- =========================================================================
-- [1] EXPIRED + successful with room → resurrect
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_row RECORD; v_sold INT;
        v_piv INT; v_tp INT; v_tr INT; v_qr_before UUID;
BEGIN
    SELECT t.qr_token INTO v_qr_before FROM public.ticket t
     WHERE t.id = current_setting('s027.tA')::uuid;

    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s027.tA_txref'), 'flw-s027-a', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'ISSUED' OR v_already THEN
        RAISE EXCEPTION '[FAIL][1] expected (ISSUED,false), got (%,%)', v_status, v_already;
    END IF;

    SELECT t.status, t.issued_at, t.qr_token INTO v_row FROM public.ticket t
     WHERE t.id = current_setting('s027.tA')::uuid;
    IF v_row.status <> 'ISSUED' OR v_row.issued_at IS NULL THEN
        RAISE EXCEPTION '[FAIL][1] ticket row status=% issued_at=%', v_row.status, v_row.issued_at;
    END IF;
    -- S012/C2 regression guard (this exact line caught the first cut of the
    -- S030 migration dropping the rotation): resurrection IS an ISSUED
    -- transition — the qr_token must rotate, killing any pre-expiry capture.
    IF v_row.qr_token IS NULL OR v_row.qr_token = v_qr_before THEN
        RAISE EXCEPTION '[FAIL][1] qr_token not rotated on resurrection (before=%, after=%)', v_qr_before, v_row.qr_token;
    END IF;

    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0027-0000-0000-000000000001';
    IF v_sold <> 1 THEN
        RAISE EXCEPTION '[FAIL][1] capacity not conserved: tickets_sold=% (expect exactly 1 slot re-taken)', v_sold;
    END IF;

    SELECT count(*) FILTER (WHERE de.event_type = 'PaymentIntentVerified'),
           count(*) FILTER (WHERE de.event_type = 'TicketPurchased'),
           count(*) FILTER (WHERE de.event_type = 'TicketResurrected')
      INTO v_piv, v_tp, v_tr
      FROM public.domain_events de
     WHERE de.aggregate_type = 'Ticket'
       AND de.aggregate_id = current_setting('s027.tA')::uuid;
    IF v_piv <> 1 OR v_tp <> 1 OR v_tr <> 1 THEN
        RAISE EXCEPTION '[FAIL][1] event grammar wrong: PIV=% TP=% TR=% (expect 1/1/1 — TicketPurchased must fire on resurrection, undercount guard)', v_piv, v_tp, v_tr;
    END IF;

    RAISE NOTICE '[PASS][1] EXPIRED+successful with room → ISSUED; exactly one slot re-taken; PIV+TicketPurchased+TicketResurrected persisted';
END $$;

-- =========================================================================
-- [2] EXPIRED + successful, tier FULL → REFUND_QUEUED (never silent)
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_sold INT; v_payload JSONB;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s027.tB_txref'), 'flw-s027-b', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'REFUND_QUEUED' OR v_already THEN
        RAISE EXCEPTION '[FAIL][2] expected (REFUND_QUEUED,false), got (%,%)', v_status, v_already;
    END IF;

    SELECT t.status INTO v_status FROM public.ticket t
     WHERE t.id = current_setting('s027.tB')::uuid;
    IF v_status <> 'REFUND_QUEUED' THEN
        RAISE EXCEPTION '[FAIL][2] ticket row status=% (expect REFUND_QUEUED)', v_status;
    END IF;

    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0027-0000-0000-000000000002';
    IF v_sold <> 1 THEN
        RAISE EXCEPTION '[FAIL][2] full tier capacity disturbed: tickets_sold=% (expect 1, held by the live buyer)', v_sold;
    END IF;

    SELECT de.payload INTO v_payload FROM public.domain_events de
     WHERE de.aggregate_type = 'Ticket'
       AND de.aggregate_id = current_setting('s027.tB')::uuid
       AND de.event_type = 'PaidTicketRefundQueued';
    IF v_payload IS NULL THEN
        RAISE EXCEPTION '[FAIL][2] PaidTicketRefundQueued not persisted';
    END IF;
    IF v_payload->>'reason' <> 'tier_full_at_recovery'
       OR v_payload->>'flw_transaction_id' <> 'flw-s027-b'
       OR (v_payload->>'amount_ugx')::bigint <> 5000
       OR v_payload->>'currency' <> 'UGX'
       OR v_payload->>'queued_at' IS NULL
       OR v_payload->>'tx_ref' IS NULL THEN
        RAISE EXCEPTION '[FAIL][2] flag payload not human-executable: %', v_payload;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.domain_events de
                    WHERE de.aggregate_id = current_setting('s027.tB')::uuid
                      AND de.event_type = 'PaymentIntentVerified') THEN
        RAISE EXCEPTION '[FAIL][2] PaymentIntentVerified (payment-layer truth) missing on the full path';
    END IF;

    RAISE NOTICE '[PASS][2] tier-full recovery → REFUND_QUEUED; capacity untouched; human-executable flag payload persisted';
END $$;

-- =========================================================================
-- [3] EXPIRED + failed → idempotent no-op, no double-release, no events
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_sold INT; v_events_before BIGINT; v_events_after BIGINT;
BEGIN
    SELECT count(*) INTO v_events_before FROM public.domain_events;

    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s027.tC_txref'), 'flw-s027-c', 'failed', 5000, 'UGX') cp;
    IF v_status <> 'EXPIRED' OR NOT v_already THEN
        RAISE EXCEPTION '[FAIL][3] expected (EXPIRED,true), got (%,%)', v_status, v_already;
    END IF;

    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0027-0000-0000-000000000003';
    IF v_sold <> 0 THEN
        RAISE EXCEPTION '[FAIL][3] tickets_sold=% — the failed no-op must NOT decrement again (double-release)', v_sold;
    END IF;

    SELECT count(*) INTO v_events_after FROM public.domain_events;
    IF v_events_after <> v_events_before THEN
        RAISE EXCEPTION '[FAIL][3] event storm: % new events on a no-op', v_events_after - v_events_before;
    END IF;

    RAISE NOTICE '[PASS][3] EXPIRED+failed → terminal no-op; capacity untouched; zero new events';
END $$;

-- =========================================================================
-- [4] HIGH-1: already-paid EXPIRED ticket refused resurrection
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_sold INT;
BEGIN
    BEGIN
        PERFORM 1 FROM public.confirm_ticket_payment(
            current_setting('s027.tD_txref'), 'flw-s027-d-replay', 'successful', 5000, 'UGX');
        RAISE EXCEPTION '[FAIL][4] resurrection of an already-paid EXPIRED ticket was NOT refused';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%already paid once%' THEN
            RAISE EXCEPTION '[FAIL][4] wrong refusal: %', SQLERRM;
        END IF;
    END;

    SELECT t.status INTO v_status FROM public.ticket t
     WHERE t.id = current_setting('s027.tD')::uuid;
    IF v_status <> 'EXPIRED' THEN
        RAISE EXCEPTION '[FAIL][4] refused ticket transitioned to % anyway', v_status;
    END IF;

    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0027-0000-0000-000000000004';
    IF v_sold <> 1 THEN
        RAISE EXCEPTION '[FAIL][4] capacity moved on a refused resurrection: tickets_sold=%', v_sold;
    END IF;

    RAISE NOTICE '[PASS][4] replay guard: PaymentIntentVerified-bearing EXPIRED ticket refused, fail-loud, no state/capacity movement';
END $$;

-- =========================================================================
-- [5] MISMATCH on recovery: flag, don't transition
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_row TEXT; v_sold INT; v_payload JSONB;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s027.tE_txref'), 'flw-s027-e', 'successful', 999, 'UGX') cp;
    IF v_status <> 'MISMATCH' OR v_already THEN
        RAISE EXCEPTION '[FAIL][5] expected (MISMATCH,false), got (%,%)', v_status, v_already;
    END IF;

    SELECT t.status INTO v_row FROM public.ticket t
     WHERE t.id = current_setting('s027.tE')::uuid;
    IF v_row <> 'EXPIRED' THEN
        RAISE EXCEPTION '[FAIL][5] mismatched recovery transitioned the ticket to %', v_row;
    END IF;

    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0027-0000-0000-000000000005';
    IF v_sold <> 0 THEN
        RAISE EXCEPTION '[FAIL][5] capacity moved on a mismatch: tickets_sold=%', v_sold;
    END IF;

    SELECT de.payload INTO v_payload FROM public.domain_events de
     WHERE de.aggregate_id = current_setting('s027.tE')::uuid
       AND de.event_type = 'PaymentIntentFailed'
       AND de.payload->>'reason' = 'amount_or_currency_mismatch';
    IF v_payload IS NULL OR v_payload->>'ticket_status_at_delivery' <> 'EXPIRED' THEN
        RAISE EXCEPTION '[FAIL][5] mismatch flag event missing/incomplete: %', v_payload;
    END IF;

    RAISE NOTICE '[PASS][5] recovery mismatch → flagged (event committed), no transition, no capacity movement';
END $$;

-- =========================================================================
-- [6] A1: NULL-tier EXPIRED ticket → resurrected, no tier involved
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_payload JSONB;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          'ZKA-S027NULLTIER', 'flw-s027-n', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'ISSUED' OR v_already THEN
        RAISE EXCEPTION '[FAIL][6] NULL-tier recovery expected (ISSUED,false), got (%,%)', v_status, v_already;
    END IF;

    SELECT de.payload INTO v_payload FROM public.domain_events de
     WHERE de.aggregate_id = '99999999-0027-0000-0000-000000000001'::uuid
       AND de.event_type = 'TicketResurrected';
    IF v_payload IS NULL OR (v_payload ? 'tier_id') IS FALSE OR v_payload->>'tier_id' IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][6] TicketResurrected missing or tier_id not null: %', v_payload;
    END IF;

    RAISE NOTICE '[PASS][6] A1: NULL-tier (unlimited capacity) ticket resurrected straight to ISSUED, no tier touched';
END $$;

-- =========================================================================
-- [7] MED-2: tier row GONE → REFUND_QUEUED with the distinct reason
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_payload JSONB;
BEGIN
    SELECT cp.status INTO v_status
      FROM public.confirm_ticket_payment(
          current_setting('s027.tG_txref'), 'flw-s027-g', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'REFUND_QUEUED' THEN
        RAISE EXCEPTION '[FAIL][7] tier-gone recovery expected REFUND_QUEUED, got %', v_status;
    END IF;

    SELECT de.payload INTO v_payload FROM public.domain_events de
     WHERE de.aggregate_id = current_setting('s027.tG')::uuid
       AND de.event_type = 'PaidTicketRefundQueued';
    IF v_payload IS NULL OR v_payload->>'reason' <> 'tier_missing_at_recovery' THEN
        RAISE EXCEPTION '[FAIL][7] tier-gone flag payload wrong: %', v_payload;
    END IF;

    RAISE NOTICE '[PASS][7] tier-gone → REFUND_QUEUED (reason=tier_missing_at_recovery), never silent';
END $$;

-- =========================================================================
-- [8] A2: replays against REFUND_QUEUED are no-ops (successful AND failed)
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_before BIGINT; v_after BIGINT;
BEGIN
    SELECT count(*) INTO v_before FROM public.domain_events;

    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s027.tB_txref'), 'flw-s027-b-r1', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'REFUND_QUEUED' OR NOT v_already THEN
        RAISE EXCEPTION '[FAIL][8] successful replay expected (REFUND_QUEUED,true), got (%,%)', v_status, v_already;
    END IF;

    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s027.tB_txref'), 'flw-s027-b-r2', 'failed', 5000, 'UGX') cp;
    IF v_status <> 'REFUND_QUEUED' OR NOT v_already THEN
        RAISE EXCEPTION '[FAIL][8] failed replay expected (REFUND_QUEUED,true), got (%,%)', v_status, v_already;
    END IF;

    SELECT count(*) INTO v_after FROM public.domain_events;
    IF v_after <> v_before THEN
        RAISE EXCEPTION '[FAIL][8] replay against REFUND_QUEUED emitted % events', v_after - v_before;
    END IF;

    RAISE NOTICE '[PASS][8] A2: replays against REFUND_QUEUED are event-free no-ops';
END $$;

-- =========================================================================
-- [9] Dequeue: mark_ticket_refund_executed
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_sold INT; v_payload JSONB;
        v_before BIGINT; v_after BIGINT;
BEGIN
    -- guards first: empty ref, unknown ticket, wrong status
    BEGIN
        PERFORM 1 FROM public.mark_ticket_refund_executed(
            current_setting('s027.tB')::uuid, '  ');
        RAISE EXCEPTION '[FAIL][9] empty refund_ref accepted';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        PERFORM 1 FROM public.mark_ticket_refund_executed(
            '00000000-0000-0000-0000-000000000027'::uuid, 'FLWRF-X');
        RAISE EXCEPTION '[FAIL][9] unknown ticket accepted';
    EXCEPTION WHEN no_data_found THEN NULL;
    END;

    BEGIN
        PERFORM 1 FROM public.mark_ticket_refund_executed(
            current_setting('s027.tA')::uuid, 'FLWRF-X');
        RAISE EXCEPTION '[FAIL][9] non-REFUND_QUEUED ticket accepted (refund obligation invented)';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    -- happy path
    SELECT m.status, m.already_refunded INTO v_status, v_already
      FROM public.mark_ticket_refund_executed(
          current_setting('s027.tB')::uuid, 'FLWRF-S027-1') m;
    IF v_status <> 'REFUNDED' OR v_already THEN
        RAISE EXCEPTION '[FAIL][9] expected (REFUNDED,false), got (%,%)', v_status, v_already;
    END IF;

    SELECT de.payload INTO v_payload FROM public.domain_events de
     WHERE de.aggregate_id = current_setting('s027.tB')::uuid
       AND de.event_type = 'TicketRefundExecuted';
    IF v_payload IS NULL OR v_payload->>'refund_ref' <> 'FLWRF-S027-1'
       OR v_payload->>'executed_at' IS NULL THEN
        RAISE EXCEPTION '[FAIL][9] TicketRefundExecuted missing/incomplete: %', v_payload;
    END IF;

    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0027-0000-0000-000000000002';
    IF v_sold <> 1 THEN
        RAISE EXCEPTION '[FAIL][9] REFUNDED transition moved capacity: tickets_sold=% (double-release hazard)', v_sold;
    END IF;

    -- idempotent replay: no second event
    SELECT count(*) INTO v_before FROM public.domain_events;
    SELECT m.status, m.already_refunded INTO v_status, v_already
      FROM public.mark_ticket_refund_executed(
          current_setting('s027.tB')::uuid, 'FLWRF-S027-1') m;
    IF v_status <> 'REFUNDED' OR NOT v_already THEN
        RAISE EXCEPTION '[FAIL][9] replay expected (REFUNDED,true), got (%,%)', v_status, v_already;
    END IF;
    SELECT count(*) INTO v_after FROM public.domain_events;
    IF v_after <> v_before THEN
        RAISE EXCEPTION '[FAIL][9] refund replay emitted % events', v_after - v_before;
    END IF;

    RAISE NOTICE '[PASS][9] dequeue: REFUND_QUEUED→REFUNDED + evidence event; capacity untouched; idempotent; guards fail-loud';
END $$;

-- =========================================================================
-- [10] A2: replay against REFUNDED → no-op
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_already BOOLEAN;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s027.tB_txref'), 'flw-s027-b-r3', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'REFUNDED' OR NOT v_already THEN
        RAISE EXCEPTION '[FAIL][10] expected (REFUNDED,true), got (%,%)', v_status, v_already;
    END IF;
    RAISE NOTICE '[PASS][10] A2: replay against REFUNDED → no-op (no false 5xx)';
END $$;

-- =========================================================================
-- [11] A2c: replay against CHECKED_IN → no-op (door-sale duplicate delivery)
-- =========================================================================
UPDATE public.ticket SET status = 'CHECKED_IN', redeemed_at = now()
 WHERE id = current_setting('s027.tA')::uuid;
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_before BIGINT; v_after BIGINT;
BEGIN
    SELECT count(*) INTO v_before FROM public.domain_events;
    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s027.tA_txref'), 'flw-s027-a-r1', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'CHECKED_IN' OR NOT v_already THEN
        RAISE EXCEPTION '[FAIL][11] expected (CHECKED_IN,true), got (%,%)', v_status, v_already;
    END IF;
    SELECT count(*) INTO v_after FROM public.domain_events;
    IF v_after <> v_before THEN
        RAISE EXCEPTION '[FAIL][11] CHECKED_IN replay emitted % events', v_after - v_before;
    END IF;
    RAISE NOTICE '[PASS][11] A2c: duplicate delivery for a CHECKED_IN ticket → no-op, no alert, no events';
END $$;

-- =========================================================================
-- [12] my_tickets: REFUND_QUEUED owner-visible, non-owner-invisible
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'dddddddd-dddd-dddd-dddd-dddddddd0027';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT mt.status INTO v_status FROM public.my_tickets() mt
     WHERE mt.ticket_id = current_setting('s027.tG')::uuid;
    IF v_status IS DISTINCT FROM 'REFUND_QUEUED' THEN
        RAISE EXCEPTION '[FAIL][12] owner cannot see their REFUND_QUEUED ticket (got %) — "I paid and it vanished"', v_status;
    END IF;
    RAISE NOTICE '[PASS][12a] owner sees their REFUND_QUEUED ticket in my_tickets';
END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbb0027';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM public.my_tickets() mt
                WHERE mt.ticket_id = current_setting('s027.tG')::uuid) THEN
        RAISE EXCEPTION '[FAIL][12] another Person can see someone else''s REFUND_QUEUED ticket';
    END IF;
    RAISE NOTICE '[PASS][12b] REFUND_QUEUED invisible to a non-owner';
END $$;
RESET ROLE;

-- =========================================================================
-- [13] R018-F1: settle_commission_debt proof assert
-- =========================================================================
DO $$
DECLARE v_cleared BOOLEAN; v_amount BIGINT; v_already BOOLEAN;
        v_rows INT; v_fc BOOLEAN;
BEGIN
    -- a. the no-proof 1-arg signature is dead
    BEGIN
        PERFORM 1 FROM public.settle_commission_debt(
            '66666666-0027-0000-0000-000000000001'::uuid);
        RAISE EXCEPTION '[FAIL][13a] deprecated 1-arg settle still settles (no-proof path alive)';
    EXCEPTION WHEN feature_not_supported THEN NULL;
    END;

    -- b. UNDER-PAYMENT REJECTED (the S018 function would have cleared this)
    BEGIN
        PERFORM 1 FROM public.settle_commission_debt(
            '66666666-0027-0000-0000-000000000001'::uuid, 'FLW-S027-A', 50000);
        RAISE EXCEPTION '[FAIL][13b] under-payment (50000 < 100000) CLEARED THE DEBT';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%below the outstanding balance%' THEN
            RAISE EXCEPTION '[FAIL][13b] wrong rejection: %', SQLERRM;
        END IF;
    END;
    SELECT vc.fee_cleared INTO v_fc FROM public.vendor_company vc
     WHERE vc.id = '66666666-0027-0000-0000-000000000001';
    SELECT count(*) INTO v_rows FROM public.commission_debt_ledger cdl
     WHERE cdl.vendor_company_id = '66666666-0027-0000-0000-000000000001'
       AND cdl.entry_type = 'settlement';
    IF v_fc OR v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][13b] under-payment left residue: fee_cleared=% settlement_rows=%', v_fc, v_rows;
    END IF;

    -- c. degenerate args
    BEGIN
        PERFORM 1 FROM public.settle_commission_debt(
            '66666666-0027-0000-0000-000000000001'::uuid, '   ', 100000);
        RAISE EXCEPTION '[FAIL][13c] empty payment_ref accepted';
    EXCEPTION WHEN check_violation THEN NULL;
    END;
    BEGIN
        PERFORM 1 FROM public.settle_commission_debt(
            '66666666-0027-0000-0000-000000000001'::uuid, 'FLW-S027-Z', 0);
        RAISE EXCEPTION '[FAIL][13c] non-positive amount accepted';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    -- d. exact payment clears, ref recorded, unlock event fires
    SELECT s.fee_cleared, s.settled_amount_ugx, s.already_cleared
      INTO v_cleared, v_amount, v_already
      FROM public.settle_commission_debt(
          '66666666-0027-0000-0000-000000000001'::uuid, 'FLW-S027-A', 100000) s;
    IF NOT v_cleared OR v_amount <> 100000 OR v_already THEN
        RAISE EXCEPTION '[FAIL][13d] exact settle wrong: cleared=% amount=% already=%', v_cleared, v_amount, v_already;
    END IF;
    SELECT count(*) INTO v_rows FROM public.commission_debt_ledger cdl
     WHERE cdl.vendor_company_id = '66666666-0027-0000-0000-000000000001'
       AND cdl.entry_type = 'settlement' AND cdl.payment_ref = 'FLW-S027-A';
    IF v_rows <> 1 THEN
        RAISE EXCEPTION '[FAIL][13d] settlement row with payment_ref: % (expect 1)', v_rows;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.domain_events de
                    WHERE de.aggregate_type = 'VendorCompany'
                      AND de.aggregate_id = '66666666-0027-0000-0000-000000000001'
                      AND de.event_type = 'VendorCompanyUnlocked') THEN
        RAISE EXCEPTION '[FAIL][13d] VendorCompanyUnlocked not emitted (trigger regressed)';
    END IF;

    -- e. same-ref same-company replay → no-op, still exactly one row
    SELECT s.already_cleared INTO v_already
      FROM public.settle_commission_debt(
          '66666666-0027-0000-0000-000000000001'::uuid, 'FLW-S027-A', 100000) s;
    SELECT count(*) INTO v_rows FROM public.commission_debt_ledger cdl
     WHERE cdl.payment_ref = 'FLW-S027-A';
    IF NOT v_already OR v_rows <> 1 THEN
        RAISE EXCEPTION '[FAIL][13e] replay not idempotent: already=% rows=%', v_already, v_rows;
    END IF;

    -- f. same ref, DIFFERENT company → fail-loud; victim debt untouched
    BEGIN
        PERFORM 1 FROM public.settle_commission_debt(
            '66666666-0027-0000-0000-000000000002'::uuid, 'FLW-S027-A', 999999);
        RAISE EXCEPTION '[FAIL][13f] one PSP ref cleared a SECOND company''s debt';
    EXCEPTION WHEN check_violation THEN
        IF SQLERRM NOT LIKE '%different vendor company%' THEN
            RAISE EXCEPTION '[FAIL][13f] wrong rejection: %', SQLERRM;
        END IF;
    END;
    SELECT vc.fee_cleared INTO v_fc FROM public.vendor_company vc
     WHERE vc.id = '66666666-0027-0000-0000-000000000002';
    IF v_fc THEN
        RAISE EXCEPTION '[FAIL][13f] cross-company ref reuse cleared the victim company';
    END IF;

    -- g. over-payment → settles exactly the outstanding
    SELECT s.settled_amount_ugx, s.fee_cleared INTO v_amount, v_cleared
      FROM public.settle_commission_debt(
          '66666666-0027-0000-0000-000000000002'::uuid, 'FLW-S027-B', 999999) s;
    IF v_amount <> 5000 OR NOT v_cleared THEN
        RAISE EXCEPTION '[FAIL][13g] over-payment settle wrong: settled=% cleared=%', v_amount, v_cleared;
    END IF;

    -- h. already-cleared + fresh ref → no-op, no row
    SELECT s.already_cleared INTO v_already
      FROM public.settle_commission_debt(
          '66666666-0027-0000-0000-000000000001'::uuid, 'FLW-S027-C', 1) s;
    SELECT count(*) INTO v_rows FROM public.commission_debt_ledger cdl
     WHERE cdl.payment_ref = 'FLW-S027-C';
    IF NOT v_already OR v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][13h] cleared-company settle left residue: already=% rows=%', v_already, v_rows;
    END IF;

    RAISE NOTICE '[PASS][13] R018-F1: no-proof path dead; under-payment cannot clear debt; ref recorded+unique; replay idempotent; cross-company fail-loud; over-payment bounded';
END $$;

-- =========================================================================
-- [14] Effective ACLs (trap 1 — catalogue truth, never migration text)
-- =========================================================================
DO $$
DECLARE r RECORD; v_bad INT := 0;
BEGIN
    -- privileged functions: NO client-role EXECUTE, service_role EXECUTE
    IF has_function_privilege('anon', 'public.confirm_ticket_payment(TEXT,TEXT,TEXT,BIGINT,TEXT)', 'EXECUTE')
       OR has_function_privilege('authenticated', 'public.confirm_ticket_payment(TEXT,TEXT,TEXT,BIGINT,TEXT)', 'EXECUTE')
       OR NOT has_function_privilege('service_role', 'public.confirm_ticket_payment(TEXT,TEXT,TEXT,BIGINT,TEXT)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][14] confirm_ticket_payment ACL wrong';
    END IF;
    IF has_function_privilege('anon', 'public.settle_commission_debt(UUID)', 'EXECUTE')
       OR has_function_privilege('authenticated', 'public.settle_commission_debt(UUID)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][14] deprecated settle(UUID) ACL wrong';
    END IF;
    IF has_function_privilege('anon', 'public.settle_commission_debt(UUID,TEXT,BIGINT)', 'EXECUTE')
       OR has_function_privilege('authenticated', 'public.settle_commission_debt(UUID,TEXT,BIGINT)', 'EXECUTE')
       OR NOT has_function_privilege('service_role', 'public.settle_commission_debt(UUID,TEXT,BIGINT)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][14] settle(UUID,TEXT,BIGINT) ACL wrong (fresh auto-grant surface — trap 1)';
    END IF;
    IF has_function_privilege('anon', 'public.mark_ticket_refund_executed(UUID,TEXT)', 'EXECUTE')
       OR has_function_privilege('authenticated', 'public.mark_ticket_refund_executed(UUID,TEXT)', 'EXECUTE')
       OR NOT has_function_privilege('service_role', 'public.mark_ticket_refund_executed(UUID,TEXT)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][14] mark_ticket_refund_executed ACL wrong';
    END IF;
    IF has_function_privilege('anon', 'public.my_tickets()', 'EXECUTE')
       OR NOT has_function_privilege('authenticated', 'public.my_tickets()', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][14] my_tickets ACL wrong';
    END IF;

    -- ruling ④: the six retrofit tables — no RLS-immune privileges remain
    FOR r IN
        SELECT t.tbl, rr.role_name, p.priv
          FROM (VALUES ('vendor_company'), ('vendor_team'), ('vendor_team_member'),
                       ('commission_debt_ledger'), ('gathering'), ('gathering_tier')) AS t(tbl)
         CROSS JOIN (VALUES ('anon'), ('authenticated')) AS rr(role_name)
         CROSS JOIN (VALUES ('TRUNCATE'), ('TRIGGER'), ('REFERENCES')) AS p(priv)
    LOOP
        IF has_table_privilege(r.role_name, 'public.' || r.tbl, r.priv) THEN
            RAISE WARNING '[FAIL][14] % still holds % on %', r.role_name, r.priv, r.tbl;
            v_bad := v_bad + 1;
        END IF;
    END LOOP;
    IF v_bad > 0 THEN
        RAISE EXCEPTION '[FAIL][14] retrofit incomplete: % residual RLS-immune grants', v_bad;
    END IF;

    RAISE NOTICE '[PASS][14] effective ACLs: money RPCs service_role-only; my_tickets authenticated-only; 36 retrofit privilege checks all clean';
END $$;

-- =========================================================================
-- [15] Non-regression: plain PAYMENT_PENDING purchase → confirm → ISSUED
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'cccccccc-cccc-cccc-cccc-cccccccc0027';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_txref TEXT;
BEGIN
    SELECT tx_ref INTO v_txref FROM public.initiate_ticket_purchase(
        '44444444-0027-0000-0000-000000000001'::uuid, '55555555-0027-0000-0000-000000000007'::uuid);
    PERFORM set_config('s027.tH_txref', v_txref, true);
END $$;
RESET ROLE;
DO $$
DECLARE v_status TEXT; v_already BOOLEAN;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s027.tH_txref'), 'flw-s027-h', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'ISSUED' OR v_already THEN
        RAISE EXCEPTION '[FAIL][15] plain PENDING confirm regressed: (%,%)', v_status, v_already;
    END IF;
    RAISE NOTICE '[PASS][15] non-regression: PAYMENT_PENDING → ISSUED path unchanged';
END $$;

ROLLBACK;
