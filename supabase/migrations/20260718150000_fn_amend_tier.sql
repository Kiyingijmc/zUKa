-- Migration: fn_amend_tier
-- Session: S059 (tier-amend-after-golive-backend)
--
-- Capability: Let an organiser FIX a ticket tier after go-live — edit its
--             name / price / capacity. gathering_tier had ZERO client UPDATE
--             policy (only create_tier ever wrote it; premise verified live at
--             build time: pg_policy on public.gathering_tier held two SELECT-only
--             policies, no UPDATE), so a pricing/capacity typo was unfixable once
--             the gathering was live. This RPC is the one, guarded write path.
--             Unblocks the F-track sibling `tier-amend-after-golive-client`.
--
-- Contract: amend_tier(p_tier_id, p_tier_name, p_price_ugx, p_capacity).
--   PARTIAL-UPDATE semantics — a NULL param leaves that field UNCHANGED. At least
--   one non-NULL field is required (an all-NULL call is a check_violation, not a
--   silent no-op event). Returns the authoritative POST-amend row so the client
--   refreshes without a re-read (RS029-F3: give the caller the new state).
--
--   ⚠ KNOWN GAP (NULL-sentinel limitation, deferred): because NULL means
--     "unchanged", this RPC can NEVER set capacity back to unlimited (NULL is the
--     unlimited value AND the unchanged sentinel — they collide). Lowering to a
--     finite number and raising it both work; going finite -> unlimited does not.
--     Documented in ZUKA_FLUTTER_RPC_CONTRACT.md §6 and flagged for a future
--     session (a p_clear_capacity boolean, or a sentinel, would close it).
--
-- CALLER-SCOPING (SECURITY DEFINER trap #2): the organiser is resolved from
--   auth.uid() -> person, NEVER current_user (which in a SECURITY DEFINER function
--   is the owner, postgres). Only the organiser of the tier's gathering may amend
--   it; anyone else gets insufficient_privilege.
--
-- CONCURRENCY (the load-bearing lock): the target gathering_tier row is locked
--   SELECT ... FOR UPDATE BEFORE any guard runs. This is the SAME row lock the
--   purchase engine takes (claim_free_ticket / initiate+confirm), so amend and a
--   racing purchase SERIALIZE on it. Consequence: the capacity floor is checked
--   against a tickets_sold that cannot move under us — a purchase either already
--   committed (we read the higher count and reject a now-too-low capacity) or
--   blocks behind us and re-reads our new capacity when it wakes. A racing
--   purchase can never slip capacity below the floor. Proven under contention in
--   supabase/tests/s018_concurrency/s018_15_amend_tier_capacity_race.sh (real +
--   teeth: strip FOR UPDATE and the oversell reappears).
--
-- HARD GUARDS (all reject-only — this session ships NO auto-mutation of issued
--   tickets, per ADR-014 "revocation is human"; a human-facing capacity-breach
--   queue does not exist and is not built here):
--   (1) capacity floor — a non-NULL p_capacity < tickets_sold is rejected outright
--       (check_violation). Never silently clamped; never revokes a ticket. NULL
--       (unchanged) is always allowed past this guard.
--   (2) price-space partition — a price change that CROSSES the price_ugx = 0
--       boundary (free -> paid or paid -> free) is rejected (check_violation).
--       Same-side changes (paid amount -> different paid amount) are allowed.
--       Free -> paid would silently make an already-claimed free tier payable;
--       paid -> free would strand paid receipts. Deferred as a guarded,
--       human-authorised flow; here we only reject the crossing.
--   (3) vendor tiers (vendor_category_id IS NOT NULL) are rejected — vendor tier
--       amendment is a separate future concern (RS021 read-isolation lineage).
--   (4) receipts immutable — the RPC writes ONLY gathering_tier + one event; it
--       never touches ticket.price_ugx (its own independent snapshot column). An
--       already-sold ticket keeps its paid price when the live tier price changes.
--
-- APPEND-ONLY (ADR-015): a TierAmended DomainEvent is APPENDED — never an UPDATE
--   of the prior GatheringTierCreated (the domain_events_no_update trigger blocks
--   that anyway). Payload carries before/after for each amended field, plus
--   amended_by (the caller's person id). No raw PII in the payload (ids + tier
--   name only) — the append-only store cannot honour DPPA erasure by deletion.
--
-- Grant posture: MIGRATION_GRANT_CONVENTION.md (S050) 4-role REVOKE — strips the
--   PUBLIC path AND every baseline per-role grant regardless of create-time
--   posture — then GRANT authenticated only (a caller-scoped write is never anon).
--   Effective ACL asserted live in s059 via has_function_privilege, not trusted
--   from DDL text.
--
-- Authority:  Vol 14 (Ticketing/Commerce) · ADR-015 (append-only) · ADR-014
--             (revocation is human — reject-only floor) · Appendix D (TierAmended
--             registered) · ADR-016 (Supabase-first) · SOUL.md (price_ugx BIGINT UGX)
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.amend_tier(
    p_tier_id    uuid,
    p_tier_name  text    DEFAULT NULL,
    p_price_ugx  bigint  DEFAULT NULL,
    p_capacity   integer DEFAULT NULL
)
RETURNS TABLE (
    tier_id       uuid,
    tier_name     text,
    price_ugx     bigint,
    capacity      integer,
    tickets_sold  integer
)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_gathering_id  UUID;
    v_vendor_cat    UUID;
    v_organiser_id  UUID;
    v_old_name      TEXT;
    v_old_price     BIGINT;
    v_old_capacity  INT;
    v_tickets_sold  INT;
    v_changes       JSONB := '{}'::jsonb;
BEGIN
    -- Auth guard (S005 pattern).
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to amend a tier'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT p.id INTO v_person_id
      FROM public.person p
     WHERE p.auth_user_id = v_caller_uid;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- At least one field must be provided — an all-NULL call has nothing to amend
    -- and must never emit an empty event.
    IF p_tier_name IS NULL AND p_price_ugx IS NULL AND p_capacity IS NULL THEN
        RAISE EXCEPTION 'amend_tier: at least one of p_tier_name, p_price_ugx, p_capacity must be provided'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Lock the target row FIRST (same row the purchase engine serializes on), so
    -- the capacity floor below is checked against a tickets_sold that cannot move
    -- under us. Read the current values for the before/after payload in the same
    -- shot.
    SELECT gt.gathering_id, gt.vendor_category_id, gt.tier_name,
           gt.price_ugx, gt.capacity, gt.tickets_sold
      INTO v_gathering_id, v_vendor_cat, v_old_name,
           v_old_price, v_old_capacity, v_tickets_sold
      FROM public.gathering_tier gt
     WHERE gt.id = p_tier_id
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tier % not found', p_tier_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Ownership guard — resolve the organiser of the tier's gathering.
    SELECT g.organiser_id INTO v_organiser_id
      FROM public.gathering g
     WHERE g.id = v_gathering_id;
    IF v_organiser_id IS DISTINCT FROM v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of the gathering owning tier %',
            v_person_id, p_tier_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Vendor tiers are out of scope for this RPC (a separate future concern).
    IF v_vendor_cat IS NOT NULL THEN
        RAISE EXCEPTION 'Tier % is a vendor tier and cannot be amended here', p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Price guards (only when a price change is requested).
    IF p_price_ugx IS NOT NULL THEN
        IF p_price_ugx < 0 THEN
            RAISE EXCEPTION 'price_ugx must be >= 0 (got %)', p_price_ugx
                USING ERRCODE = 'check_violation';
        END IF;
        -- Price-space partition: reject any crossing of the free/paid boundary in
        -- either direction. (old=0) XOR (new=0) is true exactly when the boundary
        -- is crossed.
        IF (v_old_price = 0) <> (p_price_ugx = 0) THEN
            RAISE EXCEPTION
                'price change from % to % crosses the free/paid boundary (price_ugx = 0) — not allowed here',
                v_old_price, p_price_ugx
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    -- Capacity floor (only when a capacity change is requested). NULL (unchanged)
    -- is always allowed past this guard. A finite capacity below tickets already
    -- sold is rejected outright — NEVER clamped, NEVER revokes a ticket (ADR-014).
    IF p_capacity IS NOT NULL THEN
        IF p_capacity < 0 THEN
            RAISE EXCEPTION 'capacity must be NULL or >= 0 (got %)', p_capacity
                USING ERRCODE = 'check_violation';
        END IF;
        IF p_capacity < v_tickets_sold THEN
            RAISE EXCEPTION
                'capacity % is below the % ticket(s) already sold — lower the count by refunding, never by force (ADR-014)',
                p_capacity, v_tickets_sold
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    -- Apply the partial update (COALESCE = leave unchanged on NULL). updated_at is
    -- maintained by the existing gathering_tier_set_updated_at BEFORE-UPDATE trigger.
    UPDATE public.gathering_tier gt
       SET tier_name = COALESCE(p_tier_name, gt.tier_name),
           price_ugx = COALESCE(p_price_ugx, gt.price_ugx),
           capacity  = COALESCE(p_capacity,  gt.capacity)
     WHERE gt.id = p_tier_id;

    -- Build the before/after payload for exactly the amended fields.
    IF p_tier_name IS NOT NULL THEN
        v_changes := v_changes || jsonb_build_object(
            'tier_name', jsonb_build_object('before', v_old_name, 'after', p_tier_name));
    END IF;
    IF p_price_ugx IS NOT NULL THEN
        v_changes := v_changes || jsonb_build_object(
            'price_ugx', jsonb_build_object('before', v_old_price, 'after', p_price_ugx));
    END IF;
    IF p_capacity IS NOT NULL THEN
        v_changes := v_changes || jsonb_build_object(
            'capacity', jsonb_build_object('before', v_old_capacity, 'after', p_capacity));
    END IF;

    -- Append TierAmended (ADR-015). NEVER an UPDATE of GatheringTierCreated.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'GatheringTier', p_tier_id, 'TierAmended', 1,
        jsonb_build_object(
            'tier_id',      p_tier_id,
            'gathering_id', v_gathering_id,
            'amended_by',   v_person_id,
            'changes',      v_changes
        ),
        jsonb_build_object('source', 'rpc:amend_tier', 'version', 1),
        v_person_id
    );

    -- Return the authoritative post-amend row (qualified select — no bare
    -- reference can collide with the RETURNS TABLE OUT-params, trap #4).
    RETURN QUERY
    SELECT gt.id, gt.tier_name, gt.price_ugx, gt.capacity, gt.tickets_sold
      FROM public.gathering_tier gt
     WHERE gt.id = p_tier_id;
END $$;

-- Grant posture (MIGRATION_GRANT_CONVENTION.md, S050): name all four grantees in
-- the REVOKE so neither the PUBLIC path nor any baseline per-role grant survives,
-- then grant back only authenticated (a caller-scoped write is never anon).
REVOKE EXECUTE ON FUNCTION public.amend_tier(uuid, text, bigint, integer)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.amend_tier(uuid, text, bigint, integer) TO authenticated;
