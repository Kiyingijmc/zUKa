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

CREATE OR REPLACE FUNCTION public.sms_dispatch_claim(p_dispatch_id uuid)
 RETURNS TABLE(claimable boolean, flw_transaction_id text, total_amount_ugx bigint, ticket_count integer, gathering_name text, template_key text, owner_id uuid, gathering_id uuid, event_type text, recipient_phone text, admission_code text, gathering_when text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    -- S071: the allowlist widens from one value to four. It is still an
    -- ALLOWLIST, not a framework — an event type absent from this array can
    -- never be claimed, so a stray/spoofed dispatch row sends nothing.
    c_allowed CONSTANT TEXT[] := ARRAY[
        'PaidTicketRefundQueued',
        'TicketPurchased',
        'TicketClaimed',
        'PaymentIntentExpired'
    ];
    v_nd      public.notification_dispatch%ROWTYPE;
    v_flw     TEXT;
    v_gname   TEXT;
    v_gwhen   TEXT;
    v_phone   TEXT;
    v_code    TEXT;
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
                            NULL::text, NULL::text, NULL::uuid, NULL::uuid, NULL::text,
                            NULL::text, NULL::text, NULL::text;
        RETURN;
    END IF;

    IF v_nd.template_key = 'refund_queued_sms_v1' THEN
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
    ELSE
        -- ── §12.3 RECIPIENT BOUNDARY (S1/S2) ────────────────────────────────────
        -- The recipient is the HOLDER'S OWN registered number, resolved here from
        -- the ledger's owner_id — which the drain wrote from the event payload
        -- authored by the money/claim function. p_dispatch_id is the ONLY input,
        -- and it selects a row; it cannot supply a number. NULL phone → the
        -- consumer marks NO_PHONE and sends nothing.
        SELECT p.phone_e164 INTO v_phone
          FROM public.person p
         WHERE p.id = v_nd.owner_id;

        -- The admission code is re-derived BY ID at claim time and never stored in
        -- the ledger, never put on the queue, never written to domain_events.
        -- ticket_ref (not qr_token) is the code: it is the typed/spoken gate
        -- fallback (LIVING_DOC §12.3 "ticket_ref is a typed gate fallback"),
        -- whereas qr_token ROTATES on the ISSUED transition (S012) and would go
        -- stale in an SMS the moment it was sent.
        -- S2 carries NO credential by design, so the code is resolved for the
        -- confirm templates only.
        IF v_nd.event_type IN ('TicketPurchased','TicketClaimed') THEN
            SELECT t.ticket_ref INTO v_code
              FROM public.ticket t
             WHERE t.id = v_nd.subject_ticket_id
               -- Belt-and-braces: only a ticket that is genuinely the holder's and
               -- genuinely live may yield a code. A revoked/refunded/expired
               -- ticket sends no credential even if its dispatch row survived.
               AND t.owner_id = v_nd.owner_id
               AND t.status IN ('ISSUED','CHECKED_IN');
        END IF;
    END IF;

    -- Gathering name + local start time. The time string is rendered HERE, in
    -- Postgres, in Africa/Kampala — so the one timezone truth lives in the DB and
    -- is provable in the pgTAP layer (the Deno tests are unexecuted on this box
    -- and in CI, so the enforceable teeth must be here). GSM-7 by construction.
    SELECT g.title,
           to_char(g.starts_at AT TIME ZONE 'Africa/Kampala', 'Dy DD Mon HH24:MI')
      INTO v_gname, v_gwhen
      FROM public.gathering g
     WHERE g.id = v_nd.gathering_id;

    UPDATE public.notification_dispatch
       SET state         = 'SENDING',
           attempt_count = attempt_count + 1,
           last_attempt_at = now()
     WHERE id = p_dispatch_id;

    RETURN QUERY SELECT true, v_flw, v_nd.total_amount_ugx, v_nd.ticket_count,
                        v_gname, v_nd.template_key, v_nd.owner_id,
                        v_nd.gathering_id, v_nd.event_type,
                        v_phone, v_code, v_gwhen;
END;
$function$

