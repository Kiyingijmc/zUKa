-- ============================================================================
-- S060 · gathering type: single-value → multi-select (1–6) array, backend
-- ============================================================================
-- WHAT: an organiser may tag a gathering with 1–6 experience types instead of
-- exactly one. This replaces the scalar `gathering.gathering_type TEXT` column
-- with `gathering_types TEXT[]` (cardinality 1..6), and reshapes every reader
-- and the single writer accordingly. Unblocks the client chip-UI session
-- (`gathering-experiences-client`, F-track).
--
-- NAMING RULING (ADR-011 precedent, no new ADR filed): the schema, RPC params,
-- and event payloads keep the name `gathering_type(s)` — never `experience_type`
-- — so the DB/semantic layer never collides with Vol 03 "Experience Capital".
-- The word "Experiences" may appear ONLY in the client's UI label (that
-- session's concern). Just as ADR-011 lets the UI say "Events" while the schema
-- says `gathering`, the UI may say "Experiences" while the schema says
-- `gathering_types`.
--
-- ORDER (deliberate — resolves the empty-array-vs-CHECK contradiction; there is
-- NO column default, so `'{}'` cardinality-0 can never be minted to violate the
-- CHECK):
--   1. ADD gathering_types TEXT[]  nullable, no default (the ADD invents nothing)
--   2. backfill from the old singular column
--   3. guard: fail loudly if any row still has no type (NULL-legacy handling)
--   4. SET NOT NULL + CHECK (cardinality BETWEEN 1 AND 6)   — no DEFAULT
--   5. reshape the 4 functions to project/accept the array
--   6. DROP the old singular column (no dependents remain after step 5)
-- Forward-only; no down-migration (project convention). `supabase db reset`
-- (clean apply) is the proof this ordering is correct.
--
-- BYTE-PRESERVATION (trap-9 corollary): the 4 function bodies below are derived
-- from the LIVE `pg_get_functiondef()` at build time (create_gathering @ S051
-- idempotency, discovery_feed @ S055 venue-geo, discovery_feed_nearby @ S058
-- null-coords, gathering_detail @ S057 poster-path) — not retyped from a
-- historical migration file. The only hunks are the gathering_type → array ones.
-- ============================================================================

-- ─── 1. add the array column (nullable, no default) ────────────────────────
ALTER TABLE public.gathering
    ADD COLUMN gathering_types TEXT[];

-- ─── 2. backfill from the singular column ──────────────────────────────────
UPDATE public.gathering
   SET gathering_types = ARRAY[gathering_type]
 WHERE gathering_type IS NOT NULL;

-- ─── 3. NULL-legacy guard (explicit handling) ──────────────────────────────
-- The old column was nullable (20260630130002_gathering.sql:59), so a type-less
-- row is representable. The only writer (create_gathering) has ALWAYS required a
-- type param, so on a clean apply none exist — but we prove it rather than let a
-- NULL silently become a cardinality-0 array that then fails the CHECK below.
DO $guard$
BEGIN
    IF EXISTS (SELECT 1 FROM public.gathering WHERE gathering_types IS NULL) THEN
        RAISE EXCEPTION
            'S060 backfill: % gathering row(s) have a NULL gathering_type and cannot be mapped to a 1..6 array — investigate before migrating',
            (SELECT count(*) FROM public.gathering WHERE gathering_types IS NULL)
            USING ERRCODE = 'check_violation';
    END IF;
END
$guard$;

-- ─── 4. constrain: NOT NULL + cardinality 1..6 (NO default) ────────────────
-- RS060-F3: cardinality() counts elements, it does not inspect them —
-- cardinality(ARRAY[NULL]::text[]) = 1, so a phantom NULL-element type would
-- otherwise pass both this CHECK and the create_gathering guard and persist as
-- a gathering whose only "type" is NULL. One extra predicate is the DB backstop;
-- element-vocabulary validation stays the client session's concern.
ALTER TABLE public.gathering
    ALTER COLUMN gathering_types SET NOT NULL,
    ADD CONSTRAINT gathering_types_cardinality_chk
        CHECK (cardinality(gathering_types) BETWEEN 1 AND 6
               AND array_position(gathering_types, NULL) IS NULL);

-- ============================================================================
-- 5. reshape the functions (all reference gathering_types after this block; the
--    old column then has no dependents and step 6 drops it cleanly)
-- ============================================================================

-- ─── 5a. create_gathering (writer) ─────────────────────────────────────────
-- Param p_gathering_type TEXT → p_gathering_types TEXT[]; a param-type change
-- forbids CREATE OR REPLACE, so DROP (old signature) then CREATE. Validate 1..6
-- inside the function before insert. Payload emits `gathering_types` (array).
DROP FUNCTION IF EXISTS public.create_gathering(
    uuid, uuid, text, timestamptz, timestamptz, text, text, uuid
);
CREATE FUNCTION public.create_gathering(
    p_organiser_id   uuid,
    p_venue_id       uuid,
    p_title          text,
    p_starts_at      timestamptz,
    p_ends_at        timestamptz,
    p_gathering_types text[],
    p_gathering_medium text,
    p_client_key     uuid
)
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
$function$;

-- Re-assert grants after DROP+recreate. Supabase auto-grants EXECUTE to PUBLIC
-- (covers anon) on a fresh function; revoke that, then grant narrowly.
REVOKE EXECUTE ON FUNCTION public.create_gathering(
    uuid, uuid, text, timestamptz, timestamptz, text[], text, uuid
) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_gathering(
    uuid, uuid, text, timestamptz, timestamptz, text[], text, uuid
) TO authenticated;

-- ─── 5b. discovery_feed (reader) ───────────────────────────────────────────
-- RETURNS TABLE shape changes (gathering_type text → gathering_types text[]),
-- which forbids CREATE OR REPLACE → DROP + CREATE. Re-grant anon+authenticated+
-- service_role (REVOKE ALL FROM PUBLIC first — the fresh function auto-grants).
DROP FUNCTION IF EXISTS public.discovery_feed(INT, INT);
CREATE FUNCTION public.discovery_feed(
    p_limit_n  INT DEFAULT 20,
    p_offset_n INT DEFAULT 0
)
RETURNS TABLE (
    id            uuid,
    title         text,
    gathering_types  text[],
    gathering_medium text,
    starts_at     timestamptz,
    ends_at       timestamptz,
    status        text,
    venue_id      uuid,
    max_capacity  integer,
    min_price_ugx bigint,
    venue_lat     double precision,
    venue_lng     double precision
)
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
    SELECT
        g.id,
        g.title,
        g.gathering_types,
        g.gathering_medium,
        g.starts_at,
        g.ends_at,
        g.status,
        g.venue_id,
        g.max_capacity,
        (
            SELECT MIN(t.price_ugx)
              FROM public.gathering_tier t
             WHERE t.gathering_id = g.id
               AND t.is_active = true
               AND t.vendor_category_id IS NULL   -- RS024-F1: vendor tiers are not ticket prices
        ) AS min_price_ugx,
        CASE WHEN v.geo IS NOT NULL THEN ST_Y(v.geo::geometry) END AS venue_lat,
        CASE WHEN v.geo IS NOT NULL THEN ST_X(v.geo::geometry) END AS venue_lng
    FROM public.gathering g
    LEFT JOIN public.venue v ON v.id = g.venue_id
    WHERE g.is_discoverable = true
      AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
    ORDER BY g.starts_at ASC
    LIMIT  GREATEST(1, LEAST(COALESCE(p_limit_n, 20), 50))
    OFFSET GREATEST(0, COALESCE(p_offset_n, 0));
$function$;

REVOKE ALL     ON FUNCTION public.discovery_feed(INT, INT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.discovery_feed(INT, INT) TO anon, authenticated, service_role;

-- ─── 5c. discovery_feed_nearby (reader) ────────────────────────────────────
-- RETURNS TABLE shape change → DROP + CREATE. gathering_types projected in all
-- three UNION branches (live_now / ranked / digital_only). Re-grant to match:
-- anon + authenticated + service_role.
DROP FUNCTION IF EXISTS public.discovery_feed_nearby(DOUBLE PRECISION, DOUBLE PRECISION, INT);
CREATE FUNCTION public.discovery_feed_nearby(
    p_lat     DOUBLE PRECISION DEFAULT NULL,
    p_lng     DOUBLE PRECISION DEFAULT NULL,
    p_limit_n INT DEFAULT 20
)
RETURNS TABLE (
    id            uuid,
    title         text,
    gathering_types  text[],
    gathering_medium text,
    starts_at     timestamptz,
    ends_at       timestamptz,
    status        text,
    venue_id      uuid,
    max_capacity  integer,
    min_price_ugx bigint,
    is_live       boolean,
    distance_km   double precision,
    score         double precision,
    section       text,
    venue_lat     double precision,
    venue_lng     double precision
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_point       geography;
    v_radius_m    DOUBLE PRECISION;
    v_ranked_ct   INT;
BEGIN
    v_point := ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography;

    v_radius_m := 5000;

    SELECT count(*) INTO v_ranked_ct
      FROM public.gathering g
      JOIN public.venue vn ON vn.id = g.venue_id
     WHERE g.is_discoverable = true
       AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
       AND g.status <> 'LIVE'
       AND vn.geo IS NOT NULL
       AND ST_DWithin(vn.geo, v_point, v_radius_m);

    IF v_ranked_ct < 5 THEN
        v_radius_m := 10000;
        SELECT count(*) INTO v_ranked_ct
          FROM public.gathering g
          JOIN public.venue vn ON vn.id = g.venue_id
         WHERE g.is_discoverable = true
           AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
           AND g.status <> 'LIVE'
           AND vn.geo IS NOT NULL
           AND ST_DWithin(vn.geo, v_point, v_radius_m);
    END IF;

    IF v_ranked_ct < 5 THEN
        v_radius_m := NULL;
    END IF;

    RETURN QUERY
    SELECT * FROM (
    -- ================= live_now =================
    SELECT * FROM (
        SELECT
            g.id,
            g.title,
            g.gathering_types,
            g.gathering_medium,
            g.starts_at,
            g.ends_at,
            g.status,
            g.venue_id,
            g.max_capacity,
            (SELECT MIN(t.price_ugx) FROM public.gathering_tier t
              WHERE t.gathering_id = g.id AND t.is_active = true
                AND t.vendor_category_id IS NULL) AS min_price_ugx,
            true AS is_live,
            CASE WHEN vn.geo IS NOT NULL
                 THEN ST_Distance(vn.geo, v_point) / 1000.0
                 ELSE NULL END AS distance_km,
            NULL::DOUBLE PRECISION AS score,
            'live_now'::TEXT AS section,
            CASE WHEN vn.geo IS NOT NULL THEN ST_Y(vn.geo::geometry) END AS venue_lat,
            CASE WHEN vn.geo IS NOT NULL THEN ST_X(vn.geo::geometry) END AS venue_lng
        FROM public.gathering g
        LEFT JOIN public.venue vn ON vn.id = g.venue_id
        WHERE g.is_discoverable = true
          AND g.status = 'LIVE'
        ORDER BY distance_km ASC NULLS LAST, g.starts_at ASC, g.id
        LIMIT 50
    ) live_section

    UNION ALL

    -- ================= ranked =================
    SELECT * FROM (
        SELECT
            g.id,
            g.title,
            g.gathering_types,
            g.gathering_medium,
            g.starts_at,
            g.ends_at,
            g.status,
            g.venue_id,
            g.max_capacity,
            (SELECT MIN(t.price_ugx) FROM public.gathering_tier t
              WHERE t.gathering_id = g.id AND t.is_active = true
                AND t.vendor_category_id IS NULL) AS min_price_ugx,
            false AS is_live,
            ST_Distance(vn.geo, v_point) / 1000.0 AS distance_km,
            (
                GREATEST(0, 1 - (ST_Distance(vn.geo, v_point)
                                 / COALESCE(v_radius_m, 50000))) * 0.55
                +
                GREATEST(0, LEAST(1,
                    1 - (EXTRACT(EPOCH FROM (g.starts_at - now())) / (14 * 86400.0))
                )) * 0.45
            )::DOUBLE PRECISION AS score,
            'ranked'::TEXT AS section,
            CASE WHEN vn.geo IS NOT NULL THEN ST_Y(vn.geo::geometry) END AS venue_lat,
            CASE WHEN vn.geo IS NOT NULL THEN ST_X(vn.geo::geometry) END AS venue_lng
        FROM public.gathering g
        JOIN public.venue vn ON vn.id = g.venue_id
        WHERE g.is_discoverable = true
          AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
          AND g.status <> 'LIVE'
          AND vn.geo IS NOT NULL
          AND (v_radius_m IS NULL OR ST_DWithin(vn.geo, v_point, v_radius_m))
        ORDER BY score DESC
        LIMIT GREATEST(1, LEAST(COALESCE(p_limit_n, 20), 50))
    ) ranked_section

    UNION ALL

    -- ================= digital_only =================
    SELECT * FROM (
        SELECT
            g.id,
            g.title,
            g.gathering_types,
            g.gathering_medium,
            g.starts_at,
            g.ends_at,
            g.status,
            g.venue_id,
            g.max_capacity,
            (SELECT MIN(t.price_ugx) FROM public.gathering_tier t
              WHERE t.gathering_id = g.id AND t.is_active = true
                AND t.vendor_category_id IS NULL) AS min_price_ugx,
            false AS is_live,
            NULL::DOUBLE PRECISION AS distance_km,
            (
                GREATEST(0, LEAST(1,
                    1 - (EXTRACT(EPOCH FROM (g.starts_at - now())) / (14 * 86400.0))
                )) * 0.45
            )::DOUBLE PRECISION AS score,
            'digital_only'::TEXT AS section,
            NULL::DOUBLE PRECISION AS venue_lat,
            NULL::DOUBLE PRECISION AS venue_lng
        FROM public.gathering g
        WHERE g.is_discoverable = true
          AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
          AND g.status <> 'LIVE'
          AND g.venue_id IS NULL
        ORDER BY score DESC, g.starts_at ASC, g.id
        LIMIT 50
    ) digital_section
    ) feed
    ORDER BY
        CASE feed.section
            WHEN 'live_now'     THEN 0
            WHEN 'ranked'       THEN 1
            WHEN 'digital_only' THEN 2
        END,
        feed.score DESC NULLS LAST,
        feed.starts_at ASC;
END;
$function$;

REVOKE ALL     ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT
) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT
) TO anon, authenticated, service_role;

-- ─── 5d. gathering_detail (reader) ─────────────────────────────────────────
-- RETURNS TABLE shape change → DROP + CREATE. Re-grant anon + authenticated
-- (this function has NO service_role grant — matched exactly to the live ACL).
DROP FUNCTION IF EXISTS public.gathering_detail(UUID);
CREATE FUNCTION public.gathering_detail(p_gathering_id uuid)
RETURNS TABLE (
    gathering_id     uuid,
    title            text,
    description      text,
    gathering_types  text[],
    gathering_medium text,
    starts_at        timestamptz,
    ends_at          timestamptz,
    status           text,
    is_live          boolean,
    venue_id         uuid,
    venue_name       text,
    venue_address    text,
    venue_lat        double precision,
    venue_lng        double precision,
    tiers            jsonb,
    poster_object_path text
)
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
    SELECT
        g.id,
        g.title,
        g.description,
        g.gathering_types,
        g.gathering_medium,
        g.starts_at,
        g.ends_at,
        g.status,
        (g.status = 'LIVE')                               AS is_live,
        g.venue_id,
        v.name                                            AS venue_name,
        v.address_text                                    AS venue_address,
        CASE WHEN v.geo IS NOT NULL THEN ST_Y(v.geo::geometry) END AS venue_lat,
        CASE WHEN v.geo IS NOT NULL THEN ST_X(v.geo::geometry) END AS venue_lng,
        COALESCE(
            (
                SELECT jsonb_agg(to_jsonb(sub) ORDER BY sub.price_ugx, sub.tier_name)
                  FROM (
                    SELECT
                        t.id        AS tier_id,
                        t.tier_name AS tier_name,
                        t.price_ugx AS price_ugx,
                        (t.capacity IS NOT NULL AND t.tickets_sold >= t.capacity) AS is_sold_out,
                        -- §6 rule 8: a true count ONLY when 1..10, else NULL.
                        CASE
                            WHEN t.capacity IS NOT NULL
                             AND (t.capacity - t.tickets_sold) BETWEEN 1 AND 10
                            THEN (t.capacity - t.tickets_sold)
                            ELSE NULL
                        END         AS remaining
                    FROM public.gathering_tier t
                    WHERE t.gathering_id = g.id
                      AND t.is_active = true
                      AND t.vendor_category_id IS NULL     -- reader-sweep: vendor tiers excluded
                    ORDER BY t.price_ugx, t.tier_name
                    LIMIT 8                                 -- law 3: bounded (8-tier cap)
                  ) sub
            ),
            '[]'::jsonb
        )                                                 AS tiers,
        g.poster_object_path                              AS poster_object_path  -- S057
    FROM public.gathering g
    LEFT JOIN public.venue v ON v.id = g.venue_id
    WHERE g.id = p_gathering_id
      AND g.is_discoverable = true
      AND g.status <> 'DRAFT';     -- RS029-F2: DRAFT floor (defense-in-depth; an
                                   -- unpublished row never leaks even if a raw
                                   -- write flips is_discoverable out-of-band).
$function$;

REVOKE ALL     ON FUNCTION public.gathering_detail(UUID) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.gathering_detail(UUID) TO anon, authenticated;

-- ============================================================================
-- 6. drop the old singular column (no dependents remain after step 5)
-- ============================================================================
ALTER TABLE public.gathering
    DROP COLUMN gathering_type;
