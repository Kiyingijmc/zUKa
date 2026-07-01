-- Migration: fn_confirm_ticket_payment
-- Session: S007 (payments-flutterwave)
-- Parent: 20260630180001_fn_initiate_ticket_purchase.sql
--
-- Capability: The ONLY path that transitions a ticket PAYMENT_PENDING → ISSUED
--             or → FAILED. Called exclusively by the flutterwave-webhook Edge
--             Function, after that function has (a) validated the Flutterwave
--             `verif-hash` signature against the raw request body, and (b)
--             independently re-verified the transaction via Flutterwave's
--             GET /v3/transactions/{id}/verify endpoint (defense-in-depth —
--             never trust a webhook body alone). This RPC does not talk to
--             Flutterwave; it only trusts the caller (the webhook function,
--             running as service_role) to have already done that verification.
-- Authority:  Vol 14 Ch3 (lifecycle: PAYMENT_PENDING → ISSUED / FAILED) ·
--                         Ch10 Rule 2 (payment verified before ticket issued) ·
--                         Ch15 (PaymentIntentVerified, TicketPurchased —
--                         PaymentIntentFailed is used here too; NOT yet in the
--                         Ch15 Master Event Registry — advisory flag, same
--                         non-blocking class as S005 TrustProfileSeeded /
--                         S006 ScannerSessionCreated; add before S008)
--             ADR-015 (append-only Event Store)
--
-- Idempotency: keyed on tx_ref (stored in ticket.attributes at creation).
-- Flutterwave retries failed webhook deliveries 3x at 30-minute intervals and
-- may deliver the same event more than once (per Flutterwave docs). If the
-- ticket is already ISSUED or FAILED, this call is a no-op — returns the
-- current state with already_processed = true, emits no new events.
--
-- Amount/currency mismatch: treated as a integrity failure, not a payment
-- failure. Raises an exception (webhook function surfaces this as a 5xx/log
-- alert) rather than silently transitioning state — a mismatch between what
-- we charged and what Flutterwave confirms is a fraud/bug signal, not a
-- normal "payment declined" outcome.
--
-- Posture: SECURITY DEFINER, SET search_path = public. REVOKE EXECUTE FROM
--          PUBLIC, anon, authenticated — this function must be reachable ONLY
--          by the webhook Edge Function's service_role connection, never by a
--          logged-in buyer directly (a buyer calling this with a fabricated
--          tx_ref + status='successful' would self-issue a free ticket).
--          service_role is expected to retain access by Supabase's role
--          hierarchy (not affected by REVOKE FROM PUBLIC/anon/authenticated);
--          confirmed empirically in S007 verification via
--          has_function_privilege('service_role', ...).
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.confirm_ticket_payment(
    p_tx_ref        TEXT,
    p_flw_tx_id     TEXT,
    p_status        TEXT,      -- 'successful' | 'failed' (Flutterwave v3 data.status values)
    p_amount_ugx    BIGINT,
    p_currency      TEXT
)
RETURNS TABLE (
    ticket_id           UUID,
    status              TEXT,
    already_processed   BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_ticket_id      UUID;
    v_ticket_ref     TEXT;
    v_gathering_id   UUID;
    v_owner_id       UUID;
    v_status         TEXT;
    v_price_ugx      BIGINT;
    v_tier_id        UUID;
    v_now            TIMESTAMPTZ := now();
BEGIN
    IF p_status NOT IN ('successful', 'failed') THEN
        RAISE EXCEPTION 'Unrecognised payment status %', p_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- Locate and lock the ticket by tx_ref (stored at initiate_ticket_purchase).
    SELECT t.id, t.ticket_ref, t.gathering_id, t.owner_id, t.status, t.price_ugx,
           (t.attributes->>'tier_id')::uuid
      INTO v_ticket_id, v_ticket_ref, v_gathering_id, v_owner_id, v_status, v_price_ugx, v_tier_id
      FROM public.ticket t
     WHERE t.attributes->>'tx_ref' = p_tx_ref
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No ticket found for tx_ref %', p_tx_ref
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Idempotency: second delivery for an already-terminal ticket is a no-op.
    IF v_status IN ('ISSUED', 'FAILED') THEN
        RETURN QUERY SELECT v_ticket_id, v_status, true;
        RETURN;
    END IF;

    IF v_status <> 'PAYMENT_PENDING' THEN
        RAISE EXCEPTION 'Ticket % is in status % — confirm_ticket_payment only accepts PAYMENT_PENDING',
            v_ticket_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- Integrity guard: what Flutterwave confirms must match what we charged.
    --
    -- zuka-security finding (S007, HIGH — fixed): this branch previously
    -- INSERTed the PaymentIntentFailed event and then RAISE EXCEPTION'd in the
    -- same transaction — the exception aborted the transaction and rolled the
    -- event back with it, silently destroying the exact fraud signal this
    -- guard exists to preserve. Fixed: no exception. The event commits
    -- normally, the ticket is left PAYMENT_PENDING (unresolved — a mismatch
    -- means money may already be collected; ADR-014 requires a human to act,
    -- not an automated state transition), and the RETURNS TABLE `status`
    -- column signals 'MISMATCH' distinctly from the ticket's own status so the
    -- webhook caller can alert without a SQL exception.
    IF p_currency <> 'UGX' OR p_amount_ugx <> v_price_ugx THEN
        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Ticket', v_ticket_id, 'PaymentIntentFailed', 1,
            jsonb_build_object(
                'ticket_id', v_ticket_id, 'tx_ref', p_tx_ref,
                'reason', 'amount_or_currency_mismatch',
                'expected_amount_ugx', v_price_ugx, 'received_amount', p_amount_ugx,
                'received_currency', p_currency
            ),
            jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 1),
            NULL
        );
        RETURN QUERY SELECT v_ticket_id, 'MISMATCH'::text, false;
        RETURN;
    END IF;

    IF p_status = 'successful' THEN
        UPDATE public.ticket
           SET status     = 'ISSUED',
               issued_at  = v_now,
               version    = version + 1
         WHERE id = v_ticket_id;

        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Ticket', v_ticket_id, 'PaymentIntentVerified', 1,
            jsonb_build_object(
                'ticket_id', v_ticket_id, 'tx_ref', p_tx_ref,
                'flw_transaction_id', p_flw_tx_id,
                'amount_ugx', p_amount_ugx, 'currency', p_currency
            ),
            jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 1),
            NULL
        );

        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Ticket', v_ticket_id, 'TicketPurchased', 1,
            jsonb_build_object(
                'ticket_id', v_ticket_id, 'ticket_ref', v_ticket_ref,
                'gathering_id', v_gathering_id, 'owner_id', v_owner_id,
                'tier_id', v_tier_id, 'price_ugx', v_price_ugx,
                'provenance_origin', 'purchase', 'status', 'ISSUED'
            ),
            jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 1),
            v_owner_id
        );

        RETURN QUERY SELECT v_ticket_id, 'ISSUED'::text, false;
    ELSE
        -- p_status = 'failed': release the reserved capacity slot, mark ticket FAILED.
        UPDATE public.ticket
           SET status  = 'FAILED',
               version = version + 1
         WHERE id = v_ticket_id;

        IF v_tier_id IS NOT NULL THEN
            UPDATE public.gathering_tier
               SET tickets_sold = GREATEST(tickets_sold - 1, 0)
             WHERE id = v_tier_id;
        END IF;

        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Ticket', v_ticket_id, 'PaymentIntentFailed', 1,
            jsonb_build_object(
                'ticket_id', v_ticket_id, 'tx_ref', p_tx_ref,
                'flw_transaction_id', p_flw_tx_id, 'reason', 'flutterwave_status_failed'
            ),
            jsonb_build_object('source', 'rpc:confirm_ticket_payment', 'version', 1),
            NULL
        );

        RETURN QUERY SELECT v_ticket_id, 'FAILED'::text, false;
    END IF;
END;
$$;

-- Webhook-only: never callable by a logged-in buyer (see posture note above).
-- service_role retains access via Supabase's default privileges (confirmed
-- empirically in S007 verification: has_function_privilege('service_role', ...)
-- = true) — but zuka-security flagged that relying on that implicitly is
-- fragile (a platform default-privilege change would silently break the
-- webhook with no error until it's needed). Explicit GRANT below removes that
-- fragility.
REVOKE EXECUTE ON FUNCTION public.confirm_ticket_payment(TEXT, TEXT, TEXT, BIGINT, TEXT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_ticket_payment(TEXT, TEXT, TEXT, BIGINT, TEXT)
    TO service_role;
