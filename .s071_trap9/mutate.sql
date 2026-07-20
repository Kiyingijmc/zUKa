-- Mutation harness (throwaway, rolled back). Each block breaks ONE invariant and
-- asserts the s071 suite's corresponding check would CATCH it.
\set ON_ERROR_STOP on
BEGIN;

INSERT INTO public.person (id, display_name, phone_e164)
VALUES ('11111111-1111-1111-1111-1111111170a1', 'Org M', NULL),
       ('22222222-0071-0000-0000-0000000070a1', 'Holder M', '+256700000071'),
       ('22222222-0071-0000-0000-0000000070de', 'Decoy M',  '+256700000099');
INSERT INTO public.gathering (id, organiser_id, title, starts_at, ends_at, status, gathering_types)
VALUES ('44444444-0071-0000-0000-0000000070a1','11111111-1111-1111-1111-1111111170a1',
        'Mut', TIMESTAMPTZ '2026-08-15 17:00:00+00', TIMESTAMPTZ '2026-08-15 23:00:00+00',
        'LIVE', ARRAY['concert']);

-- ── MUTATION A: §12.3 — resolve the phone from ANY person, not the holder ─────
CREATE OR REPLACE FUNCTION public.sms_dispatch_claim(p_dispatch_id UUID)
RETURNS TABLE (claimable BOOLEAN, flw_transaction_id TEXT, total_amount_ugx BIGINT,
               ticket_count INTEGER, gathering_name TEXT, template_key TEXT,
               owner_id UUID, gathering_id UUID, event_type TEXT,
               recipient_phone TEXT, admission_code TEXT, gathering_when TEXT)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_nd public.notification_dispatch%ROWTYPE; v_phone TEXT; v_code TEXT;
BEGIN
    SELECT * INTO v_nd FROM public.notification_dispatch nd WHERE nd.id = p_dispatch_id;
    -- BUG: picks an arbitrary person's number instead of the holder's.
    SELECT p.phone_e164 INTO v_phone FROM public.person p
     WHERE p.phone_e164 IS NOT NULL ORDER BY p.phone_e164 DESC LIMIT 1;
    SELECT t.ticket_ref INTO v_code FROM public.ticket t WHERE t.id = v_nd.subject_ticket_id;
    UPDATE public.notification_dispatch SET state='SENDING' WHERE id = p_dispatch_id;
    RETURN QUERY SELECT true, NULL::text, v_nd.total_amount_ugx, v_nd.ticket_count,
                        'Mut'::text, v_nd.template_key, v_nd.owner_id, v_nd.gathering_id,
                        v_nd.event_type, v_phone, v_code, 'Sat 15 Aug 20:00'::text;
END; $$;

DO $$
DECLARE v_owner UUID := '22222222-0071-0000-0000-0000000070a1';
        v_gath  UUID := '44444444-0071-0000-0000-0000000070a1';
        v_ticket UUID; v_disp UUID; r RECORD; v_caught BOOLEAN := false;
BEGIN
    INSERT INTO public.ticket (gathering_id, owner_id, original_purchaser_id,
                               ticket_type, status, provenance_origin, price_ugx)
    VALUES (v_gath, v_owner, v_owner, 'standard','ISSUED','purchase',5000000)
    RETURNING id INTO v_ticket;
    INSERT INTO public.domain_events (aggregate_type, aggregate_id, event_type, event_version,
                                      payload, metadata, recorded_by)
    VALUES ('Ticket', v_ticket, 'TicketPurchased', 1,
            jsonb_build_object('ticket_id',v_ticket,'gathering_id',v_gath,'owner_id',v_owner,
                               'provenance_origin','purchase','status','ISSUED'),
            jsonb_build_object('source','mut'), NULL);
    PERFORM public.drain_notification_dispatch();
    SELECT id INTO v_disp FROM public.notification_dispatch WHERE subject_ticket_id = v_ticket;
    SELECT * INTO r FROM public.sms_dispatch_claim(v_disp);

    -- This is the EXACT check from s071 [6].
    IF r.recipient_phone IS DISTINCT FROM '+256700000071' THEN v_caught := true; END IF;

    IF NOT v_caught THEN
        RAISE EXCEPTION 'MUTATION A SURVIVED — the s071 [6] boundary check has NO TEETH (got %)', r.recipient_phone;
    END IF;
    RAISE NOTICE 'MUTATION A killed: [6] caught the wrong recipient (%)', r.recipient_phone;
END $$;

ROLLBACK;
