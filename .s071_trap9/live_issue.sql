
DECLARE
    v_caller_uid       UUID;
    v_person_id        UUID;
    v_gathering_status TEXT;
    v_ticket_id        UUID;
    v_ticket_ref       TEXT;
    v_qr_token         UUID;
BEGIN
    -- DEPRECATED direct-to-ISSUED path (Vol 14 Ch10 Rule 2). Real purchases
    -- must use initiate_ticket_purchase + the Flutterwave webhook. This path
    -- is for comp/staff provenance and test fixtures only.
    IF NOT p_bypass_payment THEN
        RAISE EXCEPTION 'issue_ticket direct-to-ISSUED is deprecated — use initiate_ticket_purchase '
            'for real purchases (Vol 14 Ch10 Rule 2). Set p_bypass_payment=true for comp/staff/test '
            'issuance only; requires service_role.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- zuka-tester finding (S007): current_user is WRONG here — inside a
    -- SECURITY DEFINER function, current_user always resolves to the function
    -- OWNER (postgres), never the caller, so a current_user check can never
    -- distinguish service_role from anyone else; it silently locks out the
    -- only legitimate caller. Read the JWT role claim GUC directly instead —
    -- the same session-GUC pattern auth.uid() already relies on elsewhere in
    -- this codebase (request.jwt.claim.sub), which PostgREST sets per-request
    -- and which is NOT affected by the SECURITY DEFINER privilege switch.
    IF coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' THEN
        RAISE EXCEPTION 'p_bypass_payment=true requires service_role (got role=%)',
            current_setting('request.jwt.claim.role', true)
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_provenance_origin NOT IN ('comp_issue', 'migration') THEN
        RAISE WARNING 'issue_ticket bypass used with provenance_origin=% (expected comp_issue or migration for a real bypass use — allowed for test fixtures)',
            p_provenance_origin;
    END IF;

    RAISE WARNING 'issue_ticket: payment bypass used for gathering % (provenance=%)',
        p_gathering_id, p_provenance_origin;

    -- p_owner_id derivation: service_role has no auth.uid() (no JWT sub claim),
    -- so unlike the buyer-facing RPCs this path cannot bind to a caller person.
    -- Kept minimal for test/comp fixtures: owner is left NULL (unclaimed comp
    -- ticket) unless a future comp-issuance RPC adds an explicit p_owner_id.
    -- Existing S003-S006 tests that relied on the auth.uid()-bound owner must
    -- pass p_bypass_payment=true from a service_role session and accept
    -- owner_id IS NULL, or be updated — flagged for zuka-tester review.
    v_person_id := NULL;

    SELECT status
      INTO v_gathering_status
      FROM public.gathering
     WHERE id = p_gathering_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_gathering_status NOT IN ('PUBLISHED', 'ACTIVE', 'LIVE') THEN
        RAISE EXCEPTION 'Cannot issue ticket for gathering % in status % (must be PUBLISHED, ACTIVE or LIVE)',
            p_gathering_id, v_gathering_status
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.ticket (
        gathering_id, owner_id, original_purchaser_id, ticket_type,
        status, provenance_origin, price_ugx
    )
    VALUES (
        p_gathering_id, v_person_id, v_person_id, p_ticket_type,
        'ISSUED', p_provenance_origin, p_price_ugx
    )
    RETURNING ticket.id, ticket.ticket_ref, ticket.qr_token
         INTO v_ticket_id, v_ticket_ref, v_qr_token;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket', v_ticket_id, 'TicketPurchased', 1,
        jsonb_build_object(
            'ticket_id', v_ticket_id, 'ticket_ref', v_ticket_ref,
            'gathering_id', p_gathering_id, 'owner_id', v_person_id,
            'ticket_type', p_ticket_type, 'price_ugx', p_price_ugx,
            'provenance_origin', p_provenance_origin, 'status', 'ISSUED',
            'issued_via', 'bypass'
        ),
        jsonb_build_object('source', 'rpc:issue_ticket:bypass', 'version', 3),
        v_person_id
    );

    RETURN QUERY SELECT v_ticket_id, v_ticket_ref, v_qr_token;
END;

