-- Migration: fn_create_tier
-- Session: S008 (discovery-tiers-geo)
-- Parent: S007 (payments-flutterwave)
--
-- Capability: Organiser-facing tier creation RPC. Closes the S007 gap where
--             gathering_tier rows could only be inserted by an admin
--             (postgres/service_role) — no client role has INSERT on the table
--             (default-deny RLS). This SECURITY DEFINER function runs as the
--             table owner and bypasses RLS, so it needs no new RLS policy —
--             just auth-binding + ownership guard so only the organiser of a
--             gathering can create tiers for it.
--
-- Authority:  Vol 14 Ch2  (Ticket classes & tiers; up to 8 tiers per gathering,
--                          price points, per-tier capacity)
--             SOUL.md      price_ugx is BIGINT integer minor UGX units
--             ADR-015      append-only Event Store (GatheringTierCreated emitted)
--             S005 auth-bind pattern (20260630160004_fn_rpc_auth_bind.sql) —
--                          NO caller-supplied organiser id; derive from auth.uid().
--
-- Event note (advisory): GatheringTierCreated is NOT yet listed in Vol 14 Ch15's
--   Master Event Registry. Same non-blocking precedent as prior sessions
--   (TrustProfileSeeded/S005, ScannerSessionCreated/S006, PaymentIntentFailed/S007
--   all shipped ahead of the registry). Emit it; treat the registry entry as
--   follow-up documentation, not a blocker.
--
-- Forward note (out of scope this session): this does NOT add a ticket_type
--   column to gathering_tier and does NOT touch initiate_ticket_purchase. The
--   S007 heuristic gap (purchase flow maps a tier→ticket_type by convention, not
--   a FK) remains open and is deliberately left for a later session.
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.create_tier(
    p_gathering_id  UUID,
    p_tier_name     TEXT,
    p_price_ugx     BIGINT,
    p_capacity      INT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_status        TEXT;
    v_organiser_id  UUID;
    v_tier_count    INT;
    v_tier_id       UUID;
BEGIN
    -- Auth guard (S005 pattern)
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to create a tier'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Input validation (defense in depth; table CHECKs exist but we want a
    -- clear, actionable error rather than the constraint's generic message).
    IF p_price_ugx < 0 THEN
        RAISE EXCEPTION 'price_ugx must be >= 0 (got %)', p_price_ugx
            USING ERRCODE = 'check_violation';
    END IF;

    IF p_capacity IS NOT NULL AND p_capacity < 0 THEN
        RAISE EXCEPTION 'capacity must be NULL or >= 0 (got %)', p_capacity
            USING ERRCODE = 'check_violation';
    END IF;

    -- Gather + lock the parent row while we validate ownership/state and count
    -- tiers, so a concurrent create_tier can't race past the 8-tier cap.
    SELECT status, organiser_id
      INTO v_status, v_organiser_id
      FROM public.gathering
     WHERE id = p_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Ownership guard
    IF v_organiser_id <> v_person_id THEN
        RAISE EXCEPTION 'Person % is not the organiser of gathering %',
            v_person_id, p_gathering_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- State guard: no pricing for a dead gathering. DRAFT/PUBLISHED/ACTIVE/LIVE
    -- are all allowed (organisers may add tiers pre-publish and even mid-LIVE).
    IF v_status IN ('CANCELLED', 'ENDED', 'CLOSED') THEN
        RAISE EXCEPTION 'Cannot create a tier for gathering % in status %',
            p_gathering_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- 8-tier cap (Vol 14 Ch2). Judgment call: we count ALL tiers regardless of
    -- is_active. An inactive tier was still "created" and occupies a slot in the
    -- gathering's tier design; deactivating one is a soft-delete, not a slot
    -- reclaim. This is the conservative reading — it prevents unbounded churn of
    -- create/deactivate/create. If a future session wants deactivated tiers to
    -- free a slot, that's an explicit product decision.
    SELECT count(*) INTO v_tier_count
      FROM public.gathering_tier
     WHERE gathering_id = p_gathering_id;

    IF v_tier_count >= 8 THEN
        RAISE EXCEPTION 'Gathering % already has % tiers (max 8 per Vol 14 Ch2)',
            p_gathering_id, v_tier_count
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.gathering_tier (
        gathering_id,
        tier_name,
        price_ugx,
        capacity
    )
    VALUES (
        p_gathering_id,
        p_tier_name,
        p_price_ugx,
        p_capacity
    )
    RETURNING id INTO v_tier_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'GatheringTier', v_tier_id, 'GatheringTierCreated', 1,
        jsonb_build_object(
            'tier_id',      v_tier_id,
            'gathering_id', p_gathering_id,
            'tier_name',    p_tier_name,
            'price_ugx',    p_price_ugx,
            'capacity',     p_capacity,
            'organiser_id', v_person_id
        ),
        jsonb_build_object('source', 'rpc:create_tier', 'version', 1),
        v_person_id
    );

    RETURN v_tier_id;
END;
$$;

-- Supabase auto-grants EXECUTE to PUBLIC (covers anon) on every new function.
-- Revoke that, then grant narrowly to authenticated only.
REVOKE EXECUTE ON FUNCTION public.create_tier(UUID, TEXT, BIGINT, INT) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_tier(UUID, TEXT, BIGINT, INT) TO authenticated;
