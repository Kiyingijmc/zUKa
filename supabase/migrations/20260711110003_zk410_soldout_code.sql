-- Migration: zk410_soldout_code
-- Session: S029 (purchase-ui-backend-prereqs) — deliverable 5 (founder-ruled ③).
-- Parents: 20260709120000 (_issue_pending_ticket engine, S026) ·
--          20260711100001 (claim_free_ticket, S028)
--
-- WHY (API law 6, living-doc §7.3): a sold-out capacity failure surfaced as the
--   generic `check_violation` (23514), indistinguishable at the client from any
--   other business-rule rejection — so the UI could not render waitlist-honest
--   "sold out" copy. This registers a distinct sold-out SQLSTATE `ZK410` and
--   raises it from BOTH capacity rejects (the paid engine + the free claim), so
--   the two attendee issuance paths speak one sold-out code. ZK410 was reserved
--   for exactly this (docs only until now — no function raised it, no client
--   mapped it); this is where it becomes real, mapped same-commit in
--   ZukaRpcClient.mapPostgrestError + the RPC contract error table.
--
-- BYTE-MINIMAL EDIT (founder condition ③): each function body below is
--   byte-faithful to its parent migration EXCEPT the ONE capacity-RAISE
--   statement — only its ERRCODE (check_violation → ZK410) and message change.
--   No other line, guard, lock, or ordering moves. Diff against the parents is
--   exactly two RAISE statements.
--
-- NO COUNTS IN THE MESSAGE (founder condition ③, defends ruling ②): the old
--   messages leaked the raw inventory ('% / % reserved', '% / % claimed'). Under
--   ruling ② the wire never carries a raw count above 10 — so the ZK410 message
--   must NOT reintroduce one through the error channel. The new message carries
--   the tier id only, no counts. (The client renders its own mapped copy for
--   ZK410 regardless; the message text is for logs/Sentry.)
--
-- SERIALIZATION UNCHANGED: the tier-row FOR UPDATE lock, the check-and-reserve
--   order, and every other guard are identical to the parents. Only the loser's
--   error code changes; who wins does not. Proven in s018_11 (engine paid-cap
--   race → exactly one PAYMENT_PENDING, loser aborts ZK410, teeth via a
--   FOR UPDATE-stripped twin) and non-regressed by re-running s018_06/s018_10.
--
-- Authority: API law 6 (ZK-SQLSTATE registry — same-commit client map) ·
--   living-doc §7.3 · R024-F1 posture unchanged. Forward-only. No rollback.

-- =====================================================================
-- 1. _issue_pending_ticket — the purchase ENGINE. Body byte-faithful to
--    20260709120000 §1 EXCEPT the capacity RAISE (now ZK410, count-free).
--    Still REVOKE'd from all client roles (internal engine).
-- =====================================================================
CREATE OR REPLACE FUNCTION public._issue_pending_ticket(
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
    v_recent_intents    INT;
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

    -- S010 velocity check (advisory-lock serialised; see 20260702110001 header).
    PERFORM pg_advisory_xact_lock(hashtext(v_person_id::text));

    SELECT count(*) INTO v_recent_intents
      FROM public.domain_events
     WHERE recorded_by = v_person_id
       AND event_type = 'PaymentIntentCreated'
       AND occurred_at > now() - interval '10 minutes';

    IF v_recent_intents >= 5 THEN
        RAISE EXCEPTION 'Too many purchase attempts — wait a few minutes and try again'
            USING ERRCODE = 'ZK429';
    END IF;

    -- Gathering must be in a ticketable state.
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

    -- Lock the tier row — capacity check-and-reserve must be atomic.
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

    -- >>> S029 ZK410: the ONLY changed statement in this body (was
    --     check_violation with a '% / % reserved' count). Sold out is now a
    --     distinct code; the message carries no count (ruling ②/③).
    IF v_tier_capacity IS NOT NULL AND v_tier_tickets_sold >= v_tier_capacity THEN
        RAISE EXCEPTION 'Tier % is sold out', p_tier_id
            USING ERRCODE = 'ZK410';
    END IF;
    -- <<< end S029 ZK410 delta

    -- ticket_type: derive from tier_name when it matches a known class, else
    -- 'standard'. (register_vendor_credential re-stamps 'vendor' after this call.)
    v_ticket_type := lower(v_ticket_type);
    IF v_ticket_type NOT IN ('standard','group','table','vip','streaming','comp','staff') THEN
        v_ticket_type := 'standard';
    END IF;

    -- Reserve the capacity slot now (released on failure or the S009 expiry sweep).
    UPDATE public.gathering_tier
       SET tickets_sold = tickets_sold + 1
     WHERE id = p_tier_id;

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

REVOKE EXECUTE ON FUNCTION public._issue_pending_ticket(UUID, UUID) FROM PUBLIC, anon, authenticated;

-- =====================================================================
-- 2. claim_free_ticket — body byte-faithful to 20260711100001 EXCEPT the
--    capacity RAISE (now ZK410, count-free). REVOKE PUBLIC,anon + GRANT
--    authenticated re-stated (defensive; ACL asserted in s026).
-- =====================================================================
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
    -- >>> S029 ZK410: the ONLY changed statement in this body (was
    --     check_violation with a '% / % claimed' count). Same code as the paid
    --     engine's sold-out reject; message count-free (ruling ②/③).
    IF v_tier_capacity IS NOT NULL AND v_tier_tickets_sold >= v_tier_capacity THEN
        RAISE EXCEPTION 'Tier % is sold out', p_tier_id
            USING ERRCODE = 'ZK410';
    END IF;
    -- <<< end S029 ZK410 delta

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

REVOKE EXECUTE ON FUNCTION public.claim_free_ticket(UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.claim_free_ticket(UUID, UUID) TO authenticated;
