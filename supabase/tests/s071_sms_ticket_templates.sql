-- =====================================================================
-- s071 — S071 (sms-templates-at-wiring) suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260720130000_notification_dispatch_ticket_templates.sql
-- and, as NON-REGRESSION, the S033/S049 pipeline it extends:
--   20260714100000..2 · 20260717110003
--
-- Posture: demo-skeptic; every assertion RAISE EXCEPTIONs on failure (trap 5 —
-- no NOTICE-only sinks). Single transaction, BEGIN..ROLLBACK — persists no data.
--
-- WHY THE TEETH ARE HERE AND NOT IN THE .test.ts: Deno is not installed on this
-- machine and CI runs no Deno tests (`ci-runs-no-deno-tests-github`), so every
-- render-side assertion in send-sms/*_test.ts is currently UNEXECUTED ANYWHERE.
-- The enforceable guarantees therefore live in this DB suite: the recipient
-- boundary, the code source, the grain, and the epoch are all provable here.
-- The GSM-7/segment-length properties of the two new bodies are the one class
-- that can only be asserted in the Deno layer — that gap is recorded, not hidden.
--
-- Assertions:
--   [1]  S1 enqueues on PAID confirm (TicketPurchased) — template + grain + PENDING
--   [2]  S1 enqueues on FREE claim (TicketClaimed)
--   [3]  S2 enqueues on expiry (PaymentIntentExpired), owner joined from ticket
--   [4]  PER-TICKET grain: 2 tickets, same person x gathering → 2 dispatches
--        (a per-gathering coalesce would swallow the 2nd admission code)
--   [5]  REFUND NON-REGRESSION: NULLS NOT DISTINCT keeps refund dedupe exact —
--        2 refund events on one grain → 1 dispatch; re-drain enqueues 0
--   [6]  §12.3 RECIPIENT BOUNDARY: claim returns the HOLDER'S OWN phone_e164;
--        a decoy person's number is never selected; the RPC takes no phone param
--   [7]  admission_code = the ticket's ticket_ref, and is NOT the qr_token
--   [8]  S2 carries NO credential: admission_code IS NULL
--   [9]  state machine: PENDING→SENDING on claim; a 2nd claim is not claimable
--   [10] a non-live ticket (REVOKED) yields NO code — no credential is sent
--   [11] RETRO-BLAST EPOCH: an event recorded BEFORE the epoch is never dispatched
--   [12] gathering_when is rendered in Africa/Kampala (not UTC)
--   [13] grants: anon/authenticated may execute NEITHER drain NOR claim, and may
--        not read notification_dispatch (effective ACL, trap 1 — never REVOKE text)
--   [14] the ledger still stores NO phone and NO admission code (PII posture)

\set ON_ERROR_STOP on

BEGIN;

-- =========================================================================
-- Seed: organiser + holder + decoy Person, and a live Gathering (suffix 0071).
-- =========================================================================
INSERT INTO public.person (id, display_name, phone_e164)
VALUES ('11111111-1111-1111-1111-111111110071', 'Organiser S071', NULL),
       ('22222222-0071-0000-0000-000000000001', 'Holder S071',    '+256700000071'),
       ('22222222-0071-0000-0000-0000000000de', 'Decoy S071',     '+256700000099');

INSERT INTO public.gathering (id, organiser_id, title, starts_at, ends_at, status, gathering_types)
VALUES ('44444444-0071-0000-0000-000000000001',
        '11111111-1111-1111-1111-111111110071',
        'Blankets And Wine',
        TIMESTAMPTZ '2026-08-15 17:00:00+00',   -- 20:00 in Africa/Kampala (UTC+3)
        TIMESTAMPTZ '2026-08-15 23:00:00+00',
        'LIVE', ARRAY['concert']);

-- =========================================================================
-- [1] S1 enqueues on the PAID confirm path (TicketPurchased)
-- =========================================================================
DO $$
DECLARE v_owner  UUID := '22222222-0071-0000-0000-000000000001';
        v_gath   UUID := '44444444-0071-0000-0000-000000000001';
        v_ticket UUID;
        v_tpl TEXT; v_state TEXT; v_subj UUID; v_rows INT;
BEGIN
    INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id,
                               ticket_type, status, provenance_origin, price_ugx)
    VALUES (v_gath, v_owner, v_owner, 'standard', 'ISSUED', 'purchase', 5000000)
    RETURNING id INTO v_ticket;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type,
                                      event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', v_ticket, 'TicketPurchased', 1,
            jsonb_build_object('ticket_id', v_ticket, 'gathering_id', v_gath,
                               'owner_id', v_owner, 'provenance_origin', 'purchase',
                               'status', 'ISSUED'),
            jsonb_build_object('source','test'), NULL);

    PERFORM public.drain_notification_dispatch();

    SELECT count(*), max(template_key), max(state), max(subject_ticket_id::text)::uuid
      INTO v_rows, v_tpl, v_state, v_subj
      FROM public.notification_dispatch
     WHERE owner_id = v_owner AND gathering_id = v_gath
       AND event_type = 'TicketPurchased';

    IF v_rows <> 1 THEN
        RAISE EXCEPTION '[FAIL][1] dispatch rows=% (expected 1) — S1 did NOT enqueue on paid confirm', v_rows;
    END IF;
    IF v_tpl <> 'ticket_confirm_code_sms_v1' THEN
        RAISE EXCEPTION '[FAIL][1] template_key=% (expected ticket_confirm_code_sms_v1)', v_tpl;
    END IF;
    IF v_state <> 'PENDING' THEN
        RAISE EXCEPTION '[FAIL][1] state=% (expected PENDING)', v_state;
    END IF;
    IF v_subj IS DISTINCT FROM v_ticket THEN
        RAISE EXCEPTION '[FAIL][1] subject_ticket_id=% (expected %)', v_subj, v_ticket;
    END IF;
END $$;

-- =========================================================================
-- [2] S1 enqueues on the FREE-CLAIM path (TicketClaimed)
-- =========================================================================
DO $$
DECLARE v_owner  UUID := '22222222-0071-0000-0000-000000000001';
        v_gath   UUID := '44444444-0071-0000-0000-000000000001';
        v_ticket UUID; v_tpl TEXT; v_rows INT;
BEGIN
    INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id,
                               ticket_type, status, provenance_origin, price_ugx)
    VALUES (v_gath, v_owner, v_owner, 'standard', 'ISSUED', 'free_claim', 0)
    RETURNING id INTO v_ticket;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type,
                                      event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', v_ticket, 'TicketClaimed', 1,
            jsonb_build_object('ticket_id', v_ticket, 'gathering_id', v_gath,
                               'owner_id', v_owner, 'provenance_origin', 'free_claim',
                               'status', 'ISSUED'),
            jsonb_build_object('source','test'), NULL);

    PERFORM public.drain_notification_dispatch();

    SELECT count(*), max(template_key) INTO v_rows, v_tpl
      FROM public.notification_dispatch
     WHERE event_type = 'TicketClaimed' AND subject_ticket_id = v_ticket;

    IF v_rows <> 1 OR v_tpl <> 'ticket_confirm_code_sms_v1' THEN
        RAISE EXCEPTION '[FAIL][2] free-claim rows=% template=% (expected 1/ticket_confirm_code_sms_v1)', v_rows, v_tpl;
    END IF;
END $$;

-- =========================================================================
-- [3] S2 enqueues on expiry; owner_id is JOINED from the ticket (the
--     PaymentIntentExpired payload carries none)
-- =========================================================================
DO $$
DECLARE v_owner  UUID := '22222222-0071-0000-0000-000000000001';
        v_gath   UUID := '44444444-0071-0000-0000-000000000001';
        v_ticket UUID; v_tpl TEXT; v_rows INT; v_got_owner UUID;
BEGIN
    INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id,
                               ticket_type, status, provenance_origin, price_ugx)
    VALUES (v_gath, v_owner, v_owner, 'standard', 'EXPIRED', 'purchase', 5000000)
    RETURNING id INTO v_ticket;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type,
                                      event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', v_ticket, 'PaymentIntentExpired', 1,
            jsonb_build_object('ticket_id', v_ticket, 'gathering_id', v_gath,
                               'ttl_minutes', 90, 'reason', 'payment_pending_ttl_exceeded'),
            jsonb_build_object('source','test'), NULL);

    PERFORM public.drain_notification_dispatch();

    SELECT count(*), max(template_key), max(owner_id::text)::uuid
      INTO v_rows, v_tpl, v_got_owner
      FROM public.notification_dispatch
     WHERE event_type = 'PaymentIntentExpired' AND subject_ticket_id = v_ticket;

    IF v_rows <> 1 OR v_tpl <> 'payment_expired_sms_v1' THEN
        RAISE EXCEPTION '[FAIL][3] expiry rows=% template=% (expected 1/payment_expired_sms_v1)', v_rows, v_tpl;
    END IF;
    IF v_got_owner IS DISTINCT FROM v_owner THEN
        RAISE EXCEPTION '[FAIL][3] owner_id=% (expected % — the ticket join failed)', v_got_owner, v_owner;
    END IF;
END $$;

-- =========================================================================
-- [4] PER-TICKET grain. THE point of subject_ticket_id: two tickets for the
--     SAME person and gathering must produce TWO dispatches, because each
--     carries its own admission code. A per-gathering coalesce (the refund
--     grain) would silently strand the second holder-code at the gate.
-- =========================================================================
DO $$
DECLARE v_owner  UUID := '22222222-0071-0000-0000-000000000001';
        v_gath   UUID := '44444444-0071-0000-0000-000000000001';
        v_t1 UUID; v_t2 UUID; v_rows INT;
BEGIN
    INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id,
                               ticket_type, status, provenance_origin, price_ugx)
    VALUES (v_gath, v_owner, v_owner, 'vip', 'ISSUED', 'purchase', 9000000)
    RETURNING id INTO v_t1;
    INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id,
                               ticket_type, status, provenance_origin, price_ugx)
    VALUES (v_gath, v_owner, v_owner, 'vip', 'ISSUED', 'purchase', 9000000)
    RETURNING id INTO v_t2;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type,
                                      event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', v_t1, 'TicketPurchased', 1,
            jsonb_build_object('ticket_id', v_t1, 'gathering_id', v_gath, 'owner_id', v_owner,
                               'provenance_origin','purchase','status','ISSUED'),
            jsonb_build_object('source','test'), NULL),
           ('Ticket', v_t2, 'TicketPurchased', 1,
            jsonb_build_object('ticket_id', v_t2, 'gathering_id', v_gath, 'owner_id', v_owner,
                               'provenance_origin','purchase','status','ISSUED'),
            jsonb_build_object('source','test'), NULL);

    PERFORM public.drain_notification_dispatch();

    SELECT count(*) INTO v_rows FROM public.notification_dispatch
     WHERE subject_ticket_id IN (v_t1, v_t2);
    IF v_rows <> 2 THEN
        RAISE EXCEPTION '[FAIL][4] dispatches=% for 2 tickets (expected 2) — the per-ticket grain COLLAPSED and an admission code was lost', v_rows;
    END IF;

    -- Re-drain must add nothing (dedupe still holds at the per-ticket grain).
    PERFORM public.drain_notification_dispatch();
    SELECT count(*) INTO v_rows FROM public.notification_dispatch
     WHERE subject_ticket_id IN (v_t1, v_t2);
    IF v_rows <> 2 THEN
        RAISE EXCEPTION '[FAIL][4] re-drain produced % rows (expected 2) — duplicate SMS', v_rows;
    END IF;
END $$;

-- =========================================================================
-- [5] REFUND NON-REGRESSION. The grain UNIQUE is now NULLS NOT DISTINCT; if it
--     were a plain UNIQUE, every refund row's NULL subject_ticket_id would be
--     distinct and the one-SMS-per-grain law would break into one SMS PER EVENT.
-- =========================================================================
DO $$
DECLARE v_owner UUID := '22222222-0071-0000-0000-0000000000fd';
        v_gath  UUID := '44444444-0071-0000-0000-000000000001';
        v_rows INT; v_count INT; v_total BIGINT; v_subj UUID;
BEGIN
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type,
                                      event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_owner, 'gathering_id', v_gath,
                               'amount_ugx', 2000000, 'flw_transaction_id','FLW-TX-A'),
            jsonb_build_object('source','test'), NULL),
           ('Ticket', gen_random_uuid(), 'PaidTicketRefundQueued', 1,
            jsonb_build_object('owner_id', v_owner, 'gathering_id', v_gath,
                               'amount_ugx', 3000000, 'flw_transaction_id','FLW-TX-B'),
            jsonb_build_object('source','test'), NULL);

    PERFORM public.drain_notification_dispatch();

    SELECT count(*), max(ticket_count), max(total_amount_ugx), max(subject_ticket_id::text)::uuid
      INTO v_rows, v_count, v_total, v_subj
      FROM public.notification_dispatch
     WHERE owner_id = v_owner AND channel = 'sms';

    IF v_rows <> 1 THEN
        RAISE EXCEPTION '[FAIL][5] refund dispatches=% (expected 1) — NULLS NOT DISTINCT broke the coalescing grain', v_rows;
    END IF;
    IF v_count <> 2 OR v_total <> 5000000 THEN
        RAISE EXCEPTION '[FAIL][5] coalesced count=% total=% (expected 2/5000000)', v_count, v_total;
    END IF;
    IF v_subj IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][5] refund row carries subject_ticket_id=% (expected NULL)', v_subj;
    END IF;

    PERFORM public.drain_notification_dispatch();
    SELECT count(*) INTO v_rows FROM public.notification_dispatch
     WHERE owner_id = v_owner AND channel = 'sms';
    IF v_rows <> 1 THEN
        RAISE EXCEPTION '[FAIL][5] re-drain refund rows=% (expected 1) — duplicate refund SMS', v_rows;
    END IF;
END $$;

-- =========================================================================
-- [5b] The NULLS NOT DISTINCT property, asserted DIRECTLY.
--      Honesty note: [5] above does NOT actually exercise the constraint —
--      the drain's NOT EXISTS guard blocks the second insert first, so [5]
--      would stay green even under a plain UNIQUE. The constraint is the
--      backstop that matters under CONCURRENT drains (two ticks racing the
--      NOT EXISTS check), and under a plain UNIQUE every NULL subject_ticket_id
--      would be distinct, both inserts would win, and the buyer would get TWO
--      refund SMS. So the property is pinned here at the constraint level,
--      where a regression is actually visible.
-- =========================================================================
DO $$
DECLARE v_org  UUID := '11111111-1111-1111-1111-111111110071';
        v_gath UUID := '44444444-0071-0000-0000-000000000001';
        v_dup  BOOLEAN := false;
BEGIN
    BEGIN
        INSERT INTO public.notification_dispatch
            (owner_id, gathering_id, event_type, template_key, channel, state,
             ticket_count, total_amount_ugx)
        VALUES (v_org, v_gath, 'S071NullGrainProbe', 'refund_queued_sms_v1', 'sms',
                'PENDING', 1, 100);
        INSERT INTO public.notification_dispatch
            (owner_id, gathering_id, event_type, template_key, channel, state,
             ticket_count, total_amount_ugx)
        VALUES (v_org, v_gath, 'S071NullGrainProbe', 'refund_queued_sms_v1', 'sms',
                'PENDING', 1, 100);
    EXCEPTION WHEN unique_violation THEN
        v_dup := true;
    END;

    IF NOT v_dup THEN
        RAISE EXCEPTION '[FAIL][5b] two NULL-subject rows on one grain BOTH inserted — the grain UNIQUE lost NULLS NOT DISTINCT and concurrent drains can now double-send a refund SMS';
    END IF;
END $$;

-- =========================================================================
-- [6][7][9][12] §12.3 RECIPIENT BOUNDARY + code source + state machine + TZ.
--     The claim RPC takes ONE argument — a dispatch id. There is no parameter,
--     and no queue field, by which any caller can name a recipient. The number
--     is the HOLDER'S OWN person.phone_e164, reached only via the ledger's
--     owner_id. The decoy person exists so a wrong-join would be visible.
-- =========================================================================
DO $$
DECLARE v_owner  UUID := '22222222-0071-0000-0000-000000000001';
        v_gath   UUID := '44444444-0071-0000-0000-000000000001';
        v_ticket UUID; v_ref TEXT; v_qr UUID; v_disp UUID;
        r RECORD; v_state TEXT;
BEGIN
    INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id,
                               ticket_type, status, provenance_origin, price_ugx)
    VALUES (v_gath, v_owner, v_owner, 'standard', 'ISSUED', 'purchase', 5000000)
    RETURNING id, ticket_ref, qr_token INTO v_ticket, v_ref, v_qr;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type,
                                      event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', v_ticket, 'TicketPurchased', 1,
            jsonb_build_object('ticket_id', v_ticket, 'gathering_id', v_gath, 'owner_id', v_owner,
                               'provenance_origin','purchase','status','ISSUED'),
            jsonb_build_object('source','test'), NULL);

    PERFORM public.drain_notification_dispatch();
    SELECT id INTO v_disp FROM public.notification_dispatch WHERE subject_ticket_id = v_ticket;

    SELECT * INTO r FROM public.sms_dispatch_claim(v_disp);

    IF NOT r.claimable THEN
        RAISE EXCEPTION '[FAIL][9] S1 dispatch was not claimable';
    END IF;

    -- [6] the recipient is the holder's own registered number, never the decoy's.
    IF r.recipient_phone IS DISTINCT FROM '+256700000071' THEN
        RAISE EXCEPTION '[FAIL][6] §12.3 BOUNDARY BREACH: recipient_phone=% (expected the HOLDER''S +256700000071)', r.recipient_phone;
    END IF;
    IF r.recipient_phone = '+256700000099' THEN
        RAISE EXCEPTION '[FAIL][6] §12.3 BOUNDARY BREACH: the DECOY person''s number was selected';
    END IF;

    -- [7] the code is ticket_ref (the typed/spoken gate fallback), NOT qr_token
    --     (which rotates on the ISSUED transition and would go stale in an SMS).
    IF r.admission_code IS DISTINCT FROM v_ref THEN
        RAISE EXCEPTION '[FAIL][7] admission_code=% (expected ticket_ref %)', r.admission_code, v_ref;
    END IF;
    IF r.admission_code = v_qr::text THEN
        RAISE EXCEPTION '[FAIL][7] admission_code leaked the ROTATING qr_token';
    END IF;

    -- [12] the time is Africa/Kampala (UTC+3): 17:00Z on 2026-08-15 is 20:00 local.
    IF r.gathering_when IS DISTINCT FROM 'Sat 15 Aug 20:00' THEN
        RAISE EXCEPTION '[FAIL][12] gathering_when=% (expected "Sat 15 Aug 20:00" — Africa/Kampala, not UTC)', r.gathering_when;
    END IF;

    -- [9] PENDING → SENDING, and a redelivery cannot double-send.
    SELECT state INTO v_state FROM public.notification_dispatch WHERE id = v_disp;
    IF v_state <> 'SENDING' THEN
        RAISE EXCEPTION '[FAIL][9] state after claim=% (expected SENDING)', v_state;
    END IF;
    SELECT * INTO r FROM public.sms_dispatch_claim(v_disp);
    IF r.claimable THEN
        RAISE EXCEPTION '[FAIL][9] second claim was claimable — DOUBLE SEND of an admission code';
    END IF;
END $$;

-- =========================================================================
-- [8] S2 carries NO credential.
-- =========================================================================
DO $$
DECLARE v_owner  UUID := '22222222-0071-0000-0000-000000000001';
        v_gath   UUID := '44444444-0071-0000-0000-000000000001';
        v_ticket UUID; v_disp UUID; r RECORD;
BEGIN
    INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id,
                               ticket_type, status, provenance_origin, price_ugx)
    VALUES (v_gath, v_owner, v_owner, 'standard', 'EXPIRED', 'purchase', 4000000)
    RETURNING id INTO v_ticket;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type,
                                      event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', v_ticket, 'PaymentIntentExpired', 1,
            jsonb_build_object('ticket_id', v_ticket, 'gathering_id', v_gath,
                               'ttl_minutes', 90),
            jsonb_build_object('source','test'), NULL);

    PERFORM public.drain_notification_dispatch();
    SELECT id INTO v_disp FROM public.notification_dispatch WHERE subject_ticket_id = v_ticket;
    SELECT * INTO r FROM public.sms_dispatch_claim(v_disp);

    IF NOT r.claimable THEN
        RAISE EXCEPTION '[FAIL][8] S2 dispatch was not claimable';
    END IF;
    IF r.admission_code IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][8] S2 leaked an admission code (%) — the expiry notice must carry NO credential', r.admission_code;
    END IF;
    IF r.recipient_phone IS DISTINCT FROM '+256700000071' THEN
        RAISE EXCEPTION '[FAIL][8] S2 recipient_phone=% (expected the holder''s own)', r.recipient_phone;
    END IF;
END $$;

-- =========================================================================
-- [10] A ticket that is no longer live yields NO code. A dispatch minted before
--      a revocation must not still deliver a working credential.
-- =========================================================================
DO $$
DECLARE v_owner  UUID := '22222222-0071-0000-0000-000000000001';
        v_gath   UUID := '44444444-0071-0000-0000-000000000001';
        v_ticket UUID; v_disp UUID; r RECORD;
BEGIN
    INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id,
                               ticket_type, status, provenance_origin, price_ugx)
    VALUES (v_gath, v_owner, v_owner, 'standard', 'ISSUED', 'purchase', 5000000)
    RETURNING id INTO v_ticket;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type,
                                      event_version, payload, metadata, recorded_by)
    VALUES ('Ticket', v_ticket, 'TicketPurchased', 1,
            jsonb_build_object('ticket_id', v_ticket, 'gathering_id', v_gath, 'owner_id', v_owner,
                               'provenance_origin','purchase','status','ISSUED'),
            jsonb_build_object('source','test'), NULL);

    PERFORM public.drain_notification_dispatch();
    SELECT id INTO v_disp FROM public.notification_dispatch WHERE subject_ticket_id = v_ticket;

    -- Revoke AFTER the dispatch was minted, BEFORE the send.
    UPDATE public.ticket SET status = 'REVOKED' WHERE id = v_ticket;

    SELECT * INTO r FROM public.sms_dispatch_claim(v_disp);
    IF r.admission_code IS NOT NULL THEN
        RAISE EXCEPTION '[FAIL][10] a REVOKED ticket still yielded an admission code (%)', r.admission_code;
    END IF;
END $$;

-- =========================================================================
-- [11] RETRO-BLAST EPOCH. Widening the allowlist makes every historical
--      ticket event newly eligible; without the epoch the first post-deploy
--      tick would SMS every past ticket holder. Prove old events are skipped.
-- =========================================================================
DO $$
DECLARE v_owner  UUID := '22222222-0071-0000-0000-000000000001';
        v_gath   UUID := '44444444-0071-0000-0000-000000000001';
        v_ticket UUID; v_rows INT;
BEGIN
    INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id,
                               ticket_type, status, provenance_origin, price_ugx)
    VALUES (v_gath, v_owner, v_owner, 'standard', 'ISSUED', 'purchase', 5000000)
    RETURNING id INTO v_ticket;

    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type,
                                      event_version, payload, metadata, recorded_by, recorded_at)
    VALUES ('Ticket', v_ticket, 'TicketPurchased', 1,
            jsonb_build_object('ticket_id', v_ticket, 'gathering_id', v_gath, 'owner_id', v_owner,
                               'provenance_origin','purchase','status','ISSUED'),
            jsonb_build_object('source','test'), NULL,
            TIMESTAMPTZ '2026-07-01 12:00:00+00');   -- BEFORE the epoch

    PERFORM public.drain_notification_dispatch();

    SELECT count(*) INTO v_rows FROM public.notification_dispatch
     WHERE subject_ticket_id = v_ticket;
    IF v_rows <> 0 THEN
        RAISE EXCEPTION '[FAIL][11] a PRE-EPOCH event produced % dispatch(es) — the retro-blast guard is off and deploy would SMS every historical holder', v_rows;
    END IF;
END $$;

-- =========================================================================
-- [13] Grants — effective ACL, never REVOKE text (trap 1).
-- =========================================================================
DO $$
BEGIN
    IF has_function_privilege('anon',          'public.sms_dispatch_claim(uuid)', 'EXECUTE')
    OR has_function_privilege('authenticated', 'public.sms_dispatch_claim(uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][13] a client role can EXECUTE sms_dispatch_claim — the credential surface is reachable';
    END IF;
    IF NOT has_function_privilege('service_role', 'public.sms_dispatch_claim(uuid)', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][13] service_role LOST EXECUTE on sms_dispatch_claim — the DROP+CREATE did not re-grant';
    END IF;
    IF has_function_privilege('anon',          'public.drain_notification_dispatch()', 'EXECUTE')
    OR has_function_privilege('authenticated', 'public.drain_notification_dispatch()', 'EXECUTE')
    OR has_function_privilege('service_role',  'public.drain_notification_dispatch()', 'EXECUTE') THEN
        RAISE EXCEPTION '[FAIL][13] drain_notification_dispatch is not owner-only';
    END IF;
    IF has_table_privilege('anon',          'public.notification_dispatch', 'SELECT')
    OR has_table_privilege('authenticated', 'public.notification_dispatch', 'SELECT') THEN
        RAISE EXCEPTION '[FAIL][13] a client role can SELECT notification_dispatch';
    END IF;
END $$;

-- =========================================================================
-- [14] PII posture: the ledger stores NO phone and NO admission code, even
--      after a full run. Scan every text column of every row written above.
-- =========================================================================
DO $$
DECLARE v_hits INT;
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.columns
                WHERE table_schema='public' AND table_name='notification_dispatch'
                  AND column_name ILIKE '%phone%') THEN
        RAISE EXCEPTION '[FAIL][14] notification_dispatch grew a phone column';
    END IF;

    SELECT count(*) INTO v_hits
      FROM public.notification_dispatch nd
     WHERE nd.template_key   LIKE '%+256%' OR nd.at_message_id LIKE '%+256%'
        OR nd.event_type     LIKE '%+256%' OR nd.channel       LIKE '%+256%'
        OR nd.state          LIKE '%+256%';
    IF v_hits > 0 THEN
        RAISE EXCEPTION '[FAIL][14] a phone-shaped string was persisted in % ledger row(s)', v_hits;
    END IF;

    SELECT count(*) INTO v_hits
      FROM public.notification_dispatch nd
      JOIN public.ticket t ON t.id = nd.subject_ticket_id
     WHERE nd.at_message_id = t.ticket_ref OR nd.template_key = t.ticket_ref;
    IF v_hits > 0 THEN
        RAISE EXCEPTION '[FAIL][14] an admission code was persisted in the ledger (% row(s))', v_hits;
    END IF;
END $$;

ROLLBACK;
