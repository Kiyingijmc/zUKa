-- Migration: fn_notification_pipeline
-- Session: S033 (refund-queued-buyer-sms-notification).
-- Capability: the SECURITY DEFINER functions that (a) drain the immutable event
--   store into the notification_dispatch ledger + enqueue work, and (b) let the
--   send-sms Edge consumer claim/transition a dispatch and touch the pgmq queue
--   WITHOUT any direct table/queue grant. domain_events is READ-ONLY here — the
--   money function is a pure upstream producer (ADR-015; not one byte changes).
-- DRL target: 0.
--
-- SECURITY MODEL (zuka-security fold-ins):
--   * Every function is SECURITY DEFINER (owner postgres) so the deny-all on
--     notification_dispatch + pgmq holds for all callers; the function bodies are
--     the ONLY code that touches those objects.
--   * Auto-grant trap 1: Supabase grants EXECUTE to anon/authenticated on new
--     public functions. Each function below is REVOKEd from PUBLIC/anon/
--     authenticated; only the Edge-invoked ones are GRANTed to service_role. The
--     drain is NOT granted to service_role (least-privilege — it runs under
--     pg_cron as the job owner, postgres). Proven via has_function_privilege.
--   * UNTRUSTED INPUT: sms_dispatch_claim re-fetches the ledger row BY ID and
--     re-derives flw_transaction_id from the money-fn-written domain_events row —
--     NEVER from the queue/caller. It sends only when state = PENDING and
--     event_type is on the one-value allowlist. PENDING→SENDING is the guard that
--     makes a redelivery a no-op.
--
-- Authority: CONCEPT_NotificationPipeline.md §2/§3/§8 · ADR-014/ADR-015 · trap 1.
-- Forward-only. No rollback migration.

-- ── (1) drain: event store → ledger + queue ─────────────────────────────────
-- Scans domain_events for un-dispatched PaidTicketRefundQueued rows, coalesces
-- them per (owner_id, gathering_id) aggregating COUNT + SUM(amount_ugx), INSERTs
-- one ledger row per grain (ON CONFLICT DO NOTHING = dedupe), and enqueues the
-- dispatch handle. LIMIT N is enforced IN this function (MED fold-in). Events are
-- READ-only — no UPDATE/DELETE against domain_events anywhere.
--
-- CONTRACT — owner_id = BUYER/refund-recipient (zuka-security fold-in, verified):
--   The PaidTicketRefundQueued payload's owner_id is written by the money fn as
--   ticket.owner_id (confirm_ticket_payment locates the ticket by tx_ref, then
--   emits with owner_id := v_owner_id := ticket.owner_id — see
--   20260714090000_fn_confirm_ticket_payment_inflight_gathering_terminal_guard.sql
--   line 383). ticket.owner_id is the PURCHASER (my_tickets scopes by
--   owner_id = auth.uid()); the organiser is gathering.organiser_id, a DIFFERENT
--   field never used here. The refund SMS is sent to the MoMo behind owner_id's
--   FLW transaction, so this identity is load-bearing: owner_id is the person
--   OWED the refund, never the organiser.
--
-- INTENDED ONE-SMS-PER-GRAIN (founder-ruled 2026-07-14, DOCUMENT + PIN):
--   Exactly one SMS per (owner_id, gathering_id, event_type) grain. The NOT EXISTS
--   guard + ON CONFLICT DO NOTHING mean a refund event that COMMITS after the
--   grain's dispatch already exists is intentionally NOT re-notified — a straggler
--   (e.g. a slow multi-ticket confirm landing after the first drain) is covered by
--   the passive my_tickets surface, which is the system of record for what a buyer
--   is owed. Consequence by design: the coalesced ticket_count/total_amount_ugx is
--   a snapshot at first-drain time and may be ≤ the eventual true refund total; it
--   NEVER overstates. Under-count-once is the deliberate trade vs. a duplicate SMS.
--   (Pinned by s028 assertion [18].)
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
        ON CONFLICT (owner_id, gathering_id, event_type) DO NOTHING
        RETURNING id INTO v_dispatch_id;

        IF v_dispatch_id IS NOT NULL THEN
            -- Handle-only payload: no PII, no amount, no tx (CONCEPT §2/§7).
            PERFORM pgmq.send('notify_sms', jsonb_build_object('dispatch_id', v_dispatch_id));
            v_enqueued := v_enqueued + 1;
        END IF;
    END LOOP;

    RETURN v_enqueued;
END;
$$;

-- ── (2) claim: atomic PENDING→SENDING + server-side re-derivation ────────────
-- The consumer passes an UNTRUSTED dispatch_id from the queue. This function is
-- the trust boundary: it re-fetches the ledger row, enforces the allowlist +
-- PENDING guard, re-derives flw_transaction_id from the money-fn-written event
-- (NEVER from caller input), returns the gathering name + coalesced aggregates,
-- and flips the row to SENDING. Returns claimable=false for an unknown id, a
-- non-allowlisted event_type, or a non-PENDING (already-claimed/terminal) row —
-- so a redelivery acks + skips with no double-send.
CREATE OR REPLACE FUNCTION public.sms_dispatch_claim(p_dispatch_id UUID)
RETURNS TABLE (
    claimable          BOOLEAN,
    flw_transaction_id TEXT,
    total_amount_ugx   BIGINT,
    ticket_count       INTEGER,
    gathering_name     TEXT,
    template_key       TEXT,
    owner_id           UUID,
    gathering_id       UUID,
    event_type         TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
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
$$;

-- ── (3) terminal/transition marks ───────────────────────────────────────────
-- Each guards state = 'SENDING' so it is idempotent and a redelivery can never
-- double-count or double-send. They return the new state (NULL if the guard did
-- not match — the caller then knows the row was not in SENDING).
CREATE OR REPLACE FUNCTION public.sms_dispatch_mark_sent(p_dispatch_id UUID, p_at_message_id TEXT)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_state TEXT;
BEGIN
    UPDATE public.notification_dispatch
       SET state           = 'SENT',
           at_message_id   = p_at_message_id,   -- non-PII correlator only
           last_attempt_at = now()
     WHERE id = p_dispatch_id AND state = 'SENDING'
     RETURNING state INTO v_state;
    RETURN v_state;
END;
$$;

CREATE OR REPLACE FUNCTION public.sms_dispatch_mark_no_phone(p_dispatch_id UUID)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_state TEXT;
BEGIN
    UPDATE public.notification_dispatch
       SET state           = 'NO_PHONE',   -- terminal; passive my_tickets covers it
           last_attempt_at = now()
     WHERE id = p_dispatch_id AND state = 'SENDING'
     RETURNING state INTO v_state;
    RETURN v_state;
END;
$$;

-- Transient AT failure: back to PENDING for a bounded retry, or DEAD at the cap.
-- Records a SCRUBBED numeric status code ONLY — never a provider body/free text
-- (zuka-security C1/C2, zero PII in columns).
CREATE OR REPLACE FUNCTION public.sms_dispatch_mark_failed(p_dispatch_id UUID, p_status_code INTEGER)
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

-- ── (4) pgmq wrappers (least-privilege access to the locked queue) ──────────
CREATE OR REPLACE FUNCTION public.sms_queue_read(p_qty INTEGER)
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
          FROM pgmq.read('notify_sms', c_vt_seconds, p_qty) r;
END;
$$;

CREATE OR REPLACE FUNCTION public.sms_queue_delete(p_msg_id BIGINT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pgmq
AS $$
BEGIN
    RETURN pgmq.delete('notify_sms', p_msg_id);
END;
$$;

-- ── Grants (trap 1: revoke the auto-grant, then grant the minimum) ──────────
-- Drain: cron runs it as the job owner (postgres) — no client/service grant.
REVOKE EXECUTE ON FUNCTION public.drain_notification_dispatch()             FROM PUBLIC, anon, authenticated;

-- Edge-invoked (service_role) surface only.
REVOKE EXECUTE ON FUNCTION public.sms_dispatch_claim(UUID)                  FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.sms_dispatch_mark_sent(UUID, TEXT)        FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.sms_dispatch_mark_no_phone(UUID)          FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.sms_dispatch_mark_failed(UUID, INTEGER)   FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.sms_queue_read(INTEGER)                   FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.sms_queue_delete(BIGINT)                  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.sms_dispatch_claim(UUID)                   TO service_role;
GRANT EXECUTE ON FUNCTION public.sms_dispatch_mark_sent(UUID, TEXT)         TO service_role;
GRANT EXECUTE ON FUNCTION public.sms_dispatch_mark_no_phone(UUID)           TO service_role;
GRANT EXECUTE ON FUNCTION public.sms_dispatch_mark_failed(UUID, INTEGER)    TO service_role;
GRANT EXECUTE ON FUNCTION public.sms_queue_read(INTEGER)                    TO service_role;
GRANT EXECUTE ON FUNCTION public.sms_queue_delete(BIGINT)                   TO service_role;
