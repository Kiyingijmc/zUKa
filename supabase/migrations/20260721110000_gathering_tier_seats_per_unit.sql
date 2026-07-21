-- Migration: gathering_tier_seats_per_unit
-- Session: S072 (tier-admits-count) — Slice B1, tier authoring surface ONLY.
--
-- Capability: Give a tier a real party size. Today every purchase unit seats
--             exactly one person, so a "Table of 8" is 8 tickets by naming
--             convention + gate-staff judgement. seats_per_unit lets a
--             Couple/Family/Table tier mean what it says.
--
-- Vocabulary (fix it here so a future reader NEVER conflates the two counts):
--   * seats_per_unit  = "Capacity"  = seats per unit/table            (NEW, this migration)
--   * capacity        = "Units"     = number-of-tables (units on sale) (existing, UNTOUCHED)
--
-- Scope: TIER AUTHORING ONLY. Ticket inheritance (ticket.seats_per_unit) and
--        scanner party-admission ("5 of 8") are LATER slices (paired with
--        scanner D0, the only consumer) — deliberately NOT touched here, which
--        keeps this session off the money-critical ticket-issue paths.
--
-- Signature change on BOTH create_tier and amend_tier (a trailing param changes
--   the argument list) ⇒ DROP + recreate, NOT CREATE OR REPLACE. Grants are
--   re-asserted after each (Supabase auto-grants EXECUTE to PUBLIC on a fresh
--   CREATE — the auto-grant trap), and every exact-signature reference in the
--   suites is reconciled (s008/s048 create_tier ACL, s059 amend_tier ACL, and
--   the s018_15 amend_tier_teeth twin).
--
-- DERIVED FROM THE LIVE FUNCTION BODIES (pg_get_functiondef at build time), NOT
--   a historical migration file (trap-9 / §4a). Changes vs live create_tier:
--     (1) new trailing param p_seats_per_unit integer DEFAULT 1;
--     (2) a range guard (1..50), matching the price/capacity validation style;
--     (3) seats_per_unit added to the INSERT column list + VALUES;
--     (4) seats_per_unit added to the GatheringTierCreated payload as an
--         ADDITIVE field only (ADR-015 — the existing payload is not restructured).
--   Changes vs live amend_tier:
--     (1) new trailing param p_seats_per_unit integer DEFAULT NULL (sentinel:
--         NULL = unchanged, same convention as the other three fields);
--     (2) it participates in the "at least one field provided" guard;
--     (3) a range guard (1..50) when non-NULL;
--     (4) seats_per_unit added to the partial UPDATE (COALESCE), to the
--         before/after changes payload, and to the RETURNS TABLE + final RETURN.
--   Everything else in both bodies is byte-preserved.
--
-- Authority:  Vol 14 Ch2 (Ticketing / tiers) · ADR-015 (append-only, additive
--             payload field) · SOUL.md (price_ugx BIGINT UGX) · S048 idempotency
--             (client_key preserved) · S074 signature-blast-radius lesson.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1) The column. Backfills existing rows to 1 via the DEFAULT → today's
--    single-admission behaviour is byte-identical. capacity is left untouched.
-- ---------------------------------------------------------------------------
ALTER TABLE public.gathering_tier
    ADD COLUMN IF NOT EXISTS seats_per_unit INT NOT NULL DEFAULT 1
        CONSTRAINT gathering_tier_seats_per_unit_chk CHECK (seats_per_unit BETWEEN 1 AND 50);

COMMENT ON COLUMN public.gathering_tier.seats_per_unit IS
    'Party size per purchase unit — "Capacity" in the UI: how many people ONE unit '
    'of this tier admits (Couple=2, Family=4, Table of 8=8). DEFAULT 1 = today''s '
    'single-admission behaviour. Do NOT conflate with the capacity column, which is '
    '"Units" = number-of-tables/units on sale (NOT renamed, NOT this column).';

-- ---------------------------------------------------------------------------
-- 2) create_tier — DROP + recreate with p_seats_per_unit (DEFAULT 1).
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.create_tier(uuid, text, bigint, integer, uuid);

CREATE FUNCTION public.create_tier(
    p_gathering_id  uuid,
    p_tier_name     text,
    p_price_ugx     bigint,
    p_capacity      integer,
    p_client_key    uuid,
    p_seats_per_unit integer DEFAULT 1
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

    -- Party size (seats per unit) — 1..50 (matches the table CHECK). NULL is
    -- rejected outright: the column is NOT NULL and the caller must pass a real
    -- size (the DEFAULT 1 only applies when the arg is OMITTED, not when it is
    -- explicitly NULL).
    IF p_seats_per_unit IS NULL OR p_seats_per_unit < 1 OR p_seats_per_unit > 50 THEN
        RAISE EXCEPTION 'seats_per_unit must be between 1 and 50 (got %)', p_seats_per_unit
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
        client_key,
        seats_per_unit
    )
    VALUES (
        p_gathering_id,
        p_tier_name,
        p_price_ugx,
        p_capacity,
        p_client_key,
        p_seats_per_unit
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
            'tier_id',        v_tier_id,
            'gathering_id',   p_gathering_id,
            'tier_name',      p_tier_name,
            'price_ugx',      p_price_ugx,
            'capacity',       p_capacity,
            'seats_per_unit', p_seats_per_unit,
            'organiser_id',   v_person_id
        ),
        jsonb_build_object('source', 'rpc:create_tier', 'version', 1),
        v_person_id
    );

    RETURN v_tier_id;
END;
$function$;

-- Re-assert grants after DROP+recreate (Supabase auto-grants EXECUTE to PUBLIC).
REVOKE EXECUTE ON FUNCTION public.create_tier(uuid, text, bigint, integer, uuid, integer) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_tier(uuid, text, bigint, integer, uuid, integer) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3) amend_tier — DROP + recreate with p_seats_per_unit (DEFAULT NULL sentinel).
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.amend_tier(uuid, text, bigint, integer);

CREATE FUNCTION public.amend_tier(
    p_tier_id       uuid,
    p_tier_name     text    DEFAULT NULL,
    p_price_ugx     bigint  DEFAULT NULL,
    p_capacity      integer DEFAULT NULL,
    p_seats_per_unit integer DEFAULT NULL
)
RETURNS TABLE(tier_id uuid, tier_name text, price_ugx bigint, capacity integer, seats_per_unit integer, tickets_sold integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_uid    UUID;
    v_person_id     UUID;
    v_gathering_id  UUID;
    v_vendor_cat    UUID;
    v_organiser_id  UUID;
    v_old_name      TEXT;
    v_old_price     BIGINT;
    v_old_capacity  INT;
    v_old_seats     INT;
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
    IF p_tier_name IS NULL AND p_price_ugx IS NULL AND p_capacity IS NULL
       AND p_seats_per_unit IS NULL THEN
        RAISE EXCEPTION 'amend_tier: at least one of p_tier_name, p_price_ugx, p_capacity, p_seats_per_unit must be provided'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Lock the target row FIRST (same row the purchase engine serializes on), so
    -- the capacity floor below is checked against a tickets_sold that cannot move
    -- under us. Read the current values for the before/after payload in the same
    -- shot.
    SELECT gt.gathering_id, gt.vendor_category_id, gt.tier_name,
           gt.price_ugx, gt.capacity, gt.seats_per_unit, gt.tickets_sold
      INTO v_gathering_id, v_vendor_cat, v_old_name,
           v_old_price, v_old_capacity, v_old_seats, v_tickets_sold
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

    -- Party size guard (only when a change is requested). NULL = unchanged;
    -- otherwise 1..50 (matches the table CHECK + create_tier).
    IF p_seats_per_unit IS NOT NULL THEN
        IF p_seats_per_unit < 1 OR p_seats_per_unit > 50 THEN
            RAISE EXCEPTION 'seats_per_unit must be between 1 and 50 (got %)', p_seats_per_unit
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    -- Apply the partial update (COALESCE = leave unchanged on NULL). updated_at is
    -- maintained by the existing gathering_tier_set_updated_at BEFORE-UPDATE trigger.
    UPDATE public.gathering_tier gt
       SET tier_name      = COALESCE(p_tier_name, gt.tier_name),
           price_ugx      = COALESCE(p_price_ugx, gt.price_ugx),
           capacity       = COALESCE(p_capacity,  gt.capacity),
           seats_per_unit = COALESCE(p_seats_per_unit, gt.seats_per_unit)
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
    IF p_seats_per_unit IS NOT NULL THEN
        v_changes := v_changes || jsonb_build_object(
            'seats_per_unit', jsonb_build_object('before', v_old_seats, 'after', p_seats_per_unit));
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
    SELECT gt.id, gt.tier_name, gt.price_ugx, gt.capacity, gt.seats_per_unit, gt.tickets_sold
      FROM public.gathering_tier gt
     WHERE gt.id = p_tier_id;
END $function$;

-- Re-assert grants after DROP+recreate (Supabase auto-grants EXECUTE to PUBLIC).
REVOKE EXECUTE ON FUNCTION public.amend_tier(uuid, text, bigint, integer, integer)
    FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.amend_tier(uuid, text, bigint, integer, integer) TO authenticated;
