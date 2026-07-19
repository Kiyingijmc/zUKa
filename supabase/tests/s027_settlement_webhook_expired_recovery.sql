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
-- ── S031 (closes RS030-F1): gathering-terminal recovery routing ──────────
--   [16] ENDED gathering + ROOM in tier → REFUND_QUEUED with
--        reason='gathering_terminal_at_recovery'; NOT resurrected; capacity
--        untouched; payload human-executable; PaymentIntentVerified emitted
--        (C4 — arms the HIGH-1 replay guard)
--   [17] CLOSED and CANCELLED route identically (parameterized)
--   [18] PRECEDENCE: ENDED + tier FULL → 'gathering_terminal_at_recovery',
--        NOT 'tier_full_at_recovery'
--   [19] Replay after terminal routing → no-op, no event storm
--   [20] BOUNDARY: PUBLISHED is NOT terminal → still resurrects to ISSUED
--        (with [1] on a LIVE gathering, bounds the guard on both sides)
--
-- ── S032 (closes the RS031 "Next build" in-flight hole): PAYMENT_PENDING path ─
--   [21] ENDED + in-flight successful → REFUND_QUEUED (reason=gathering_
--        terminal_at_payment); the still-held slot is RELEASED (1→0); PIV
--        emitted, NO TicketPurchased
--   [22] CLOSED and CANCELLED route identically (parameterized)
--   [23] PRECEDENCE: wrong-amount into ENDED → MISMATCH, no transition, no
--        release, NO refund queued (MISMATCH > gathering-terminal)
--   [24] BOUNDARY: PUBLISHED and ACTIVE are NOT terminal → still ISSUED
--   [25] CORRECTNESS PIN: FAILED payment into ENDED → FAILED + release, NOT
--        REFUND_QUEUED (guard fires on 'successful' only)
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
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('44444444-0027-0000-0000-000000000001'::uuid,
     '33333333-3333-3333-3333-333333330027'::uuid, '11111111-1111-1111-1111-111111110027',
     'Recovery Test S027', now() + interval '2 hours', now() + interval '6 hours', 'LIVE', true, 'physical', ARRAY['concert']);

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

-- =========================================================================
-- S031 — gathering-terminal recovery routing (closes RS030-F1)
-- Migration under test: 20260713110000_fn_confirm_ticket_payment_gathering_
--                       terminal_guard.sql
--
--   [16] ENDED gathering + ROOM in tier → REFUND_QUEUED with
--        reason='gathering_terminal_at_recovery' (NOT resurrected); tier
--        capacity untouched; flag payload human-executable;
--        PaymentIntentVerified emitted (zuka-security C4 — arms the HIGH-1
--        replay guard so a later re-delivery is refused)
--   [17] CLOSED and CANCELLED behave identically (parameterized)
--   [18] PRECEDENCE: ENDED + tier FULL → reason is 'gathering_terminal_at_
--        recovery', NOT 'tier_full_at_recovery'; capacity still untouched
--   [19] Replay after terminal routing → no-op (A2 set), no event storm
--   [20] BOUNDARY non-regression: a PUBLISHED gathering is NOT terminal —
--        recovery still resurrects to ISSUED (DRAFT/PUBLISHED stay out of the
--        guard by design). Complements [1] (LIVE gathering resurrects).
--
-- New buyers (not the [1]-[15] fixtures) so the S010 rate budget (5 purchases
-- /10min/Person) is nowhere near the limit.
-- =========================================================================

INSERT INTO auth.users (id) VALUES
    ('eeeeeeee-eeee-eeee-eeee-eeeeeeee0027'),  -- buyer4 (S031)
    ('ffffffff-ffff-ffff-ffff-ffffffff0027'),  -- buyer5 (S031)
    ('eeeeeeee-0031-0000-0000-000000000006');  -- buyer6 (S031 — the [18] filler)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('99999999-9999-9999-9999-999999990027',
     'eeeeeeee-eeee-eeee-eeee-eeeeeeee0027', 'Buyer4 S031', '+256700002705', true),
    ('aaaaaaaa-0031-0000-0000-000000000001',
     'ffffffff-ffff-ffff-ffff-ffffffff0027', 'Buyer5 S031', '+256700002706', true),
    ('aaaaaaaa-0031-0000-0000-000000000002',
     'eeeeeeee-0031-0000-0000-000000000006', 'Buyer6 S031', '+256700002707', true);

-- Gatherings are created LIVE and only flipped terminal AFTER the sweep — this
-- IS the scenario: the gathering ends (or is cancelled) while the webhook is
-- still riding Flutterwave's retry tail.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('44444444-0031-0000-0000-000000000001'::uuid, '33333333-3333-3333-3333-333333330027'::uuid,
     '11111111-1111-1111-1111-111111110027', 'Terminal ENDED S031',
     now() - interval '6 hours', now() - interval '1 hour', 'LIVE', true, 'physical', ARRAY['concert']),
    ('44444444-0031-0000-0000-000000000002'::uuid, '33333333-3333-3333-3333-333333330027'::uuid,
     '11111111-1111-1111-1111-111111110027', 'Terminal CLOSED S031',
     now() - interval '6 hours', now() - interval '1 hour', 'LIVE', true, 'physical', ARRAY['concert']),
    ('44444444-0031-0000-0000-000000000003'::uuid, '33333333-3333-3333-3333-333333330027'::uuid,
     '11111111-1111-1111-1111-111111110027', 'Terminal CANCELLED S031',
     now() - interval '6 hours', now() - interval '1 hour', 'LIVE', true, 'physical', ARRAY['concert']),
    ('44444444-0031-0000-0000-000000000004'::uuid, '33333333-3333-3333-3333-333333330027'::uuid,
     '11111111-1111-1111-1111-111111110027', 'Not-Yet-Live PUBLISHED S031',
     now() + interval '3 days', now() + interval '3 days' + interval '4 hours', 'PUBLISHED', true, 'physical', ARRAY['concert']);

INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
VALUES
    ('55555555-0031-0000-0000-000000000001'::uuid, '44444444-0031-0000-0000-000000000001'::uuid, 'EndRoom', 5000, 10, true), -- [16]
    ('55555555-0031-0000-0000-000000000002'::uuid, '44444444-0031-0000-0000-000000000001'::uuid, 'EndFull', 5000,  1, true), -- [18] precedence
    ('55555555-0031-0000-0000-000000000003'::uuid, '44444444-0031-0000-0000-000000000002'::uuid, 'CloRoom', 5000, 10, true), -- [17]
    ('55555555-0031-0000-0000-000000000004'::uuid, '44444444-0031-0000-0000-000000000003'::uuid, 'CanRoom', 5000, 10, true), -- [17]
    ('55555555-0031-0000-0000-000000000005'::uuid, '44444444-0031-0000-0000-000000000004'::uuid, 'PubRoom', 5000, 10, true); -- [20]

-- Buyer4: the three terminal-gathering tickets + the PUBLISHED boundary ticket.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'eeeeeeee-eeee-eeee-eeee-eeeeeeee0027';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0031-0000-0000-000000000001'::uuid, '55555555-0031-0000-0000-000000000001'::uuid);
    PERFORM set_config('s031.tEnd_txref', v_txref, true);
    PERFORM set_config('s031.tEnd', v_tid::text, true);

    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0031-0000-0000-000000000002'::uuid, '55555555-0031-0000-0000-000000000003'::uuid);
    PERFORM set_config('s031.tClo_txref', v_txref, true);
    PERFORM set_config('s031.tClo', v_tid::text, true);

    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0031-0000-0000-000000000003'::uuid, '55555555-0031-0000-0000-000000000004'::uuid);
    PERFORM set_config('s031.tCan_txref', v_txref, true);
    PERFORM set_config('s031.tCan', v_tid::text, true);

    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0031-0000-0000-000000000004'::uuid, '55555555-0031-0000-0000-000000000005'::uuid);
    PERFORM set_config('s031.tPub_txref', v_txref, true);
    PERFORM set_config('s031.tPub', v_tid::text, true);
END $$;

-- Buyer5: the late-webhook ticket on the capacity-1 EndFull tier ([18]) …
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'ffffffff-ffff-ffff-ffff-ffffffff0027';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID; v_txref TEXT;
BEGIN
    SELECT ticket_id, tx_ref INTO v_tid, v_txref FROM public.initiate_ticket_purchase(
        '44444444-0031-0000-0000-000000000001'::uuid, '55555555-0031-0000-0000-000000000002'::uuid);
    PERFORM set_config('s031.tEndFull_txref', v_txref, true);
    PERFORM set_config('s031.tEndFull', v_tid::text, true);
END $$;

-- Backdate the S031 fixtures past the TTL and run the REAL sweep (recovery must
-- invert what the sweep actually does — no hand-forged EXPIRED states).
RESET ROLE;
UPDATE public.ticket SET created_at = now() - interval '3 hours'
 WHERE id IN (current_setting('s031.tEnd')::uuid, current_setting('s031.tClo')::uuid,
              current_setting('s031.tCan')::uuid, current_setting('s031.tEndFull')::uuid,
              current_setting('s031.tPub')::uuid);

SELECT public.expire_pending_tickets(90);

-- The sweep has now RELEASED EndFull's only slot. Buyer6 takes it for real
-- (ISSUED) while tEndFull's webhook is still in flight — so by recovery time the
-- tier is genuinely full and the slot is legitimately held by SOMEONE ELSE.
-- This is what makes [18] a real precedence test (both tier-full AND
-- gathering-terminal hold) rather than a tautology, and it mirrors [2].
-- Buyer6 is a dedicated S031 fixture, NOT a [1]-[15] buyer: reusing buyer1 here
-- would silently spend its S010 rate budget (5 purchases/10min) and an added
-- upstream purchase would then break SETUP-31 (zuka-reviewer S031 nit).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'eeeeeeee-0031-0000-0000-000000000006';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_txref TEXT;
BEGIN
    SELECT tx_ref INTO v_txref FROM public.initiate_ticket_purchase(
        '44444444-0031-0000-0000-000000000001'::uuid, '55555555-0031-0000-0000-000000000002'::uuid);
    PERFORM set_config('s031.tFiller_txref', v_txref, true);
END $$;
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT cp.status INTO v_status FROM public.confirm_ticket_payment(
        current_setting('s031.tFiller_txref'), 'flw-s031-filler', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][SETUP-31] EndFull filler expected ISSUED, got %', v_status;
    END IF;
END $$;

-- NOW the gatherings go terminal — after the sweep, while the webhook is still
-- in flight. The PUBLISHED one ([20]) deliberately stays PUBLISHED.
UPDATE public.gathering SET status = 'ENDED'     WHERE id = '44444444-0031-0000-0000-000000000001';
UPDATE public.gathering SET status = 'CLOSED'    WHERE id = '44444444-0031-0000-0000-000000000002';
UPDATE public.gathering SET status = 'CANCELLED' WHERE id = '44444444-0031-0000-0000-000000000003';

DO $$
DECLARE v_bad INT; v_sold INT;
BEGIN
    SELECT count(*) INTO v_bad FROM public.ticket t
     WHERE t.id IN (current_setting('s031.tEnd')::uuid, current_setting('s031.tClo')::uuid,
                    current_setting('s031.tCan')::uuid, current_setting('s031.tEndFull')::uuid,
                    current_setting('s031.tPub')::uuid)
       AND t.status <> 'EXPIRED';
    IF v_bad > 0 THEN
        RAISE EXCEPTION '[FAIL][SETUP-31] % S031 fixture tickets not EXPIRED after sweep', v_bad;
    END IF;

    -- EndRoom released tEnd's slot → room exists. If the guard were absent,
    -- [16] would resurrect. That is precisely the RS030-F1 bug.
    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0031-0000-0000-000000000001';
    IF v_sold <> 0 THEN
        RAISE EXCEPTION '[FAIL][SETUP-31] EndRoom tickets_sold=% after sweep (expect 0 — room)', v_sold;
    END IF;

    -- EndFull: the filler's slot survives the sweep → genuinely full (1/1).
    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0031-0000-0000-000000000002';
    IF v_sold <> 1 THEN
        RAISE EXCEPTION '[FAIL][SETUP-31] EndFull tickets_sold=% after sweep (expect 1 — full, held by the live buyer)', v_sold;
    END IF;

    RAISE NOTICE '[SETUP-31] fixtures EXPIRED by the real sweep; EndRoom has room (0/10); EndFull is full (1/1); gatherings now ENDED/CLOSED/CANCELLED';
END $$;

-- =========================================================================
-- [16] ENDED gathering + ROOM in tier → REFUND_QUEUED, never resurrected
-- =========================================================================
RESET ROLE;
DO $$
DECLARE
    v_status TEXT; v_already BOOLEAN; v_sold INT; v_payload JSONB; v_piv INT; v_tr INT;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s031.tEnd_txref'), 'flw-s031-end', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'REFUND_QUEUED' OR v_already THEN
        RAISE EXCEPTION '[FAIL][16] ENDED gathering + room expected (REFUND_QUEUED,false), got (%,%) — a paid ticket was resurrected into a dead Gathering (RS030-F1)', v_status, v_already;
    END IF;

    SELECT t.status INTO v_status FROM public.ticket t
     WHERE t.id = current_setting('s031.tEnd')::uuid;
    IF v_status <> 'REFUND_QUEUED' THEN
        RAISE EXCEPTION '[FAIL][16] ticket row status=% (expect REFUND_QUEUED)', v_status;
    END IF;

    -- capacity untouched: no tier lock taken, no slot re-reserved into a dead
    -- gathering (the terminal route never reaches the tier block).
    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0031-0000-0000-000000000001';
    IF v_sold <> 0 THEN
        RAISE EXCEPTION '[FAIL][16] terminal route disturbed capacity: EndRoom tickets_sold=% (expect 0)', v_sold;
    END IF;

    -- the ticket must NOT be resurrected: no TicketResurrected event
    SELECT count(*) INTO v_tr FROM public.domain_events de
     WHERE de.aggregate_id = current_setting('s031.tEnd')::uuid
       AND de.event_type = 'TicketResurrected';
    IF v_tr <> 0 THEN
        RAISE EXCEPTION '[FAIL][16] TicketResurrected emitted for a dead Gathering (% events)', v_tr;
    END IF;

    -- the flag event carries the new reason and stays human-executable
    SELECT de.payload INTO v_payload FROM public.domain_events de
     WHERE de.aggregate_id = current_setting('s031.tEnd')::uuid
       AND de.event_type = 'PaidTicketRefundQueued';
    IF v_payload IS NULL THEN
        RAISE EXCEPTION '[FAIL][16] PaidTicketRefundQueued not persisted';
    END IF;
    IF v_payload->>'reason' <> 'gathering_terminal_at_recovery' THEN
        RAISE EXCEPTION '[FAIL][16] wrong reason: % (expect gathering_terminal_at_recovery)', v_payload->>'reason';
    END IF;
    IF v_payload->>'flw_transaction_id' IS NULL
       OR v_payload->>'amount_ugx' IS NULL
       OR v_payload->>'currency' IS NULL
       OR v_payload->>'queued_at' IS NULL
       OR v_payload->>'ticket_ref' IS NULL
       OR v_payload->>'gathering_id' IS NULL THEN
        RAISE EXCEPTION '[FAIL][16] flag payload not human-executable: %', v_payload;
    END IF;

    -- EXACTLY ONE PaymentIntentVerified on the terminal route. Two honest
    -- reasons it must be here — and one claim deliberately NOT made:
    --   (a) payment-layer truth: Flutterwave really did verify this payment, and
    --       the append-only store must record that however we routed the ticket;
    --   (b) structural non-drift: it comes free from reusing the shared refund
    --       block (founder ruling ① — no second emitter), so the terminal route
    --       cannot drift from the tier-full route. count=1 pins that: a future
    --       session that adds a second emitter breaks this assertion.
    -- NOT claimed: that this "arms the HIGH-1 replay guard" for this ticket. It
    -- does not. Once routed, the ticket is REFUND_QUEUED — in the idempotent
    -- no-op set — so a replay short-circuits there and never reaches HIGH-1
    -- (see [19], which proves the NO-OP, not the arming). Recorded so a reviewer
    -- does not mistake [19] for a HIGH-1 proof (zuka-reviewer S031 CONCERN-3).
    SELECT count(*) INTO v_piv FROM public.domain_events de
     WHERE de.aggregate_id = current_setting('s031.tEnd')::uuid
       AND de.event_type = 'PaymentIntentVerified';
    IF v_piv <> 1 THEN
        RAISE EXCEPTION '[FAIL][16] PaymentIntentVerified count=% on the terminal route (expect exactly 1 — payment-layer truth + single-emitter non-drift)', v_piv;
    END IF;

    RAISE NOTICE '[PASS][16] ENDED + room → REFUND_QUEUED (reason=gathering_terminal_at_recovery); not resurrected; capacity untouched; payload human-executable; PaymentIntentVerified emitted (payment-layer truth, NOT HIGH-1 arming — RS031-F1)';
END $$;

-- =========================================================================
-- [17] CLOSED and CANCELLED behave identically (parameterized)
-- =========================================================================
DO $$
DECLARE
    r RECORD; v_status TEXT; v_already BOOLEAN; v_payload JSONB; v_sold INT;
BEGIN
    FOR r IN
        SELECT * FROM (VALUES
            ('CLOSED',    's031.tClo_txref', 's031.tClo', 'flw-s031-clo', '55555555-0031-0000-0000-000000000003'),
            ('CANCELLED', 's031.tCan_txref', 's031.tCan', 'flw-s031-can', '55555555-0031-0000-0000-000000000004')
        ) AS v(gstatus, txref_key, tid_key, flw, tier_id)
    LOOP
        SELECT cp.status, cp.already_processed INTO v_status, v_already
          FROM public.confirm_ticket_payment(
              current_setting(r.txref_key), r.flw, 'successful', 5000, 'UGX') cp;
        IF v_status <> 'REFUND_QUEUED' OR v_already THEN
            RAISE EXCEPTION '[FAIL][17] % gathering expected (REFUND_QUEUED,false), got (%,%)', r.gstatus, v_status, v_already;
        END IF;

        SELECT t.status INTO v_status FROM public.ticket t
         WHERE t.id = current_setting(r.tid_key)::uuid;
        IF v_status <> 'REFUND_QUEUED' THEN
            RAISE EXCEPTION '[FAIL][17] % ticket row status=%', r.gstatus, v_status;
        END IF;

        SELECT de.payload INTO v_payload FROM public.domain_events de
         WHERE de.aggregate_id = current_setting(r.tid_key)::uuid
           AND de.event_type = 'PaidTicketRefundQueued';
        IF v_payload->>'reason' <> 'gathering_terminal_at_recovery' THEN
            RAISE EXCEPTION '[FAIL][17] % wrong reason: %', r.gstatus, v_payload->>'reason';
        END IF;

        SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
         WHERE gt.id = r.tier_id::uuid;
        IF v_sold <> 0 THEN
            RAISE EXCEPTION '[FAIL][17] % disturbed capacity: tickets_sold=%', r.gstatus, v_sold;
        END IF;
    END LOOP;

    RAISE NOTICE '[PASS][17] CLOSED and CANCELLED route identically to ENDED — REFUND_QUEUED, reason=gathering_terminal_at_recovery, capacity untouched';
END $$;

-- =========================================================================
-- [18] PRECEDENCE: ENDED + tier FULL → gathering-terminal wins over tier-full
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_payload JSONB; v_sold INT;
BEGIN
    SELECT cp.status INTO v_status
      FROM public.confirm_ticket_payment(
          current_setting('s031.tEndFull_txref'), 'flw-s031-endfull', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'REFUND_QUEUED' THEN
        RAISE EXCEPTION '[FAIL][18] expected REFUND_QUEUED, got %', v_status;
    END IF;

    SELECT de.payload INTO v_payload FROM public.domain_events de
     WHERE de.aggregate_id = current_setting('s031.tEndFull')::uuid
       AND de.event_type = 'PaidTicketRefundQueued';
    -- BOTH conditions hold (gathering ENDED *and* tier full). The recorded
    -- reason must be the gathering one — a dead gathering's room is irrelevant,
    -- and the human working the queue needs the true cause.
    IF v_payload->>'reason' <> 'gathering_terminal_at_recovery' THEN
        RAISE EXCEPTION '[FAIL][18] precedence broken: reason=% (expect gathering_terminal_at_recovery, NOT tier_full_at_recovery)', v_payload->>'reason';
    END IF;

    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0031-0000-0000-000000000002';
    IF v_sold <> 1 THEN
        RAISE EXCEPTION '[FAIL][18] EndFull capacity moved: tickets_sold=% (expect 1, held by the live buyer)', v_sold;
    END IF;

    RAISE NOTICE '[PASS][18] precedence: ENDED + tier-full → gathering_terminal_at_recovery (not tier_full_at_recovery); capacity untouched';
END $$;

-- =========================================================================
-- [19] Replay after terminal routing → no-op; replay SHORT-CIRCUITS in the
--      idempotent set (NOT HIGH-1 — RS031-F1 repair)
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_before INT; v_after INT;
BEGIN
    SELECT count(*) INTO v_before FROM public.domain_events;

    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s031.tEnd_txref'), 'flw-s031-end', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'REFUND_QUEUED' OR NOT v_already THEN
        RAISE EXCEPTION '[FAIL][19] successful replay expected (REFUND_QUEUED,true), got (%,%)', v_status, v_already;
    END IF;

    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s031.tEnd_txref'), 'flw-s031-end', 'failed', 5000, 'UGX') cp;
    IF v_status <> 'REFUND_QUEUED' OR NOT v_already THEN
        RAISE EXCEPTION '[FAIL][19] failed replay expected (REFUND_QUEUED,true), got (%,%)', v_status, v_already;
    END IF;

    SELECT count(*) INTO v_after FROM public.domain_events;
    IF v_after <> v_before THEN
        RAISE EXCEPTION '[FAIL][19] replay against a terminally-routed ticket emitted % events', v_after - v_before;
    END IF;

    RAISE NOTICE '[PASS][19] replay after terminal routing is a no-op (REFUND_QUEUED already in the idempotent set); no event storm';
END $$;

-- =========================================================================
-- [20] BOUNDARY non-regression: PUBLISHED is NOT terminal → still resurrects
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_sold INT; v_tr INT;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(
          current_setting('s031.tPub_txref'), 'flw-s031-pub', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'ISSUED' OR v_already THEN
        RAISE EXCEPTION '[FAIL][20] PUBLISHED (not-yet-live) gathering must still resurrect: expected (ISSUED,false), got (%,%) — the guard over-reached', v_status, v_already;
    END IF;

    SELECT t.status INTO v_status FROM public.ticket t
     WHERE t.id = current_setting('s031.tPub')::uuid;
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][20] PUBLISHED recovery ticket row status=%', v_status;
    END IF;

    -- the slot the sweep released is re-reserved, exactly as before S031
    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt
     WHERE gt.id = '55555555-0031-0000-0000-000000000005';
    IF v_sold <> 1 THEN
        RAISE EXCEPTION '[FAIL][20] PUBLISHED resurrection did not re-reserve the slot: tickets_sold=% (expect 1)', v_sold;
    END IF;

    SELECT count(*) INTO v_tr FROM public.domain_events de
     WHERE de.aggregate_id = current_setting('s031.tPub')::uuid
       AND de.event_type = 'TicketResurrected';
    IF v_tr <> 1 THEN
        RAISE EXCEPTION '[FAIL][20] TicketResurrected count=% on the PUBLISHED path (expect 1)', v_tr;
    END IF;

    RAISE NOTICE '[PASS][20] boundary: PUBLISHED gathering is NOT terminal — recovery still resurrects to ISSUED and re-reserves the slot ([1] LIVE + [20] PUBLISHED bound the guard on both sides)';
END $$;

-- =========================================================================
-- S032 — in-flight gathering-terminal routing on the PAYMENT_PENDING path
-- (closes the RS031 "Next build: S032" hole). Migration under test:
-- 20260714090000_fn_confirm_ticket_payment_inflight_gathering_terminal_guard.sql
--
--   [21] ENDED gathering + in-flight PAYMENT_PENDING successful → REFUND_QUEUED
--        with reason='gathering_terminal_at_payment'; the still-held reserved
--        slot is RELEASED (tickets_sold decremented, read back from the row);
--        payload human-executable; PaymentIntentVerified emitted; NO
--        TicketPurchased (never purchased into a live gathering)
--   [22] CLOSED and CANCELLED route identically (parameterized)
--   [23] PRECEDENCE: wrong-amount (MISMATCH) into an ENDED gathering → status
--        MISMATCH, ticket stays PAYMENT_PENDING, slot NOT released, NO
--        PaidTicketRefundQueued (we do not queue a refund for a sum we do not
--        trust — RS031-F4 posture; proves we did NOT over-route)
--   [24] BOUNDARY non-regression: PUBLISHED and ACTIVE gatherings are NOT
--        terminal → in-flight successful still ISSUED, slot consumed
--        (tickets_sold stays 1); the S031 [20] boundary class, on this path
--   [25] CORRECTNESS PIN (founder): a FAILED payment into an ENDED gathering
--        still goes FAILED + releases the slot — NOT REFUND_QUEUED (no refund
--        is owed on a failed payment; the guard fires on 'successful' only)
--
-- Fixtures are PAYMENT_PENDING (from initiate — NO sweep; this is the in-flight
-- path, not the TTL-swept recovery path). The gatherings are flipped terminal
-- AFTER initiate — the confirm rides in while the organiser ended/cancelled.
-- Fresh buyers (7/8/9) so the S010 rate budget (5/10min/Person) is untouched.
-- =========================================================================

INSERT INTO auth.users (id) VALUES
    ('eeeeeeee-0032-0000-0000-000000000007'),
    ('eeeeeeee-0032-0000-0000-000000000008'),
    ('eeeeeeee-0032-0000-0000-000000000009');

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('aaaaaaaa-0032-0000-0000-000000000007', 'eeeeeeee-0032-0000-0000-000000000007', 'Buyer7 S032', '+256700003207', true),
    ('aaaaaaaa-0032-0000-0000-000000000008', 'eeeeeeee-0032-0000-0000-000000000008', 'Buyer8 S032', '+256700003208', true),
    ('aaaaaaaa-0032-0000-0000-000000000009', 'eeeeeeee-0032-0000-0000-000000000009', 'Buyer9 S032', '+256700003209', true);

-- g1-g5 born LIVE (purchase happens while live); g6 PUBLISHED, g7 ACTIVE stay
-- non-terminal for the boundary test.
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_medium, gathering_types)
VALUES
    ('44444444-0032-0000-0000-000000000001'::uuid, '33333333-3333-3333-3333-333333330027'::uuid, '11111111-1111-1111-1111-111111110027', 'Inflight ENDED S032',     now() - interval '6h', now() - interval '1h', 'LIVE',      true, 'physical', ARRAY['concert']),
    ('44444444-0032-0000-0000-000000000002'::uuid, '33333333-3333-3333-3333-333333330027'::uuid, '11111111-1111-1111-1111-111111110027', 'Inflight CLOSED S032',    now() - interval '6h', now() - interval '1h', 'LIVE',      true, 'physical', ARRAY['concert']),
    ('44444444-0032-0000-0000-000000000003'::uuid, '33333333-3333-3333-3333-333333330027'::uuid, '11111111-1111-1111-1111-111111110027', 'Inflight CANCELLED S032', now() - interval '6h', now() - interval '1h', 'LIVE',      true, 'physical', ARRAY['concert']),
    ('44444444-0032-0000-0000-000000000004'::uuid, '33333333-3333-3333-3333-333333330027'::uuid, '11111111-1111-1111-1111-111111110027', 'Inflight MISMATCH S032',  now() - interval '6h', now() - interval '1h', 'LIVE',      true, 'physical', ARRAY['concert']),
    ('44444444-0032-0000-0000-000000000005'::uuid, '33333333-3333-3333-3333-333333330027'::uuid, '11111111-1111-1111-1111-111111110027', 'Inflight FAILEDpin S032', now() - interval '6h', now() - interval '1h', 'LIVE',      true, 'physical', ARRAY['concert']),
    ('44444444-0032-0000-0000-000000000006'::uuid, '33333333-3333-3333-3333-333333330027'::uuid, '11111111-1111-1111-1111-111111110027', 'Inflight PUBLISHED S032', now() + interval '3d', now() + interval '3d' + interval '4h', 'PUBLISHED', true, 'physical', ARRAY['concert']),
    ('44444444-0032-0000-0000-000000000007'::uuid, '33333333-3333-3333-3333-333333330027'::uuid, '11111111-1111-1111-1111-111111110027', 'Inflight ACTIVE S032',    now() + interval '12h', now() + interval '16h', 'ACTIVE',    true, 'physical', ARRAY['concert']);

INSERT INTO public.gathering_tier (id, gathering_id, tier_name, price_ugx, capacity, is_active)
VALUES
    ('55555555-0032-0000-0000-000000000001'::uuid, '44444444-0032-0000-0000-000000000001'::uuid, 'EndT',  5000, 10, true),
    ('55555555-0032-0000-0000-000000000002'::uuid, '44444444-0032-0000-0000-000000000002'::uuid, 'CloT',  5000, 10, true),
    ('55555555-0032-0000-0000-000000000003'::uuid, '44444444-0032-0000-0000-000000000003'::uuid, 'CanT',  5000, 10, true),
    ('55555555-0032-0000-0000-000000000004'::uuid, '44444444-0032-0000-0000-000000000004'::uuid, 'MisT',  5000, 10, true),
    ('55555555-0032-0000-0000-000000000005'::uuid, '44444444-0032-0000-0000-000000000005'::uuid, 'FailT', 5000, 10, true),
    ('55555555-0032-0000-0000-000000000006'::uuid, '44444444-0032-0000-0000-000000000006'::uuid, 'PubT',  5000, 10, true),
    ('55555555-0032-0000-0000-000000000007'::uuid, '44444444-0032-0000-0000-000000000007'::uuid, 'ActT',  5000, 10, true);

-- Buyer7 → g1/g2/g3 ; Buyer8 → g4/g5 ; Buyer9 → g6/g7. Each ≤3 initiations.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'eeeeeeee-0032-0000-0000-000000000007';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_txref TEXT;
BEGIN
    SELECT tx_ref INTO v_txref FROM public.initiate_ticket_purchase('44444444-0032-0000-0000-000000000001'::uuid,'55555555-0032-0000-0000-000000000001'::uuid); PERFORM set_config('s032.tEnd', v_txref, true);
    SELECT tx_ref INTO v_txref FROM public.initiate_ticket_purchase('44444444-0032-0000-0000-000000000002'::uuid,'55555555-0032-0000-0000-000000000002'::uuid); PERFORM set_config('s032.tClo', v_txref, true);
    SELECT tx_ref INTO v_txref FROM public.initiate_ticket_purchase('44444444-0032-0000-0000-000000000003'::uuid,'55555555-0032-0000-0000-000000000003'::uuid); PERFORM set_config('s032.tCan', v_txref, true);
END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'eeeeeeee-0032-0000-0000-000000000008';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_txref TEXT;
BEGIN
    SELECT tx_ref INTO v_txref FROM public.initiate_ticket_purchase('44444444-0032-0000-0000-000000000004'::uuid,'55555555-0032-0000-0000-000000000004'::uuid); PERFORM set_config('s032.tMis', v_txref, true);
    SELECT tx_ref INTO v_txref FROM public.initiate_ticket_purchase('44444444-0032-0000-0000-000000000005'::uuid,'55555555-0032-0000-0000-000000000005'::uuid); PERFORM set_config('s032.tFail', v_txref, true);
END $$;
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO 'eeeeeeee-0032-0000-0000-000000000009';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_txref TEXT;
BEGIN
    SELECT tx_ref INTO v_txref FROM public.initiate_ticket_purchase('44444444-0032-0000-0000-000000000006'::uuid,'55555555-0032-0000-0000-000000000006'::uuid); PERFORM set_config('s032.tPub', v_txref, true);
    SELECT tx_ref INTO v_txref FROM public.initiate_ticket_purchase('44444444-0032-0000-0000-000000000007'::uuid,'55555555-0032-0000-0000-000000000007'::uuid); PERFORM set_config('s032.tAct', v_txref, true);
END $$;

-- All seven tickets are now PAYMENT_PENDING with their slot reserved
-- (tickets_sold=1). NO sweep — this is the in-flight path. Flip g1-g5 terminal
-- (g6/g7 stay PUBLISHED/ACTIVE). This is the confirm-arrives-after-the-flip race.
RESET ROLE;
UPDATE public.gathering SET status = 'ENDED'     WHERE id = '44444444-0032-0000-0000-000000000001';
UPDATE public.gathering SET status = 'CLOSED'    WHERE id = '44444444-0032-0000-0000-000000000002';
UPDATE public.gathering SET status = 'CANCELLED' WHERE id = '44444444-0032-0000-0000-000000000003';
UPDATE public.gathering SET status = 'ENDED'     WHERE id = '44444444-0032-0000-0000-000000000004';
UPDATE public.gathering SET status = 'ENDED'     WHERE id = '44444444-0032-0000-0000-000000000005';

DO $$
DECLARE v_bad INT; v_sold INT;
BEGIN
    SELECT count(*) INTO v_bad FROM public.ticket t
     WHERE t.attributes->>'tx_ref' IN (current_setting('s032.tEnd'), current_setting('s032.tClo'),
           current_setting('s032.tCan'), current_setting('s032.tMis'), current_setting('s032.tFail'),
           current_setting('s032.tPub'), current_setting('s032.tAct'))
       AND t.status <> 'PAYMENT_PENDING';
    IF v_bad > 0 THEN
        RAISE EXCEPTION '[FAIL][SETUP-32] % S032 fixture tickets not PAYMENT_PENDING (a sweep leaked?)', v_bad;
    END IF;
    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt WHERE gt.id = '55555555-0032-0000-0000-000000000001';
    IF v_sold <> 1 THEN
        RAISE EXCEPTION '[FAIL][SETUP-32] EndT tickets_sold=% after initiate (expect 1 — slot reserved, held)', v_sold;
    END IF;
    RAISE NOTICE '[SETUP-32] 7 in-flight PAYMENT_PENDING tickets, slots reserved (held); g1-g5 flipped ENDED/CLOSED/CANCELLED, g6/g7 stay PUBLISHED/ACTIVE';
END $$;

-- =========================================================================
-- [21] ENDED + in-flight successful → REFUND_QUEUED, slot RELEASED
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_status TEXT; v_already BOOLEAN; v_sold INT; v_payload JSONB; v_piv INT; v_tp INT;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_already
      FROM public.confirm_ticket_payment(current_setting('s032.tEnd'), 'flw-s032-end', 'successful', 5000, 'UGX') cp;
    IF v_status <> 'REFUND_QUEUED' OR v_already THEN
        RAISE EXCEPTION '[FAIL][21] ENDED in-flight expected (REFUND_QUEUED,false), got (%,%) — a paid ticket was ISSUED into a dead Gathering on the every-purchase path', v_status, v_already;
    END IF;

    SELECT t.status INTO v_status FROM public.ticket t WHERE t.attributes->>'tx_ref' = current_setting('s032.tEnd');
    IF v_status <> 'REFUND_QUEUED' THEN
        RAISE EXCEPTION '[FAIL][21] ticket row status=% (expect REFUND_QUEUED)', v_status;
    END IF;

    -- the still-held slot must be RELEASED (founder Q1): 1 → 0
    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt WHERE gt.id = '55555555-0032-0000-0000-000000000001';
    IF v_sold <> 0 THEN
        RAISE EXCEPTION '[FAIL][21] reserved slot NOT released: tickets_sold=% (expect 0 — phantom reservation on a dead tier)', v_sold;
    END IF;

    SELECT de.payload INTO v_payload FROM public.domain_events de
     WHERE de.aggregate_id = (SELECT id FROM public.ticket WHERE attributes->>'tx_ref' = current_setting('s032.tEnd'))
       AND de.event_type = 'PaidTicketRefundQueued';
    IF v_payload IS NULL THEN RAISE EXCEPTION '[FAIL][21] PaidTicketRefundQueued not persisted'; END IF;
    IF v_payload->>'reason' <> 'gathering_terminal_at_payment' THEN
        RAISE EXCEPTION '[FAIL][21] wrong reason: % (expect gathering_terminal_at_payment)', v_payload->>'reason';
    END IF;
    IF v_payload->>'flw_transaction_id' IS NULL OR v_payload->>'amount_ugx' IS NULL
       OR v_payload->>'currency' IS NULL OR v_payload->>'queued_at' IS NULL
       OR v_payload->>'ticket_ref' IS NULL OR v_payload->>'gathering_id' IS NULL THEN
        RAISE EXCEPTION '[FAIL][21] flag payload not human-executable: %', v_payload;
    END IF;

    -- PaymentIntentVerified emitted (payment-layer truth); NO TicketPurchased
    SELECT count(*) INTO v_piv FROM public.domain_events de
     WHERE de.aggregate_id = (SELECT id FROM public.ticket WHERE attributes->>'tx_ref' = current_setting('s032.tEnd'))
       AND de.event_type = 'PaymentIntentVerified';
    SELECT count(*) INTO v_tp FROM public.domain_events de
     WHERE de.aggregate_id = (SELECT id FROM public.ticket WHERE attributes->>'tx_ref' = current_setting('s032.tEnd'))
       AND de.event_type = 'TicketPurchased';
    IF v_piv <> 1 OR v_tp <> 0 THEN
        RAISE EXCEPTION '[FAIL][21] event grammar wrong: PIV=% TP=% (expect 1/0 — refund route emits no TicketPurchased)', v_piv, v_tp;
    END IF;

    RAISE NOTICE '[PASS][21] ENDED in-flight → REFUND_QUEUED (reason=gathering_terminal_at_payment); slot RELEASED (1→0); payload human-executable; PIV emitted, no TicketPurchased';
END $$;

-- =========================================================================
-- [22] CLOSED and CANCELLED route identically (parameterized)
-- =========================================================================
DO $$
DECLARE r RECORD; v_status TEXT; v_sold INT; v_payload JSONB;
BEGIN
    FOR r IN SELECT * FROM (VALUES
        ('CLOSED',    's032.tClo', 'flw-s032-clo', '55555555-0032-0000-0000-000000000002'),
        ('CANCELLED', 's032.tCan', 'flw-s032-can', '55555555-0032-0000-0000-000000000003')
    ) AS v(gstatus, txref_key, flw, tier_id)
    LOOP
        SELECT cp.status INTO v_status FROM public.confirm_ticket_payment(current_setting(r.txref_key), r.flw, 'successful', 5000, 'UGX') cp;
        IF v_status <> 'REFUND_QUEUED' THEN
            RAISE EXCEPTION '[FAIL][22] % in-flight expected REFUND_QUEUED, got %', r.gstatus, v_status;
        END IF;
        SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt WHERE gt.id = r.tier_id::uuid;
        IF v_sold <> 0 THEN
            RAISE EXCEPTION '[FAIL][22] % slot not released: tickets_sold=%', r.gstatus, v_sold;
        END IF;
        SELECT de.payload INTO v_payload FROM public.domain_events de
         WHERE de.aggregate_id = (SELECT id FROM public.ticket WHERE attributes->>'tx_ref' = current_setting(r.txref_key))
           AND de.event_type = 'PaidTicketRefundQueued';
        IF v_payload->>'reason' <> 'gathering_terminal_at_payment' THEN
            RAISE EXCEPTION '[FAIL][22] % wrong reason: %', r.gstatus, v_payload->>'reason';
        END IF;
    END LOOP;
    RAISE NOTICE '[PASS][22] CLOSED and CANCELLED in-flight route identically → REFUND_QUEUED, reason=gathering_terminal_at_payment, slot released';
END $$;

-- =========================================================================
-- [23] PRECEDENCE: wrong-amount into ENDED → MISMATCH, NOT refund-queued
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_sold INT; v_rq INT;
BEGIN
    -- amount 9999 <> the 5000 charged → MISMATCH must fire BEFORE the terminal guard
    SELECT cp.status INTO v_status FROM public.confirm_ticket_payment(current_setting('s032.tMis'), 'flw-s032-mis', 'successful', 9999, 'UGX') cp;
    IF v_status <> 'MISMATCH' THEN
        RAISE EXCEPTION '[FAIL][23] wrong-amount into ENDED expected MISMATCH, got % — the terminal guard over-routed a sum we do not trust', v_status;
    END IF;
    -- ticket must NOT transition (MISMATCH posture) and the slot must NOT be released
    SELECT t.status INTO v_status FROM public.ticket t WHERE t.attributes->>'tx_ref' = current_setting('s032.tMis');
    IF v_status <> 'PAYMENT_PENDING' THEN
        RAISE EXCEPTION '[FAIL][23] MISMATCH transitioned the ticket to % (expect PAYMENT_PENDING)', v_status;
    END IF;
    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt WHERE gt.id = '55555555-0032-0000-0000-000000000004';
    IF v_sold <> 1 THEN
        RAISE EXCEPTION '[FAIL][23] MISMATCH moved capacity: tickets_sold=% (expect 1 — no transition, no release)', v_sold;
    END IF;
    SELECT count(*) INTO v_rq FROM public.domain_events de
     WHERE de.aggregate_id = (SELECT id FROM public.ticket WHERE attributes->>'tx_ref' = current_setting('s032.tMis'))
       AND de.event_type = 'PaidTicketRefundQueued';
    IF v_rq <> 0 THEN
        RAISE EXCEPTION '[FAIL][23] MISMATCH into a dead gathering queued a refund (% events) — we must NOT queue a refund for an untrusted sum', v_rq;
    END IF;
    RAISE NOTICE '[PASS][23] precedence: wrong-amount into ENDED → MISMATCH, no transition, no release, NO refund queued (MISMATCH > gathering-terminal; RS031-F4 boundary)';
END $$;

-- =========================================================================
-- [24] BOUNDARY: PUBLISHED and ACTIVE are NOT terminal → still ISSUED
-- =========================================================================
DO $$
DECLARE r RECORD; v_status TEXT; v_sold INT; v_tp INT;
BEGIN
    FOR r IN SELECT * FROM (VALUES
        ('PUBLISHED', 's032.tPub', 'flw-s032-pub', '55555555-0032-0000-0000-000000000006'),
        ('ACTIVE',    's032.tAct', 'flw-s032-act', '55555555-0032-0000-0000-000000000007')
    ) AS v(gstatus, txref_key, flw, tier_id)
    LOOP
        SELECT cp.status INTO v_status FROM public.confirm_ticket_payment(current_setting(r.txref_key), r.flw, 'successful', 5000, 'UGX') cp;
        IF v_status <> 'ISSUED' THEN
            RAISE EXCEPTION '[FAIL][24] % (non-terminal) in-flight expected ISSUED, got % — the guard over-reached a not-yet-ended gathering', r.gstatus, v_status;
        END IF;
        -- ISSUED consumes the reservation: slot stays held (1), not released
        SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt WHERE gt.id = r.tier_id::uuid;
        IF v_sold <> 1 THEN
            RAISE EXCEPTION '[FAIL][24] % ISSUED but slot wrong: tickets_sold=% (expect 1 — consumed, not released)', r.gstatus, v_sold;
        END IF;
        SELECT count(*) INTO v_tp FROM public.domain_events de
         WHERE de.aggregate_id = (SELECT id FROM public.ticket WHERE attributes->>'tx_ref' = current_setting(r.txref_key))
           AND de.event_type = 'TicketPurchased';
        IF v_tp <> 1 THEN
            RAISE EXCEPTION '[FAIL][24] % ISSUED but TicketPurchased count=% (expect 1)', r.gstatus, v_tp;
        END IF;
    END LOOP;
    RAISE NOTICE '[PASS][24] boundary: PUBLISHED and ACTIVE are NOT terminal → in-flight successful still ISSUED, slot consumed, TicketPurchased fired (guard does not over-reach)';
END $$;

-- =========================================================================
-- [25] CORRECTNESS PIN: FAILED payment into ENDED → FAILED + release, NOT refund
-- =========================================================================
DO $$
DECLARE v_status TEXT; v_sold INT; v_rq INT;
BEGIN
    SELECT cp.status INTO v_status FROM public.confirm_ticket_payment(current_setting('s032.tFail'), 'flw-s032-fail', 'failed', 5000, 'UGX') cp;
    IF v_status <> 'FAILED' THEN
        RAISE EXCEPTION '[FAIL][25] failed payment into ENDED expected FAILED, got % — the terminal guard must NOT fire on a failed payment', v_status;
    END IF;
    SELECT t.status INTO v_status FROM public.ticket t WHERE t.attributes->>'tx_ref' = current_setting('s032.tFail');
    IF v_status <> 'FAILED' THEN
        RAISE EXCEPTION '[FAIL][25] ticket row status=% (expect FAILED)', v_status;
    END IF;
    -- failed branch releases the slot as always
    SELECT gt.tickets_sold INTO v_sold FROM public.gathering_tier gt WHERE gt.id = '55555555-0032-0000-0000-000000000005';
    IF v_sold <> 0 THEN
        RAISE EXCEPTION '[FAIL][25] failed branch did not release: tickets_sold=%', v_sold;
    END IF;
    SELECT count(*) INTO v_rq FROM public.domain_events de
     WHERE de.aggregate_id = (SELECT id FROM public.ticket WHERE attributes->>'tx_ref' = current_setting('s032.tFail'))
       AND de.event_type = 'PaidTicketRefundQueued';
    IF v_rq <> 0 THEN
        RAISE EXCEPTION '[FAIL][25] a FAILED payment into a dead gathering queued a refund (% events) — no refund is owed on a failed payment', v_rq;
    END IF;
    RAISE NOTICE '[PASS][25] correctness pin: FAILED payment into ENDED → FAILED + slot released, NO refund queued (guard fires on successful only)';
END $$;

ROLLBACK;
