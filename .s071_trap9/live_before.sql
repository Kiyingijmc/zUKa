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
        ON CONFLICT (owner_id, gathering_id, event_type, channel) DO NOTHING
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
            ON CONFLICT (owner_id, gathering_id, event_type, channel) DO NOTHING
            RETURNING id INTO v_fcm_dispatch_id;

            IF v_fcm_dispatch_id IS NOT NULL THEN
                -- Handle-only payload: no PII, no token, no amount (CONCEPT §2/§7).
                PERFORM pgmq.send('notify_fcm', jsonb_build_object('dispatch_id', v_fcm_dispatch_id));
            END IF;
        END IF;
    END LOOP;

    RETURN v_enqueued;
END;
$function$

CREATE OR REPLACE FUNCTION public.sms_dispatch_claim(p_dispatch_id uuid)
 RETURNS TABLE(claimable boolean, flw_transaction_id text, total_amount_ugx bigint, ticket_count integer, gathering_name text, template_key text, owner_id uuid, gathering_id uuid, event_type text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    c_allowed CONSTANT TEXT[] := ARRAY['PaidTicketRefundQueued'];
    v_nd      public.notification_dispatch%ROWTYPE;
    v_flw     TEXT;
    v_gname   TEXT;
BEGIN
    SELECT * INTO v_nd
      FROM public.notification_dispatch nd
     WHERE nd.id = p_dispatch_id
     FOR UPDATE;

    -- Unknown id (spoofed/stale queue handle), wrong event type, or not PENDING
    -- (already claimed or terminal) → not claimable. No state change.
    IF NOT FOUND
       OR NOT (v_nd.event_type = ANY (c_allowed))
       OR v_nd.state <> 'PENDING' THEN
        RETURN QUERY SELECT false, NULL::text, NULL::bigint, NULL::integer,
                            NULL::text, NULL::text, NULL::uuid, NULL::uuid, NULL::text;
        RETURN;
    END IF;

    -- Re-derive the payment reference from the MONEY-FN-WRITTEN event — the only
    -- trusted source of flw_transaction_id (zuka-security CRITICAL). Any of the
    -- coalesced buyer×gathering refund events carries the same buyer's MoMo tx;
    -- the most recent is a fine representative for phone resolution.
    SELECT (de.payload->>'flw_transaction_id')
      INTO v_flw
      FROM public.domain_events de
     WHERE de.event_type = 'PaidTicketRefundQueued'
       AND (de.payload->>'owner_id')::uuid     = v_nd.owner_id
       AND (de.payload->>'gathering_id')::uuid = v_nd.gathering_id
     ORDER BY de.recorded_at DESC
     LIMIT 1;

    SELECT g.title INTO v_gname
      FROM public.gathering g
     WHERE g.id = v_nd.gathering_id;

    UPDATE public.notification_dispatch
       SET state         = 'SENDING',
           attempt_count = attempt_count + 1,
           last_attempt_at = now()
     WHERE id = p_dispatch_id;

    RETURN QUERY SELECT true, v_flw, v_nd.total_amount_ugx, v_nd.ticket_count,
                        v_gname, v_nd.template_key, v_nd.owner_id,
                        v_nd.gathering_id, v_nd.event_type;
END;
$function$

