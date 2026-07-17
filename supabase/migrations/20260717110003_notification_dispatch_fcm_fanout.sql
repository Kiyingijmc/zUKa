-- Migration: notification_dispatch_fcm_fanout
-- Session: S049 (outbox-fcm-notification-worker-pgmq-consumer).
-- Capability: turn the single-channel (SMS) dispatch ledger into a dual-channel
--   one by (a) widening the grain to include `channel`, (b) admitting a NO_TOKEN
--   terminal state, and (c) extending drain_notification_dispatch() to mint a
--   second channel='fcm' dispatch row + enqueue notify_fcm per refund grain.
--   domain_events stays READ-ONLY (ADR-015 — not one byte changes). The money fn
--   is untouched.
-- DRL target: 0.
--
-- ── TRAP-9 BYTE-PRESERVATION (§4a — derived from the LIVE function) ──────────────
--   The new drain body was derived from pg_get_functiondef() of the LIVE
--   drain_notification_dispatch (md5(prosrc)=befa9c25c13093b0fd8e25f2e25d927d at
--   build time), NOT from the S033 migration file. The ONLY intended hunks are:
--     (1) a new local v_fcm_dispatch_id;
--     (2) the SMS ON CONFLICT target widened 3→4 cols to match the new grain
--         constraint — dedupe semantics are IDENTICAL (one sms row per grain);
--     (3) the fcm hunk: a token-gated INSERT of the channel='fcm' twin + a
--         pgmq.send('notify_fcm', {dispatch_id}).
--   Nothing else changes. v_enqueued still counts GRAINS newly dispatched (the sms
--   row is the per-grain sentinel), so the S033 s028 suite's drain-return
--   assertions ([12] 105→100, [18] 1/0) stay green. A live-before vs live-after
--   diff is run at build time (see the s049 hand-off) to prove only these hunks.
--
-- ── WHY THE FCM ROW IS TOKEN-GATED (design ruling) ──────────────────────────────
--   The fcm twin is minted ONLY when the owner has a registered device token. An
--   owner with no token would yield a guaranteed NO_TOKEN row and a wasted queue
--   message, so we skip minting it — the parallel to send-sms's reachability, but
--   checked at drain because token-presence is a cheap LOCAL read (unlike the MoMo
--   phone, which needs a PSP call and is therefore resolved at send). Consequence
--   (accepted, mirrors the s028[18] straggler ruling): a token registered AFTER a
--   grain was first drained is not retroactively pushed — my_tickets + the sms
--   already cover that buyer. This gate is ALSO what keeps s028 byte-for-byte
--   green: its seed persons hold no device tokens, so the ledger gains no fcm row
--   on the SMS suite's grains.
--
-- Authority: 20260714100002 (the LIVE drain this extends) · CONCEPT §2/§7/§8 (the
--   channel reuse seam) · ADR-015 (append-only; domain_events read-only) · trap 9.
-- Forward-only. No rollback migration.

-- ── (A) Widen the grain to (owner, gathering, event, channel) ────────────────────
-- The dedupe key must now separate the sms and fcm rows for one grain. Existing
-- rows are all channel='sms' and grain-distinct, so the wider constraint is
-- satisfied by any data the narrower one allowed (safe, forward-only).
ALTER TABLE public.notification_dispatch
    DROP CONSTRAINT notification_dispatch_grain_uniq;
ALTER TABLE public.notification_dispatch
    ADD  CONSTRAINT notification_dispatch_grain_uniq
         UNIQUE (owner_id, gathering_id, event_type, channel);

-- ── (B) Admit the NO_TOKEN terminal state (the fcm twin of NO_PHONE) ─────────────
ALTER TABLE public.notification_dispatch
    DROP CONSTRAINT notification_dispatch_state_check;
ALTER TABLE public.notification_dispatch
    ADD  CONSTRAINT notification_dispatch_state_check
         CHECK (state IN ('PENDING','SENDING','SENT','NO_PHONE','NO_TOKEN','DEAD'));

-- ── (C) drain fan-out — SMS row (unchanged) + token-gated FCM twin ───────────────
CREATE OR REPLACE FUNCTION public.drain_notification_dispatch()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pgmq
AS $$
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
$$;

-- Re-assert drain least-privilege. CREATE OR REPLACE PRESERVES the prior ACL, so a
-- clean apply keeps the S033 owner-only posture — but the local DB is known to
-- drift a PUBLIC EXECUTE grant back in out-of-band, so re-REVOKE explicitly to keep
-- this migration drift-proof and self-consistent. drain stays owner-only: pg_cron
-- runs it as the job owner (postgres); no client/service grant (proven by s028[11]
-- + s049). trap 1.
REVOKE EXECUTE ON FUNCTION public.drain_notification_dispatch() FROM PUBLIC, anon, authenticated, service_role;
