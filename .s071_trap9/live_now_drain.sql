CREATE OR REPLACE FUNCTION public.drain_notification_dispatch()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pgmq'
AS $function$
DECLARE
    -- Batch cap per tick (MED fold-in — seed conservative, tune later).
    c_limit_n              CONSTANT INTEGER := 100;
    -- Reuse seam (CONCEPT §8): the allowlist is ONE value today, NOT a framework.
    c_allowed_event_types  CONSTANT TEXT[] := ARRAY['PaidTicketRefundQueued'];
    -- S071: the ticket-template event types, and the retro-blast epoch that keeps
    -- the first post-deploy tick from SMS-ing every historical ticket holder.
    c_confirm_event_types  CONSTANT TEXT[] := ARRAY['TicketPurchased','TicketClaimed'];
    c_expiry_event_types   CONSTANT TEXT[] := ARRAY['PaymentIntentExpired'];
    c_ticket_template_epoch CONSTANT TIMESTAMPTZ := TIMESTAMPTZ '2026-07-20 00:00:00+00';
    v_rec                  RECORD;
    v_dispatch_id          UUID;
    v_fcm_dispatch_id      UUID;   -- S049: the fcm twin's id (NULL when not minted)
    v_enqueued             INTEGER := 0;
BEGIN
    FOR v_rec IN
        SELECT
            (de.payload->>'owner_id')::uuid          AS owner_id,
            (de.payload->>'gathering_id')::uuid      AS gathering_id,
            de.event_type                            AS event_type,
            count(*)                                 AS ticket_count,
            sum((de.payload->>'amount_ugx')::bigint) AS total_amount_ugx,
            min(de.aggregate_id::text)::uuid         AS representative_ticket_id
          FROM public.domain_events de
         WHERE de.event_type = ANY (c_allowed_event_types)
           AND de.payload ? 'owner_id'
           AND de.payload ? 'gathering_id'
           AND de.payload ? 'amount_ugx'
           AND NOT EXISTS (
                 SELECT 1
                   FROM public.notification_dispatch nd
                  WHERE nd.owner_id     = (de.payload->>'owner_id')::uuid
                    AND nd.gathering_id = (de.payload->>'gathering_id')::uuid
                    AND nd.event_type   = de.event_type
               )
         GROUP BY (de.payload->>'owner_id')::uuid,
                  (de.payload->>'gathering_id')::uuid,
                  de.event_type
         ORDER BY min(de.recorded_at)
         LIMIT c_limit_n
    LOOP
        INSERT INTO public.notification_dispatch (
            owner_id, gathering_id, event_type, template_key, channel, state,
            ticket_count, total_amount_ugx, representative_ticket_id
        )
        VALUES (
            v_rec.owner_id, v_rec.gathering_id, v_rec.event_type,
            'refund_queued_sms_v1', 'sms', 'PENDING',
            v_rec.ticket_count, v_rec.total_amount_ugx, v_rec.representative_ticket_id
        )
        ON CONFLICT ON CONSTRAINT notification_dispatch_grain_uniq DO NOTHING
        RETURNING id INTO v_dispatch_id;

        IF v_dispatch_id IS NOT NULL THEN
            -- Handle-only payload: no PII, no amount, no tx (CONCEPT §2/§7).
            PERFORM pgmq.send('notify_sms', jsonb_build_object('dispatch_id', v_dispatch_id));
            v_enqueued := v_enqueued + 1;
        END IF;

        -- S049 FCM fan-out: mint the push twin ONLY when the owner has a device
        -- token (a guaranteed-NO_TOKEN row is not worth minting). v_enqueued is
        -- intentionally NOT bumped here — the return counts GRAINS dispatched (the
        -- sms row is the sentinel), preserving the S033 s028 drain-return contract.
        -- S071: still REFUND-ONLY. The S1/S2 loop below mints no fcm twin — push
        -- templates P1–P4 are a separate backlog row, explicitly out of scope.
        IF EXISTS (
            SELECT 1 FROM public.person_device_token pdt
             WHERE pdt.person_id = v_rec.owner_id
        ) THEN
            INSERT INTO public.notification_dispatch (
                owner_id, gathering_id, event_type, template_key, channel, state,
                ticket_count, total_amount_ugx, representative_ticket_id
            )
            VALUES (
                v_rec.owner_id, v_rec.gathering_id, v_rec.event_type,
                'refund_queued_fcm_v1', 'fcm', 'PENDING',
                v_rec.ticket_count, v_rec.total_amount_ugx, v_rec.representative_ticket_id
            )
            ON CONFLICT ON CONSTRAINT notification_dispatch_grain_uniq DO NOTHING
            RETURNING id INTO v_fcm_dispatch_id;

            IF v_fcm_dispatch_id IS NOT NULL THEN
                -- Handle-only payload: no PII, no token, no amount (CONCEPT §2/§7).
                PERFORM pgmq.send('notify_fcm', jsonb_build_object('dispatch_id', v_fcm_dispatch_id));
            END IF;
        END IF;
    END LOOP;

    -- ── S071: ticket-template loop (S1 confirm-with-code · S2 expired) ──────────
    -- PER-TICKET, not coalesced: each row is one ticket, because each ticket has
    -- its own admission code. total_amount_ugx is 0 (NOT NULL column; these
    -- templates state no money — S2 deliberately shows no amount-to-pay).
    -- owner_id: taken from the payload for the confirm events (the money/claim fn
    -- wrote it); joined from public.ticket for PaymentIntentExpired, whose payload
    -- has no owner_id. Either way it is SERVER-DERIVED — never caller input.
    FOR v_rec IN
        SELECT
            de.owner_id,
            de.gathering_id,
            de.event_type,
            de.subject_ticket_id,
            de.template_key
          FROM (
                SELECT
                    (e.payload->>'owner_id')::uuid     AS owner_id,
                    (e.payload->>'gathering_id')::uuid AS gathering_id,
                    e.event_type                       AS event_type,
                    (e.payload->>'ticket_id')::uuid    AS subject_ticket_id,
                    'ticket_confirm_code_sms_v1'       AS template_key,
                    e.recorded_at                      AS recorded_at
                  FROM public.domain_events e
                 WHERE e.event_type = ANY (c_confirm_event_types)
                   AND e.recorded_at >= c_ticket_template_epoch
                   AND e.payload ? 'owner_id'
                   AND e.payload ? 'gathering_id'
                   AND e.payload ? 'ticket_id'
                   -- Only the two holder-facing provenances. A vendor credential
                   -- or a migration/comp issue is NOT an attendee admission SMS.
                   AND (e.payload->>'provenance_origin') IN ('purchase','free_claim')

                 UNION ALL

                SELECT
                    t.owner_id                         AS owner_id,
                    (e.payload->>'gathering_id')::uuid AS gathering_id,
                    e.event_type                       AS event_type,
                    (e.payload->>'ticket_id')::uuid    AS subject_ticket_id,
                    'payment_expired_sms_v1'           AS template_key,
                    e.recorded_at                      AS recorded_at
                  FROM public.domain_events e
                  JOIN public.ticket t
                    ON t.id = (e.payload->>'ticket_id')::uuid
                 WHERE e.event_type = ANY (c_expiry_event_types)
                   AND e.recorded_at >= c_ticket_template_epoch
                   AND e.payload ? 'gathering_id'
                   AND e.payload ? 'ticket_id'
                   AND t.owner_id IS NOT NULL
               ) de
         WHERE de.owner_id IS NOT NULL
           AND NOT EXISTS (
                 SELECT 1
                   FROM public.notification_dispatch nd
                  WHERE nd.owner_id          = de.owner_id
                    AND nd.gathering_id      = de.gathering_id
                    AND nd.event_type        = de.event_type
                    AND nd.channel           = 'sms'
                    AND nd.subject_ticket_id = de.subject_ticket_id
               )
         ORDER BY de.recorded_at
         LIMIT c_limit_n
    LOOP
        INSERT INTO public.notification_dispatch (
            owner_id, gathering_id, event_type, template_key, channel, state,
            ticket_count, total_amount_ugx, representative_ticket_id,
            subject_ticket_id
        )
        VALUES (
            v_rec.owner_id, v_rec.gathering_id, v_rec.event_type,
            v_rec.template_key, 'sms', 'PENDING',
            1, 0, v_rec.subject_ticket_id,
            v_rec.subject_ticket_id
        )
        ON CONFLICT ON CONSTRAINT notification_dispatch_grain_uniq DO NOTHING
        RETURNING id INTO v_dispatch_id;

        IF v_dispatch_id IS NOT NULL THEN
            -- Handle-only payload: no PII, no code, no phone (CONCEPT §2/§7). The
            -- admission code NEVER touches the queue — the consumer re-derives it
            -- through sms_dispatch_claim, by id.
            PERFORM pgmq.send('notify_sms', jsonb_build_object('dispatch_id', v_dispatch_id));
            v_enqueued := v_enqueued + 1;
        END IF;
    END LOOP;

    RETURN v_enqueued;
END;
$function$

