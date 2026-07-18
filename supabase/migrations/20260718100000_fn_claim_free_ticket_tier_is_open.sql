-- Migration: fn_claim_free_ticket_tier_is_open — route the free-claim path's THREE
--   availability booleans through the shared public._tier_is_open predicate (S044).
-- Session: S054 (adopt-shared-tier-is-open-predicate). Domain: schema_change
--   (correctness, not security — no new privileged surface, no wire-contract change).
--
-- WHY (the third, last hand-encoding — Rule-of-Three met):
--   S044 (20260716120000) extracted the "is this tier open" conjunction
--       is_active
--       (capacity IS NULL OR tickets_sold < capacity)     -- capacity slack
--       gathering.status IN ('PUBLISHED','ACTIVE','LIVE')  -- ticketable status
--   into ONE predicate, public._tier_is_open(...), and routed TWO call sites
--   through it (_issue_pending_ticket, list_open_vendor_tiers). It explicitly
--   deferred the THIRD, claim_free_ticket, which still hand-encodes the same three
--   conditions inline. This converts that last call site, so a future edit to any
--   one condition can no longer silently desync the free-claim path from the two
--   already-unified sites — the exact "listed but rejected at registration" bug
--   class S040 closed for price.
--
-- WHAT (only the SOURCE of three booleans changes — control flow byte-identical):
--   status  : IF NOT _tier_is_open(true, NULL, 0, v_gathering_status)          -- was: v_gathering_status NOT IN (...)
--   active  : IF NOT _tier_is_open(v_tier_is_active, NULL, 0, 'PUBLISHED')      -- was: NOT v_tier_is_active
--   soldout : IF NOT _tier_is_open(true, v_tier_capacity, v_tier_tickets_sold, 'PUBLISHED')
--                                                                              -- was: v_tier_capacity IS NOT NULL AND v_tier_tickets_sold >= v_tier_capacity
--   Each engine call passes IDENTITY args for the sub-conditions it is NOT testing,
--   collapsing the conjunction to exactly one condition — the SAME identity-collapse
--   contract _issue_pending_ticket uses (20260716120000:245-291), pinned by suite
--   s033 [7][8][9] and now end-to-end for THIS path by s033 [13][14][15].
--
-- SOLD-OUT STAYS ZK410, COUNT-FREE (do NOT regress S029): the LIVE sold-out reject
--   — set by S029 (20260711110003) — is 'Tier % is sold out' with ERRCODE 'ZK410'
--   and NO count. That was a founder ruling (②/③): both attendee capacity rejects
--   speak one code, and the message must not leak raw inventory. This migration
--   PRESERVES it exactly; it only re-sources the boolean via the NEGATION of
--   _tier_is_open(true, cap, sold, 'PUBLISHED') (byte-equivalent to the prior inline
--   test), mirroring how S044 re-sourced the paid engine's ZK410 gate.
--     NOTE: the S054 spec, citing the SUPERSEDED parent 20260711100001 (S028), asked
--     to restore the old check_violation + '% / % claimed' count message here. That
--     premise is STALE — S029 replaced it live (20260711110003:343-350) and s025 [5]
--     already asserts ZK410 — so restoring it would REGRESS S029 and fail s025
--     unmodified. Per the trap-9 rule (derive from the LIVE body; never invert live
--     code to match a stale prompt) this body preserves the live ZK410 reject.
--
-- OUT OF SCOPE (unchanged): the price-space partition (v_tier_price_ugx <> 0 — a
--   claim-vs-purchase routing rule, not an "open" condition, S040), the vendor-tier
--   reject, the dedupe pre-check + partial-UNIQUE backstop (ZK409), the velocity
--   check (ZK429), the ticket INSERT, the TicketClaimed payload shape, and the
--   grant posture. No RLS touch (_tier_is_open reads no table). No ERRCODE or wire
--   change. _issue_pending_ticket / list_open_vendor_tiers / _tier_is_open untouched.
--
-- BYTE-PRESERVATION (trap-9): this body was derived from the LIVE function source
--   (pg_get_functiondef of claim_free_ticket at build time — the S029 body from
--   20260711110003, NOT the S028 file the spec cites, which S029 superseded). Only
--   the three enumerated boolean-source hunks change; live-before vs live-after was
--   diffed to confirm no other line moved.
--
-- Authority: Vol 14 Ch2/Ch11 (tiers, price) · S044 (20260716120000, _tier_is_open) ·
--   S028/S029 (claim_free_ticket, ZK410 ruling — preserved, not reused) · RS037-A1 ·
--   ADR-015 (append-only, event-last, forward-only). Forward-only. No rollback.
--   Within the locked Supabase stack; no new dependency.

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

    -- Gathering-status test SOURCED from the shared _tier_is_open (S054): identity
    -- args for the tier sub-conditions (active=true, capacity NULL, sold 0) collapse
    -- it to exactly (v_gathering_status IN ('PUBLISHED','ACTIVE','LIVE')). Checked
    -- BEFORE the tier row lock, as before (fail-fast). ERRCODE/message unchanged.
    IF NOT public._tier_is_open(true, NULL, 0, v_gathering_status) THEN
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

    -- Tier-active test SOURCED from the shared _tier_is_open (S054): identity args
    -- (capacity NULL, sold 0, status ticketable) collapse it to exactly
    -- v_tier_is_active. ERRCODE/message unchanged.
    IF NOT public._tier_is_open(v_tier_is_active, NULL, 0, 'PUBLISHED') THEN
        RAISE EXCEPTION 'Tier % is not active', p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- (4) PRICE-SPACE PARTITION — free claims take price_ugx = 0 ONLY. The
    -- honest inverse of initiate's <= 0 reject: together they exactly partition
    -- the (>= 0) price space. (A claim-vs-purchase ROUTING rule, not an "open"
    -- condition — deliberately OUT of _tier_is_open's scope, S040.)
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

    -- (6) Capacity under the held lock. Sold-out BOOLEAN now SOURCED from the shared
    -- _tier_is_open (S054): identity args (active=true, status ticketable) collapse
    -- _tier_is_open(true, cap, sold, 'PUBLISHED') to (cap IS NULL OR sold < cap), so
    -- its NEGATION is the sold-out test (cap IS NOT NULL AND sold >= cap) — byte-
    -- equivalent to the prior inline test, NULL capacity still never sold out.
    -- >>> S029 ZK410 (PRESERVED, do NOT regress): sold out is a distinct code and the
    --     message carries no count (founder ruling ②/③). Same code as the paid
    --     engine's sold-out reject. Only the boolean's SOURCE changed this session.
    IF NOT public._tier_is_open(true, v_tier_capacity, v_tier_tickets_sold, 'PUBLISHED') THEN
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

-- Grant posture re-stated (defensive; asserted on the effective ACL in s025 via
-- has_function_privilege: anon=f / authenticated=t). This is an authenticated
-- issuance path — anon must NOT claim.
REVOKE EXECUTE ON FUNCTION public.claim_free_ticket(UUID, UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.claim_free_ticket(UUID, UUID) TO authenticated;
