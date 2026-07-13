-- Migration: fn_mark_ticket_refund_executed
-- Session: S030 (settlement-webhook-expired-recovery) — NEW SCOPE ruling
--          (founder, plan-gate 2026-07-13): "the queue needs a disciplined
--          dequeue".
-- Parent: 20260713100001_fn_confirm_ticket_payment_expired_recovery.sql
--
-- WHY: S030 creates REFUND_QUEUED but nothing wrote REFUNDED before this
-- migration (only the CHECK value existed). Without a disciplined dequeue, the
-- legal refund SLA could only be honoured by a raw service_role UPDATE, which
-- bypasses the Event Store — an ADR-015 violation by runbook. This RPC is the
-- ONLY sanctioned REFUND_QUEUED → REFUNDED transition.
--
-- ADR-014 INTACT: the human decides the refund and EXECUTES it on Flutterwave
-- (dashboard/API — outside ZUKA); this RPC only RECORDS that execution, with
-- the PSP refund reference as evidence. No funds move through ZUKA; no
-- automated refund path exists (wallet frozen, NPS Act 2020 posture).
--
-- NO capacity touch (founder-ruled legal fold-in): the ticket's slot was
-- released at the expiry sweep (20260702100000:92-96) and was never re-taken
-- on the queue path — decrementing here would double-release and corrupt
-- tickets_sold.
--
-- Semantics:
--   REFUND_QUEUED → REFUNDED, emits TicketRefundExecuted v1 (Vol 14 Ch15,
--     registered same-commit) as the LAST mutation (trap 3).
--   REFUNDED       → idempotent no-op (already_refunded = true) — a double
--     record of the same human action must not alert.
--   anything else  → fail-loud: this RPC never invents a refund obligation.
--
-- Posture: SECURITY DEFINER, REVOKE PUBLIC/anon/authenticated + GRANT
--   service_role only (trap 1; effective ACL asserted in s027). No client
--   role can mark its own money refunded. No auth.uid(): the GRANT boundary
--   is the identity binding (S007/S018 reasoning; trap 2 by construction).
--
-- Authority: S030 plan-gate rulings (founder 2026-07-13) · ADR-014 · ADR-015 ·
--   zuka-legal S030 F1 (the payable must be dischargeable, tracked, and
--   evidenced) · API laws 1, 5, 7.
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.mark_ticket_refund_executed(
    p_ticket_id  UUID,
    p_refund_ref TEXT
)
RETURNS TABLE (
    ticket_id        UUID,
    status           TEXT,
    already_refunded BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_status       TEXT;
    v_ticket_ref   TEXT;
    v_gathering_id UUID;
    v_owner_id     UUID;
    v_tier_id      UUID;
    v_tx_ref       TEXT;
    v_price_ugx    BIGINT;
    v_now          TIMESTAMPTZ := now();
BEGIN
    IF p_refund_ref IS NULL OR btrim(p_refund_ref) = '' THEN
        RAISE EXCEPTION 'Recording a refund requires the PSP refund reference (evidence of the human-executed refund)'
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT t.status, t.ticket_ref, t.gathering_id, t.owner_id,
           (t.attributes->>'tier_id')::uuid, t.attributes->>'tx_ref', t.price_ugx
      INTO v_status, v_ticket_ref, v_gathering_id, v_owner_id,
           v_tier_id, v_tx_ref, v_price_ugx
      FROM public.ticket t
     WHERE t.id = p_ticket_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ticket % not found', p_ticket_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_status = 'REFUNDED' THEN
        -- Idempotent: the refund was already recorded.
        RETURN QUERY SELECT p_ticket_id, v_status, true;
        RETURN;
    END IF;

    IF v_status <> 'REFUND_QUEUED' THEN
        RAISE EXCEPTION 'Ticket % is in status % — only REFUND_QUEUED can be marked refund-executed (this RPC never invents a refund obligation)',
            p_ticket_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.ticket
       SET status  = 'REFUNDED',
           version = version + 1
     WHERE id = p_ticket_id;

    -- NO gathering_tier touch — see header. Event LAST (trap 3); payload
    -- by-reference only, evidencing the discharge of the queued payable.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket', p_ticket_id, 'TicketRefundExecuted', 1,
        jsonb_build_object(
            'ticket_id', p_ticket_id, 'ticket_ref', v_ticket_ref,
            'gathering_id', v_gathering_id, 'owner_id', v_owner_id,
            'tier_id', v_tier_id, 'tx_ref', v_tx_ref,
            'amount_ugx', v_price_ugx,
            'refund_ref', p_refund_ref,
            'executed_at', v_now
        ),
        jsonb_build_object('source', 'rpc:mark_ticket_refund_executed', 'version', 1),
        NULL
    );

    RETURN QUERY SELECT p_ticket_id, 'REFUNDED'::text, false;
END;
$$;

-- Trap 1: fresh auto-grant surface. A buyer must never mark their own money
-- refunded; a vendor/organiser must never discharge ZUKA's payable.
REVOKE EXECUTE ON FUNCTION public.mark_ticket_refund_executed(UUID, TEXT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mark_ticket_refund_executed(UUID, TEXT)
    TO service_role;
