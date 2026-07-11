-- Migration: fn_claim_free_ticket
-- Session: S028 (attendee-free-ticket-path) — the M0 free-first launch unblock.
--
-- WHY: ADR-026 makes the launch free-first, yet there is no attendee free path.
--   initiate_ticket_purchase hard-rejects zero-price tiers ("use comp/staff
--   issuance") and issue_ticket is deprecated, so a free-first launch could not
--   issue a single attendee ticket. This RPC is the direct-issue path for a
--   FREE (price_ugx = 0) attendee tier.
--
-- PRICE-SPACE PARTITION (the heart of this session): claim_free_ticket takes
--   price_ugx = 0 ONLY; initiate_ticket_purchase takes price_ugx > 0 (its
--   <= 0 reject at _issue_pending_ticket:168). price_ugx is CHECK-guaranteed
--   >= 0, so the two paths EXACTLY partition the price space: a tier is
--   claimable XOR purchasable — never both, never neither. s025 proves both
--   directions of the boundary.
--
-- SHAPE: body mirrors _issue_pending_ticket (the purchase engine,
--   20260709120000) so free claims and paid intents behave identically where
--   they should and serialize where they must:
--     * SAME tier-row FOR UPDATE lock, taken at the SINGLE tier SELECT, so
--       active/price/vendor/capacity all evaluate under ONE held lock and free
--       claims serialize with paid intents on one tier's capacity.
--     * NULL capacity = unlimited (never sold out), exactly as initiate:119.
--     * S010 velocity (advisory-lock serialised per Person, ZK429), counting
--       THIS Person's TicketClaimed events — checked FIRST so a hot loop cannot
--       probe gatherings/tiers.
--   DIFFERENCES from the engine:
--     * born ISSUED (not PAYMENT_PENDING) — a free ticket has no confirm step;
--       qr_token is set at issue, there is no rotation point.
--     * provenance_origin 'free_claim'; price_ugx 0; emits TicketClaimed
--       (registered Vol 14 Ch15 same-commit), NOT PaymentIntentCreated.
--     * vendor-tier reject INSIDE this function (S026/RS024-F1): a vendor slot
--       is never a free attendee ticket — acquired only via
--       register_vendor_credential. (This is a client-facing wrapper, not the
--       internal engine, so the guard lives here — no bypass.)
--     * dedupe: one LIVE free ticket per (Person, Gathering), pre-check +
--       the partial UNIQUE index backstop, both surfacing ZK409.
--
-- TRAPS SWEPT: #1 auto-grant (REVOKE PUBLIC,anon + GRANT authenticated; verify
--   effective ACL via has_function_privilege, not this text) · #2 auth.uid()
--   not current_user · #3 event emitted LAST (event-then-RAISE eats the audit)
--   · #6 no raw PII in the event payload (IDs by reference; no qr_token).
-- MONEY POSTURE: no funds move (a free ticket). The only money-adjacency is the
--   shared tier capacity, handled by the FOR UPDATE lock.
--
-- Authority: Vol 14 (Ticketing) + Ch15 (event registry) · ADR-015 (append-only,
--   event-last, forward-only) · ADR-026 (free-first) · S010/S021/S026 patterns.
-- initiate_ticket_purchase is left byte-untouched. Forward-only. No rollback.

CREATE OR REPLACE FUNCTION public.claim_free_ticket(
    p_gathering_id  UUID,
    p_tier_id       UUID
)
RETURNS TABLE (
    ticket_id   UUID,
    ticket_ref  TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid          UUID;
    v_person_id           UUID;
    v_recent_claims       INT;
    v_gathering_status    TEXT;
    v_tier_price_ugx      BIGINT;
    v_tier_capacity       INT;
    v_tier_tickets_sold   INT;
    v_tier_is_active      BOOLEAN;
    v_tier_vendor_cat_id  UUID;
    v_ticket_type         TEXT;
    v_ticket_id           UUID;
    v_ticket_ref          TEXT;
    v_existing            UUID;
BEGIN
    -- Auth guard — a free ticket still binds to an authenticated Person.
    -- auth.uid(), never current_user (trap #2 — current_user is the owner).
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to claim a free ticket'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- (1) Velocity — FIRST, before any gathering/tier lookup, so a rate-limited
    -- caller never touches gathering_tier or inserts a ticket. Advisory lock
    -- keyed on the Person serialises this Person's concurrent calls (auto-
    -- released at txn end); different Persons never contend. Counts THIS
    -- Person's own TicketClaimed events in the trailing 10 minutes (indexed by
    -- domain_events_recorded_by_type_occurred_idx, S010 parent migration).
    PERFORM pg_advisory_xact_lock(hashtext(v_person_id::text));

    SELECT count(*) INTO v_recent_claims
      FROM public.domain_events
     WHERE recorded_by = v_person_id
       AND event_type = 'TicketClaimed'
       AND occurred_at > now() - interval '10 minutes';

    IF v_recent_claims >= 5 THEN
        RAISE EXCEPTION 'Too many claim attempts — wait a few minutes and try again'
            USING ERRCODE = 'ZK429';
    END IF;

    -- (2) Gathering must be in a claimable state (mirror _issue_pending_ticket).
    SELECT status INTO v_gathering_status
      FROM public.gathering
     WHERE id = p_gathering_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_gathering_status NOT IN ('PUBLISHED', 'ACTIVE', 'LIVE') THEN
        RAISE EXCEPTION 'Cannot claim a ticket for gathering % in status % (must be PUBLISHED, ACTIVE or LIVE)',
            p_gathering_id, v_gathering_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- (3) SINGLE locked tier read — the SAME tier-row FOR UPDATE lock
    -- initiate_ticket_purchase takes (:150-156), so free claims and paid intents
    -- serialize on ONE tier's capacity. is_active / price / vendor / capacity
    -- all evaluate below under this one held lock.
    SELECT price_ugx, capacity, tickets_sold, is_active, tier_name, vendor_category_id
      INTO v_tier_price_ugx, v_tier_capacity, v_tier_tickets_sold,
           v_tier_is_active, v_ticket_type, v_tier_vendor_cat_id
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

    -- (4) PRICE-SPACE PARTITION — free claims take price_ugx = 0 ONLY. The
    -- honest inverse of initiate's <= 0 reject: together they exactly partition
    -- the (>= 0) price space.
    IF v_tier_price_ugx <> 0 THEN
        RAISE EXCEPTION 'Tier % is a paid tier — use the purchase flow, not the free-claim path', p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- (5) Vendor-tier reject (S026 / RS024-F1): a vendor slot is never a free
    -- attendee ticket — it is acquired only via register_vendor_credential.
    IF v_tier_vendor_cat_id IS NOT NULL THEN
        RAISE EXCEPTION 'Tier % is a vendor tier and cannot be claimed as a free attendee ticket', p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- (6) Capacity under the held lock. NULL capacity = unlimited (never sold
    -- out), exactly as initiate:119.
    IF v_tier_capacity IS NOT NULL AND v_tier_tickets_sold >= v_tier_capacity THEN
        RAISE EXCEPTION 'Tier % is sold out (% / % claimed)', p_tier_id, v_tier_tickets_sold, v_tier_capacity
            USING ERRCODE = 'check_violation';
    END IF;

    -- (7) Dedupe pre-check — one LIVE free ticket per (Person, Gathering),
    -- keyed on original_purchaser_id (immutable claimer identity). Friendly
    -- path; the partial UNIQUE index is the race backstop, and both surface
    -- ZK409 so §7.2b renders the already-claimed copy either way.
    SELECT id INTO v_existing
      FROM public.ticket
     WHERE original_purchaser_id = v_person_id
       AND gathering_id = p_gathering_id
       AND provenance_origin = 'free_claim'
       AND status IN ('ISSUED','CHECKED_IN')
     LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'You already have a free ticket for this gathering'
            USING ERRCODE = 'ZK409';
    END IF;

    -- ticket_type: derive from tier_name when it matches a known class, else
    -- 'standard' (mirror _issue_pending_ticket:179-184).
    v_ticket_type := lower(v_ticket_type);
    IF v_ticket_type NOT IN ('standard','group','table','vip','streaming','comp','staff') THEN
        v_ticket_type := 'standard';
    END IF;

    -- Consume the capacity slot under the held lock.
    UPDATE public.gathering_tier
       SET tickets_sold = tickets_sold + 1
     WHERE id = p_tier_id;

    -- Issue the ticket, born ISSUED (no PAYMENT_PENDING hold; qr_token set now,
    -- no rotation point). The partial UNIQUE index is the dedupe race backstop:
    -- a concurrent double-submit that slips past the pre-check aborts here with
    -- unique_violation, re-raised as ZK409 so BOTH paths return one signal.
    BEGIN
        INSERT INTO public.ticket (
            gathering_id,
            owner_id,
            original_purchaser_id,
            ticket_type,
            status,
            provenance_origin,
            price_ugx,
            qr_token,
            attributes
        )
        VALUES (
            p_gathering_id,
            v_person_id,
            v_person_id,
            v_ticket_type,
            'ISSUED',
            'free_claim',
            0,
            gen_random_uuid(),
            jsonb_build_object('tier_id', p_tier_id)
        )
        RETURNING ticket.id, ticket.ticket_ref
             INTO v_ticket_id, v_ticket_ref;
    EXCEPTION WHEN unique_violation THEN
        RAISE EXCEPTION 'You already have a free ticket for this gathering'
            USING ERRCODE = 'ZK409';
    END;

    -- Emit TicketClaimed LAST (trap #3 — an event INSERT followed by a RAISE in
    -- the same txn rolls the event back). A successful claim persists exactly
    -- one event; a rejected claim emits none. IDs by reference only (trap #6 —
    -- no raw PII); no qr_token (no token leak into the append-only store).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket',
        v_ticket_id,
        'TicketClaimed',
        1,
        jsonb_build_object(
            'ticket_id',         v_ticket_id,
            'ticket_ref',        v_ticket_ref,
            'gathering_id',      p_gathering_id,
            'tier_id',           p_tier_id,
            'owner_id',          v_person_id,
            'provenance_origin', 'free_claim',
            'price_ugx',         0,
            'status',            'ISSUED'
        ),
        jsonb_build_object('source', 'rpc:claim_free_ticket', 'version', 1),
        v_person_id
    );

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref;
END;
$$;

-- Trap #1 (Supabase auto-grant): every new public function is EXECUTE-granted to
-- PUBLIC (covers anon) by default. This is an authenticated issuance path —
-- revoke and re-grant narrowly. Effective ACL verified in s025 via
-- has_function_privilege (anon=f / authenticated=t), never this REVOKE text.
REVOKE EXECUTE ON FUNCTION public.claim_free_ticket(UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.claim_free_ticket(UUID, UUID) TO authenticated;
