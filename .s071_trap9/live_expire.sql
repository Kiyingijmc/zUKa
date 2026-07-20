
DECLARE
    v_cutoff  TIMESTAMPTZ := now() - make_interval(mins => p_ttl_minutes);
    v_ticket  RECORD;
    v_count   INT := 0;
BEGIN
    FOR v_ticket IN
        SELECT t.id, t.ticket_ref, t.gathering_id,
               (t.attributes->>'tier_id')::uuid AS tier_id,
               t.attributes->>'tx_ref'          AS tx_ref
          FROM public.ticket t
         WHERE t.status = 'PAYMENT_PENDING'
           AND t.created_at < v_cutoff
         FOR UPDATE
    LOOP
        UPDATE public.ticket
           SET status  = 'EXPIRED',
               version = version + 1
         WHERE id = v_ticket.id;

        IF v_ticket.tier_id IS NOT NULL THEN
            UPDATE public.gathering_tier
               SET tickets_sold = GREATEST(tickets_sold - 1, 0)
             WHERE id = v_ticket.tier_id;
        END IF;

        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Ticket', v_ticket.id, 'PaymentIntentExpired', 1,
            jsonb_build_object(
                'ticket_id',    v_ticket.id,
                'ticket_ref',   v_ticket.ticket_ref,
                'gathering_id', v_ticket.gathering_id,
                'tier_id',      v_ticket.tier_id,
                'tx_ref',       v_ticket.tx_ref,
                'ttl_minutes',  p_ttl_minutes,
                'reason',       'payment_pending_ttl_exceeded'
            ),
            jsonb_build_object('source', 'rpc:expire_pending_tickets', 'version', 1),
            NULL
        );

        v_count := v_count + 1;
    END LOOP;

    RETURN QUERY SELECT v_count;
END;

