-- Migration: fn_create_tier_idempotency
-- Session: S048 (hosting-idempotency-client-key)
--
-- Capability: Add an idempotency client_key to create_tier (Hosting robustness
--             A1). A dropped response + a re-tap must no longer duplicate a tier
--             — a converged replay returns the existing id and emits NO second
--             GatheringTierCreated event (ADR-015).
--
-- Signature change ⇒ DROP + recreate; grants re-asserted after (REVOKE FROM
--   PUBLIC discipline; verified live via has_function_privilege in s034).
--
-- DERIVED FROM THE LIVE FUNCTION BODY (pg_get_functiondef at build time), NOT a
--   historical migration file (trap-9 / §4a). Changes vs live:
--     (1) new trailing param p_client_key UUID (+ a NULL guard);
--     (2) an idempotency early-return, placed AFTER the ownership/state guards but
--         BEFORE the 8-tier cap count — so replaying the 8th tier CONVERGES
--         instead of tripping the cap (count is already 8 on the retry). The
--         check runs while HOLDING the parent FOR UPDATE lock, so it serializes
--         against a concurrent same-key caller;
--     (3) client_key added to the INSERT + an ON CONFLICT converge backstop;
--     (4) the GatheringTierCreated event fires ONLY on the genuine first insert.
--   Everything else (auth/ownership/state guards, the 8-cap, price/capacity
--   validation, payload, metadata version 1) is byte-preserved. s034 diffs
--   live-before vs live-after to prove only these hunks changed.
--
-- Concurrency note: the parent FOR UPDATE lock (the existing 8-cap race guard)
--   fully serializes same-gathering create_tier calls, so the early SELECT within
--   the lock is the PRIMARY converge path (it sees a committed same-key tier). The
--   ON CONFLICT is a backstop that keeps a duplicate impossible at the storage
--   layer even if that lock were ever refactored away.
--
-- Authority:  Design spec 2026-07-16-hosting-robustness-design.md §2 (A1)
--             Vol 14 Ch2 (8-tier cap) · ADR-015 · SOUL.md (price_ugx BIGINT UGX)
--
-- Forward-only. No rollback migration.

DROP FUNCTION IF EXISTS public.create_tier(uuid, text, bigint, integer);

CREATE FUNCTION public.create_tier(
    p_gathering_id  uuid,
    p_tier_name     text,
    p_price_ugx     bigint,
    p_capacity      integer,
    p_client_key    uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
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

    -- Idempotency key is required (A1) — no key, no converge target (see
    -- create_gathering for the rationale).
    IF p_client_key IS NULL THEN
        RAISE EXCEPTION 'p_client_key is required (idempotency key)'
            USING ERRCODE = 'check_violation';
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

    -- Idempotency (A1): a converged replay of the SAME form-fill returns the
    -- existing tier and emits NO second event. Checked while HOLDING the parent
    -- FOR UPDATE lock (so a concurrent same-key caller is serialized behind us)
    -- and BEFORE the 8-cap count below, so replaying the 8th tier converges
    -- instead of tripping the cap (count would already be 8 on the retry).
    SELECT id INTO v_tier_id
      FROM public.gathering_tier
     WHERE gathering_id = p_gathering_id
       AND client_key   = p_client_key;
    IF FOUND THEN
        RETURN v_tier_id;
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
        capacity,
        client_key
    )
    VALUES (
        p_gathering_id,
        p_tier_name,
        p_price_ugx,
        p_capacity,
        p_client_key
    )
    ON CONFLICT (gathering_id, client_key) WHERE client_key IS NOT NULL
        DO NOTHING
    RETURNING id INTO v_tier_id;

    -- Converge backstop: a concurrent same-key racer beat us past the lock (only
    -- reachable if the FOR UPDATE serialization above is ever removed). Return the
    -- existing tier and emit no event.
    IF v_tier_id IS NULL THEN
        SELECT id INTO v_tier_id
          FROM public.gathering_tier
         WHERE gathering_id = p_gathering_id
           AND client_key   = p_client_key;

        -- Same reasoning as create_gathering's converge re-SELECT: DO NOTHING
        -- fired, so the row exists; only a non-READ-COMMITTED snapshot could hide
        -- it. Raise loudly rather than return a NULL that surfaces as a Dart cast
        -- failure at the client.
        IF v_tier_id IS NULL THEN
            RAISE EXCEPTION
                'create_tier: converge re-SELECT found no row for (gathering %, client_key %) after ON CONFLICT DO NOTHING — unexpected isolation level?',
                p_gathering_id, p_client_key
                USING ERRCODE = 'internal_error';
        END IF;

        RETURN v_tier_id;
    END IF;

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
$function$;

-- Re-assert grants after DROP+recreate (Supabase auto-grants EXECUTE to PUBLIC).
REVOKE EXECUTE ON FUNCTION public.create_tier(uuid, text, bigint, integer, uuid) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_tier(uuid, text, bigint, integer, uuid) TO authenticated;
