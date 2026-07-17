-- Migration: fn_fcm_pipeline
-- Session: S049 (outbox-fcm-notification-worker-pgmq-consumer).
-- Capability: the SECURITY DEFINER worker functions the send-fcm Edge consumer
--   uses to claim/transition a channel='fcm' dispatch and touch the notify_fcm
--   queue WITHOUT any direct table/queue grant — the FCM twin of the send-sms
--   set (20260714100002). Mirrors the SMS state machine; the ONE substantive
--   difference is that the claim resolves the owner's registered DEVICE TOKENS
--   (from person_device_token, in-DB) rather than re-deriving a phone from a PSP.
-- DRL target: 0.
--
-- ── SECURITY MODEL (schema_change gate — zuka-security review) ───────────────────
--   * Every function is SECURITY DEFINER (owner postgres) so the deny-all on
--     notification_dispatch + notify_fcm holds for all callers; these bodies are
--     the ONLY code that touches those objects, and they read person_device_token
--     as the definer-owner (its owner-only RLS never grants service_role).
--   * Auto-grant trap 1: each fn is REVOKEd FROM PUBLIC/anon/authenticated; only
--     the Edge-invoked surface is GRANTed to service_role. The drain is untouched
--     here (it stays owner-only). Proven via has_function_privilege in s049.
--   * UNTRUSTED INPUT: fcm_dispatch_claim re-fetches the ledger row BY ID and
--     sends only when event_type is on the one-value allowlist, channel='fcm', and
--     state='PENDING'. PENDING→SENDING is the redelivery no-op guard. An
--     unknown/spoofed/replayed/non-fcm/non-PENDING id → claimable=false, no state
--     change. The device tokens are resolved server-side from person_device_token
--     (never from the queue/caller).
--   * ZERO PII ELSEWHERE: the tokens leave the DB only to the trusted service_role
--     Edge function (the address, like the resolved phone). last_status_code holds
--     a SCRUBBED numeric code only — never a provider body.
--
-- Authority: 20260714100002 (the sms twin) · CONCEPT §2/§3/§8 · trap 1/2/9.
-- Forward-only. No rollback migration.

-- ── (1) claim: atomic PENDING→SENDING + server-side token resolution ─────────────
-- The consumer passes an UNTRUSTED dispatch_id from the queue. This is the trust
-- boundary: re-fetch, enforce allowlist + channel='fcm' + PENDING, resolve the
-- owner's live device tokens + gathering name, flip to SENDING. Returns
-- claimable=false (no state change) for unknown / non-allowlisted / non-fcm /
-- non-PENDING rows so a redelivery acks + skips with no double-send. device_tokens
-- may be an empty array (all tokens deleted since drain) → the worker marks
-- NO_TOKEN (the fcm twin of NO_PHONE).
CREATE OR REPLACE FUNCTION public.fcm_dispatch_claim(p_dispatch_id UUID)
RETURNS TABLE (
    claimable        BOOLEAN,
    device_tokens    TEXT[],
    total_amount_ugx BIGINT,
    ticket_count     INTEGER,
    gathering_name   TEXT,
    template_key     TEXT,
    owner_id         UUID,
    gathering_id     UUID,
    event_type       TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    c_allowed CONSTANT TEXT[] := ARRAY['PaidTicketRefundQueued'];
    v_nd      public.notification_dispatch%ROWTYPE;
    v_tokens  TEXT[];
    v_gname   TEXT;
BEGIN
    SELECT * INTO v_nd
      FROM public.notification_dispatch nd
     WHERE nd.id = p_dispatch_id
     FOR UPDATE;

    -- Unknown id (spoofed/stale handle), wrong event type, wrong channel, or not
    -- PENDING (already claimed / terminal) → not claimable. No state change.
    IF NOT FOUND
       OR NOT (v_nd.event_type = ANY (c_allowed))
       OR v_nd.channel <> 'fcm'
       OR v_nd.state <> 'PENDING' THEN
        RETURN QUERY SELECT false, NULL::text[], NULL::bigint, NULL::integer,
                            NULL::text, NULL::text, NULL::uuid, NULL::uuid, NULL::text;
        RETURN;
    END IF;

    -- Resolve the owner's live device tokens (the address — never from the queue).
    SELECT array_agg(pdt.fcm_token ORDER BY pdt.last_seen_at DESC)
      INTO v_tokens
      FROM public.person_device_token pdt
     WHERE pdt.person_id = v_nd.owner_id;

    SELECT g.title INTO v_gname
      FROM public.gathering g
     WHERE g.id = v_nd.gathering_id;

    UPDATE public.notification_dispatch
       SET state           = 'SENDING',
           attempt_count   = attempt_count + 1,
           last_attempt_at = now()
     WHERE id = p_dispatch_id;

    RETURN QUERY SELECT true, coalesce(v_tokens, ARRAY[]::text[]),
                        v_nd.total_amount_ugx, v_nd.ticket_count, v_gname,
                        v_nd.template_key, v_nd.owner_id, v_nd.gathering_id,
                        v_nd.event_type;
END;
$$;

-- ── (2) terminal/transition marks (each guards state='SENDING' → idempotent) ─────
CREATE OR REPLACE FUNCTION public.fcm_dispatch_mark_sent(p_dispatch_id UUID, p_provider_message_id TEXT)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_state TEXT;
BEGIN
    UPDATE public.notification_dispatch
       SET state           = 'SENT',
           at_message_id   = p_provider_message_id,  -- non-PII correlator (reuses
                                                      -- the generic provider-msg-id col)
           last_attempt_at = now()
     WHERE id = p_dispatch_id AND state = 'SENDING'
     RETURNING state INTO v_state;
    RETURN v_state;
END;
$$;

-- The fcm twin of mark_no_phone: no reachable device → terminal NO_TOKEN.
CREATE OR REPLACE FUNCTION public.fcm_dispatch_mark_no_token(p_dispatch_id UUID)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_state TEXT;
BEGIN
    UPDATE public.notification_dispatch
       SET state           = 'NO_TOKEN',   -- terminal; passive my_tickets covers it
           last_attempt_at = now()
     WHERE id = p_dispatch_id AND state = 'SENDING'
     RETURNING state INTO v_state;
    RETURN v_state;
END;
$$;

-- Transient FCM failure: back to PENDING for a bounded retry, or DEAD at the cap.
-- Records a SCRUBBED numeric status code ONLY — never a provider body.
CREATE OR REPLACE FUNCTION public.fcm_dispatch_mark_failed(p_dispatch_id UUID, p_status_code INTEGER)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    c_max_attempts CONSTANT INTEGER := 3;
    v_attempts     INTEGER;
    v_new_state    TEXT;
BEGIN
    SELECT attempt_count INTO v_attempts
      FROM public.notification_dispatch
     WHERE id = p_dispatch_id AND state = 'SENDING';
    IF NOT FOUND THEN
        RETURN NULL;   -- not in SENDING → no-op (guard held)
    END IF;

    IF v_attempts >= c_max_attempts THEN
        v_new_state := 'DEAD';
    ELSE
        v_new_state := 'PENDING';
    END IF;

    UPDATE public.notification_dispatch
       SET state            = v_new_state,
           last_status_code = p_status_code::smallint,
           last_attempt_at  = now()
     WHERE id = p_dispatch_id;

    RETURN v_new_state;
END;
$$;

-- ── (3) pgmq wrappers (least-privilege access to the locked notify_fcm queue) ────
CREATE OR REPLACE FUNCTION public.fcm_queue_read(p_qty INTEGER)
RETURNS TABLE (msg_id BIGINT, message JSONB)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pgmq
AS $$
DECLARE
    c_vt_seconds CONSTANT INTEGER := 60;  -- visibility timeout: at-least-once
BEGIN
    RETURN QUERY
        SELECT r.msg_id, r.message
          FROM pgmq.read('notify_fcm', c_vt_seconds, p_qty) r;
END;
$$;

CREATE OR REPLACE FUNCTION public.fcm_queue_delete(p_msg_id BIGINT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pgmq
AS $$
BEGIN
    RETURN pgmq.delete('notify_fcm', p_msg_id);
END;
$$;

-- ── Grants (trap 1: revoke the auto-grant, then grant the minimum) ───────────────
-- Edge-invoked (service_role) surface only; anon/authenticated denied everywhere.
REVOKE EXECUTE ON FUNCTION public.fcm_dispatch_claim(UUID)                  FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fcm_dispatch_mark_sent(UUID, TEXT)        FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fcm_dispatch_mark_no_token(UUID)          FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fcm_dispatch_mark_failed(UUID, INTEGER)   FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fcm_queue_read(INTEGER)                   FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fcm_queue_delete(BIGINT)                  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.fcm_dispatch_claim(UUID)                   TO service_role;
GRANT EXECUTE ON FUNCTION public.fcm_dispatch_mark_sent(UUID, TEXT)         TO service_role;
GRANT EXECUTE ON FUNCTION public.fcm_dispatch_mark_no_token(UUID)           TO service_role;
GRANT EXECUTE ON FUNCTION public.fcm_dispatch_mark_failed(UUID, INTEGER)    TO service_role;
GRANT EXECUTE ON FUNCTION public.fcm_queue_read(INTEGER)                    TO service_role;
GRANT EXECUTE ON FUNCTION public.fcm_queue_delete(BIGINT)                   TO service_role;
