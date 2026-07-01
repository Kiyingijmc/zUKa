-- Migration: fn_initiate_ticket_purchase
-- Session: S007 (payments-flutterwave)
-- Parent: 20260630180000_gathering_tier.sql
--
-- Capability: Start a real-money ticket purchase. Derives price server-side from
--             gathering_tier (closes the caller-supplied-price vulnerability
--             flagged in S004/S005 — issue_ticket previously trusted a caller
--             p_price_ugx). Creates a PAYMENT_PENDING ticket and a unique tx_ref,
--             reserves a capacity slot on the tier, emits PaymentIntentCreated.
-- Authority:  Vol 14 Ch2 (per-tier pricing) · Ch3 (lifecycle: AVAILABLE →
--                         PAYMENT_PENDING) · Ch10 Rule 2 (payment before issue) ·
--                         Ch15 (PaymentIntentCreated)
--             ADR-015 (append-only Event Store) · ADR-016 (Supabase-first)
--
-- ARCHITECTURE DEVIATION FROM NEXT.md's literal RPC signature — flagged, not
-- silent: NEXT.md specified this RPC would also return a
-- `flutterwave_payment_link`. Plain Postgres (plpgsql) cannot make a synchronous
-- outbound HTTPS call without the pg_net extension, which is not enabled/tested
-- in this stack, and blocking on a network round-trip while holding this
-- transaction's row locks (tier capacity, ticket insert) is unsafe regardless.
-- The actual Flutterwave `/v3/payments` call is moved to a companion Edge
-- Function (`initiate-flutterwave-payment`) — matching the Infrastructure Guide's
-- own model of Edge Functions as the external-HTTP/secrets boundary. This RPC
-- returns everything that Edge Function needs (ticket_id, amount_ugx, tx_ref);
-- it does not touch the network. See S007 session record for the founder-facing
-- note on this decision.
--
-- Posture: SECURITY DEFINER, SET search_path = public. auth.uid()-bound (S005
--          pattern) — buyer must be authenticated; no p_owner_id param.
--          REVOKE EXECUTE FROM PUBLIC, anon (S005/S006 privilege-trap lesson);
--          GRANT to authenticated only.
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.initiate_ticket_purchase(
    p_gathering_id  UUID,
    p_tier_id       UUID
)
RETURNS TABLE (
    ticket_id   UUID,
    ticket_ref  TEXT,
    amount_ugx  BIGINT,
    tx_ref      TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid        UUID;
    v_person_id         UUID;
    v_gathering_status  TEXT;
    v_tier_price_ugx    BIGINT;
    v_tier_capacity     INT;
    v_tier_tickets_sold INT;
    v_tier_is_active    BOOLEAN;
    v_ticket_type       TEXT;
    v_tx_ref            TEXT;
    v_ticket_id         UUID;
    v_ticket_ref        TEXT;
BEGIN
    -- Auth guard (S005 pattern — buyer must be an authenticated ZUKA account).
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to purchase a ticket'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Gathering must be in a ticketable state (same guard as issue_ticket).
    SELECT status INTO v_gathering_status
      FROM public.gathering
     WHERE id = p_gathering_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_gathering_status NOT IN ('PUBLISHED', 'ACTIVE', 'LIVE') THEN
        RAISE EXCEPTION 'Cannot purchase a ticket for gathering % in status % (must be PUBLISHED, ACTIVE or LIVE)',
            p_gathering_id, v_gathering_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- Lock the tier row — capacity check-and-reserve must be atomic against
    -- concurrent purchases of the same tier.
    SELECT price_ugx, capacity, tickets_sold, is_active, tier_name
      INTO v_tier_price_ugx, v_tier_capacity, v_tier_tickets_sold, v_tier_is_active, v_ticket_type
      FROM public.gathering_tier
     WHERE id = p_tier_id
       AND gathering_id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tier % not found for gathering %', p_tier_id, p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF NOT v_tier_is_active THEN
        RAISE EXCEPTION 'Tier % is not active', p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_tier_price_ugx <= 0 THEN
        RAISE EXCEPTION 'Tier % has no payable price — use comp/staff issuance for free tickets, not the payment flow',
            p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_tier_capacity IS NOT NULL AND v_tier_tickets_sold >= v_tier_capacity THEN
        RAISE EXCEPTION 'Tier % is sold out (% / % reserved)', p_tier_id, v_tier_tickets_sold, v_tier_capacity
            USING ERRCODE = 'check_violation';
    END IF;

    -- ticket_type: derive from tier_name when it matches a known class, else
    -- default to 'standard'. gathering_tier has no ticket_type column at MVP
    -- (Vol 14 Ch2 tiers and Ch2 ticket classes are cosmetically related but not
    -- formally crosswalked in the S007 schema) — S008's create_tier RPC is the
    -- natural place to add an explicit ticket_type column if this heuristic
    -- proves insufficient. Flagged, not silently assumed correct forever.
    v_ticket_type := lower(v_ticket_type);
    IF v_ticket_type NOT IN ('standard','group','table','vip','streaming','comp','staff') THEN
        v_ticket_type := 'standard';
    END IF;

    -- Reserve the capacity slot now (released on explicit failure or future
    -- pg_cron expiry sweep — S007 watch-out, not built this session).
    UPDATE public.gathering_tier
       SET tickets_sold = tickets_sold + 1
     WHERE id = p_tier_id;

    -- tx_ref: our idempotency key with Flutterwave. Globally unique, prefixed
    -- for readability in the Flutterwave dashboard during debugging.
    v_tx_ref := 'ZKA-' || upper(replace(gen_random_uuid()::text, '-', ''));

    INSERT INTO public.ticket (
        gathering_id,
        owner_id,
        original_purchaser_id,
        ticket_type,
        status,
        provenance_origin,
        price_ugx,
        attributes
    )
    VALUES (
        p_gathering_id,
        v_person_id,
        v_person_id,
        v_ticket_type,
        'PAYMENT_PENDING',
        'purchase',
        v_tier_price_ugx,
        jsonb_build_object(
            'tier_id', p_tier_id,
            'tx_ref',  v_tx_ref
        )
    )
    RETURNING ticket.id, ticket.ticket_ref
         INTO v_ticket_id, v_ticket_ref;

    -- Append PaymentIntentCreated in the same transaction (Outbox / ADR-015).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket',
        v_ticket_id,
        'PaymentIntentCreated',
        1,
        jsonb_build_object(
            'ticket_id',    v_ticket_id,
            'ticket_ref',   v_ticket_ref,
            'gathering_id', p_gathering_id,
            'tier_id',      p_tier_id,
            'owner_id',     v_person_id,
            'amount_ugx',   v_tier_price_ugx,
            'currency',     'UGX',
            'tx_ref',       v_tx_ref,
            'status',       'PAYMENT_PENDING'
        ),
        jsonb_build_object('source', 'rpc:initiate_ticket_purchase', 'version', 1),
        v_person_id
    );

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_tier_price_ugx, v_tx_ref;
END;
$$;

-- S005/S006 privilege trap: Supabase auto-grants EXECUTE to PUBLIC (covers anon)
-- on every new public-schema function. This RPC touches real money — revoke and
-- re-grant narrowly.
REVOKE EXECUTE ON FUNCTION public.initiate_ticket_purchase(UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.initiate_ticket_purchase(UUID, UUID) TO authenticated;
