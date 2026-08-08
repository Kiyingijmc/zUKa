-- Migration: guard_organiser_write_rpcs
-- Spec: docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md §3.6
-- ORR §2.1. Organiser-write half of the FAILS CLOSED posture.
--
-- create_gathering · create_tier · amend_tier · go_live · attach_gathering_poster
--
-- METHOD: bodies dumped from live pg_get_functiondef, re-emitted with
-- BYTE-IDENTICAL signatures. No DROP, so grants and exact-signature test teeth
-- survive. Verified by a has_function_privilege snapshot diffed before/after —
-- an accidental overload would ADD rows, a lost grant would flip a flag.
--
-- Verified 2026-08-08: NO Edge Function calls any of these five (only
-- flutterwave-webhook calls a guarded RPC, and that is confirm_ticket_payment,
-- exempted in 20260807100003). So guarding them cannot break a server path.
--
-- One line added to each body, first inside the outermost BEGIN:
--     PERFORM public._assert_client_contract();

-- ===================== create_gathering =====================
CREATE OR REPLACE FUNCTION public.create_gathering(p_organiser_id uuid, p_venue_id uuid, p_title text, p_starts_at timestamp with time zone, p_ends_at timestamp with time zone, p_gathering_types text[], p_gathering_medium text, p_client_key uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_uid        UUID;
    v_caller_person_id  UUID;
    v_gathering_id      UUID;
BEGIN
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
    -- Auth guard: verify caller is authenticated and has a Person record
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to create a gathering'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_caller_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Impersonation guard: caller-supplied organiser must be the calling person
    IF v_caller_person_id <> p_organiser_id THEN
        RAISE EXCEPTION 'p_organiser_id % does not match the authenticated person % (impersonation blocked)',
            p_organiser_id, v_caller_person_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Idempotency key is required (A1). A signature cannot express NOT NULL, so
    -- guard it here: without a key there is no converge target and a retry would
    -- silently double-create — the exact bug this closes.
    IF p_client_key IS NULL THEN
        RAISE EXCEPTION 'p_client_key is required (idempotency key)'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Cardinality guard (S060): a gathering carries 1..6 experience types. A
    -- signature cannot express the bound, so enforce it here with a readable
    -- message rather than surfacing the raw gathering_types_cardinality_chk.
    IF p_gathering_types IS NULL
       OR cardinality(p_gathering_types) < 1
       OR cardinality(p_gathering_types) > 6 THEN
        RAISE EXCEPTION 'p_gathering_types must contain between 1 and 6 values (got %)',
            COALESCE(cardinality(p_gathering_types), 0)
            USING ERRCODE = 'check_violation';
    END IF;
    -- RS060-F3: reject a NULL element explicitly (cardinality alone would pass
    -- ARRAY[NULL]) — a readable message here, the table CHECK as the backstop.
    IF array_position(p_gathering_types, NULL) IS NOT NULL THEN
        RAISE EXCEPTION 'p_gathering_types must not contain a NULL element'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Duration guard (mirrors the table's gathering_ends_after_starts_chk with
    -- a readable message, rather than surfacing a raw constraint violation).
    IF p_ends_at <= p_starts_at THEN
        RAISE EXCEPTION 'p_ends_at % must be after p_starts_at %', p_ends_at, p_starts_at
            USING ERRCODE = 'check_violation';
    END IF;

    -- Idempotency (A1): the client mints one p_client_key per form-fill, stable
    -- across timeout retries. On the genuine first insert we create the row and
    -- append the event below; a converged replay (same organiser + key) hits the
    -- partial unique index, inserts nothing, and returns the existing id WITHOUT
    -- a second GatheringCreated event (ADR-015). There is no parent row to lock
    -- here, so ON CONFLICT is the sole race guard: a concurrent same-key caller
    -- BLOCKS on the unique index, then converges once the winner commits.
    INSERT INTO public.gathering (
        organiser_id,
        venue_id,
        title,
        starts_at,
        ends_at,
        gathering_types,
        gathering_medium,
        status,
        is_discoverable,
        client_key
    )
    VALUES (
        p_organiser_id,
        p_venue_id,
        p_title,
        p_starts_at,
        p_ends_at,
        p_gathering_types,
        p_gathering_medium,
        'DRAFT',
        false,
        p_client_key
    )
    ON CONFLICT (organiser_id, client_key) WHERE client_key IS NOT NULL
        DO NOTHING
    RETURNING id INTO v_gathering_id;

    -- Converged replay: the row already existed for this (organiser, client_key).
    -- Return its id and emit NO second event.
    IF v_gathering_id IS NULL THEN
        SELECT id INTO v_gathering_id
          FROM public.gathering
         WHERE organiser_id = p_organiser_id
           AND client_key   = p_client_key;

        -- DO NOTHING fired, so a conflicting row exists — under READ COMMITTED
        -- (PostgREST's default) this re-SELECT takes a fresh snapshot and always
        -- finds it. Under REPEATABLE READ it could read an older snapshot and miss
        -- it. Raise rather than return NULL: a silent NULL surfaces three layers
        -- away as a Dart cast failure on `id as String`, with nothing to diagnose.
        IF v_gathering_id IS NULL THEN
            RAISE EXCEPTION
                'create_gathering: converge re-SELECT found no row for (organiser %, client_key %) after ON CONFLICT DO NOTHING — unexpected isolation level?',
                p_organiser_id, p_client_key
                USING ERRCODE = 'internal_error';
        END IF;

        RETURN v_gathering_id;
    END IF;

    -- Genuine first insert — append GatheringCreated in the same txn (Outbox /
    -- ADR-015). Emitted on the success path only; nothing raises after it.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Gathering', v_gathering_id, 'GatheringCreated', 1,
        jsonb_build_object(
            'gathering_id',     v_gathering_id,
            'organiser_id',     p_organiser_id,
            'venue_id',         p_venue_id,
            'title',            p_title,
            'starts_at',        p_starts_at,
            'ends_at',          p_ends_at,
            'gathering_types',  p_gathering_types,
            'gathering_medium', p_gathering_medium,
            'status',           'DRAFT'
        ),
        jsonb_build_object('source', 'rpc:create_gathering', 'version', 4),
        p_organiser_id
    );

    RETURN v_gathering_id;
END;
$function$

;

-- ===================== create_tier =====================
CREATE OR REPLACE FUNCTION public.create_tier(p_gathering_id uuid, p_tier_name text, p_price_ugx bigint, p_capacity integer, p_client_key uuid, p_seats_per_unit integer DEFAULT 1)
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
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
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
$function$

;

-- ===================== amend_tier =====================
CREATE OR REPLACE FUNCTION public.amend_tier(p_tier_id uuid, p_tier_name text DEFAULT NULL::text, p_price_ugx bigint DEFAULT NULL::bigint, p_capacity integer DEFAULT NULL::integer, p_seats_per_unit integer DEFAULT NULL::integer)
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
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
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
END $function$

;

-- ===================== go_live =====================
CREATE OR REPLACE FUNCTION public.go_live(p_gathering_id uuid)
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
BEGIN
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
    -- Auth guard
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to go live'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Gather + lock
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

    -- State guard
    IF v_status NOT IN ('PUBLISHED', 'ACTIVE') THEN
        RAISE EXCEPTION 'Gathering % cannot go live from status % (must be PUBLISHED or ACTIVE)',
            p_gathering_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.gathering
       SET status     = 'LIVE',
           version    = version + 1,
           updated_at = now()
     WHERE id = p_gathering_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Gathering', p_gathering_id, 'GatheringWentLive', 1,
        jsonb_build_object(
            'gathering_id', p_gathering_id,
            'organiser_id', v_person_id,
            'status',       'LIVE'
        ),
        jsonb_build_object('source', 'rpc:go_live', 'version', 2),
        v_person_id
    );

    RETURN p_gathering_id;
END;
$function$

;

-- ===================== attach_gathering_poster =====================
CREATE OR REPLACE FUNCTION public.attach_gathering_poster(p_gathering_id uuid, p_object_path text)
 RETURNS TABLE(gathering_id uuid, poster_object_path text, poster_updated_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    -- ≤ 80 KB hero budget (binary KiB; the bucket backstop is 96 KiB in the parent).
    c_max_bytes    CONSTANT BIGINT := 81920;
    c_allowed_mime CONSTANT TEXT[] := ARRAY['image/jpeg','image/webp','image/png'];

    v_caller_uid   UUID;
    v_person_id    UUID;
    v_organiser_id UUID;
    v_size         BIGINT;
    v_mime         TEXT;
    v_updated_at   TIMESTAMPTZ;
BEGIN
    PERFORM public._assert_client_contract();   -- N-1 guard (ORR §2.1)
    -- Auth guard: authenticated Person only.
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to attach a poster'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Ownership: the caller must be the organiser of this gathering.
    SELECT g.organiser_id INTO v_organiser_id
      FROM public.gathering g
     WHERE g.id = p_gathering_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % does not exist', p_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;
    IF v_organiser_id <> v_person_id THEN
        RAISE EXCEPTION 'Only the organiser may attach this gathering''s poster'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Path must be present and must live under THIS gathering's folder — a poster
    -- reference cannot point at another gathering's object.
    IF p_object_path IS NULL OR btrim(p_object_path) = '' THEN
        RAISE EXCEPTION 'Poster object path is required'
            USING ERRCODE = 'check_violation';
    END IF;
    IF (storage.foldername(p_object_path))[1] IS DISTINCT FROM p_gathering_id::text THEN
        RAISE EXCEPTION 'Poster object path % is not under gathering %', p_object_path, p_gathering_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Object must actually exist in the bucket (uploaded before attach), and satisfy
    -- the budget + mime invariants read from its Storage metadata.
    SELECT (o.metadata->>'size')::bigint, (o.metadata->>'mimetype')
      INTO v_size, v_mime
      FROM storage.objects o
     WHERE o.bucket_id = 'gathering-poster'
       AND o.name = p_object_path;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No uploaded object at % in gathering-poster — upload before attaching', p_object_path
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_size IS NULL THEN
        RAISE EXCEPTION 'Uploaded object % has no recorded size', p_object_path
            USING ERRCODE = 'check_violation';
    END IF;
    IF v_size > c_max_bytes THEN
        RAISE EXCEPTION 'Poster is % bytes — over the % byte hero budget; compress before uploading', v_size, c_max_bytes
            USING ERRCODE = 'ZK413';   -- payload too large (product budget)
    END IF;
    IF v_mime IS NULL OR NOT (v_mime = ANY (c_allowed_mime)) THEN
        RAISE EXCEPTION 'Poster mime % is not an allowed image type', COALESCE(v_mime, '(none)')
            USING ERRCODE = 'check_violation';
    END IF;

    -- Set the reference (the durable row change).
    UPDATE public.gathering
       SET poster_object_path = p_object_path,
           poster_updated_at  = now()
     WHERE id = p_gathering_id
    -- Qualify the RETURNING col: RETURNS TABLE names it as an implicit OUT var too,
    -- so a bare `poster_updated_at` is ambiguous (table column vs output column).
    RETURNING gathering.poster_updated_at INTO v_updated_at;

    -- Append GatheringPosterAttached AFTER the row is durable, success path only
    -- (ADR-015 rollback-trap): every RAISE above returns before we reach here.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Gathering',
        p_gathering_id,
        'GatheringPosterAttached',
        1,
        jsonb_build_object(
            'gathering_id', p_gathering_id,
            'object_path',  p_object_path,
            'size_bytes',   v_size,
            'mimetype',     v_mime,
            'attached_by',  v_person_id
        ),
        jsonb_build_object('source', 'rpc:attach_gathering_poster', 'version', 1),
        v_person_id
    );

    RETURN QUERY SELECT p_gathering_id, p_object_path, v_updated_at;
END;
$function$

;
