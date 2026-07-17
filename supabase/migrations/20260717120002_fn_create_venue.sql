-- Migration: fn_create_venue
-- Session: S051 (map-lens-feed-geo-venue-rpcs) — Map lens slice 1, venue self-service.
-- Parent: 20260717120001_venue_created_by.sql. Authority: map-lens design spec §5.2.
--
-- WHY: An organiser at an unseeded venue cannot go live (physical gatherings require
--   a venue; the picker is seed-only). create_venue is the self-service mint: pin-drop
--   a venue inside the go-live flow, get it back, select it, keep going. Ownership is
--   recorded (created_by_person_id) so the creator alone can later deactivate it.
--
-- THREAT MODEL (anon-adjacent write, zuka-security S051): the abuse surface is
--   map-poisoning — junk or off-map venues flooding discovery. Defence in depth:
--     * authenticated-only (REVOKE FROM PUBLIC by name; auth.uid()-bound — a Person
--       record must exist for the caller). anon cannot reach it at all.
--     * Uganda bounding-box validation — a point outside UG's extent is rejected, so a
--       pin cannot land in the ocean / another continent to grief the map.
--     * per-Person rate limit (S010 pattern: advisory-lock-serialised count of the
--       caller's own VenueCreated events in a rolling window; ZK429 on trip) — caps
--       how fast one account can mint venues.
--   Residual (duplicate real venues, in-box junk) is accepted-as-bounded at MVP per
--   the spec: creator-only writes + bbox + rate limit; disputes are human (ADR-014).
--
-- ROLLBACK-TRAP (ADR-015): the VenueCreated event is appended AFTER the venue row is
--   durable and inside the success path only. A failed create (bbox reject, rate-limit
--   trip, blank name) RAISEs before the INSERT and emits nothing — errors signal by
--   exception/return, never by an orphaned event.
--
-- SLUG: venue.slug is UNIQUE NOT NULL. Minted from the name (lowercased, non-alnum →
--   '-', trimmed) plus a short random token, so two venues sharing a name still get
--   distinct slugs; a UNIQUE collision retries with a fresh token.
--
-- Traps: #1 (REVOKE FROM PUBLIC on a new SECURITY DEFINER fn), #2 (auth.uid(), never
--   current_user), #3 (event-after-row). Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.create_venue(
    p_name          TEXT,
    p_address_text  TEXT,
    p_lat           DOUBLE PRECISION,
    p_lng           DOUBLE PRECISION
)
RETURNS TABLE (
    venue_id  UUID,
    slug      TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
    -- Uganda extent (padded): lat ~ -1.48..4.23, lng ~ 29.57..35.04.
    c_lat_min  CONSTANT DOUBLE PRECISION := -1.5;
    c_lat_max  CONSTANT DOUBLE PRECISION :=  4.3;
    c_lng_min  CONSTANT DOUBLE PRECISION := 29.5;
    c_lng_max  CONSTANT DOUBLE PRECISION := 35.1;
    -- Rate limit: at most 5 VenueCreated per Person per rolling hour.
    c_window   CONSTANT INTERVAL := interval '1 hour';
    c_max      CONSTANT INT      := 5;

    v_caller_uid   UUID;
    v_person_id    UUID;
    v_recent_ct    INT;
    v_base_slug    TEXT;
    v_slug         TEXT;
    v_venue_id     UUID;
    v_attempt      INT := 0;
BEGIN
    -- Auth guard: authenticated Person only.
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to create a venue'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Name must be present.
    IF p_name IS NULL OR btrim(p_name) = '' THEN
        RAISE EXCEPTION 'Venue name is required'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Geo must be present and inside the Uganda bounding box.
    IF p_lat IS NULL OR p_lng IS NULL THEN
        RAISE EXCEPTION 'Venue coordinates (lat, lng) are required'
            USING ERRCODE = 'check_violation';
    END IF;

    IF p_lat < c_lat_min OR p_lat > c_lat_max
       OR p_lng < c_lng_min OR p_lng > c_lng_max THEN
        RAISE EXCEPTION 'Coordinates (%, %) are outside Uganda — a venue pin must fall within the country', p_lat, p_lng
            USING ERRCODE = 'check_violation';
    END IF;

    -- Rate limit (S010 pattern): advisory-lock-serialise per Person, then count the
    -- caller's own recent VenueCreated events. The lock makes the count-then-insert
    -- race-safe under concurrent calls from the same Person.
    PERFORM pg_advisory_xact_lock(hashtext('create_venue:' || v_person_id::text));

    SELECT count(*) INTO v_recent_ct
      FROM public.domain_events
     WHERE recorded_by = v_person_id
       AND event_type = 'VenueCreated'
       AND occurred_at > now() - c_window;

    IF v_recent_ct >= c_max THEN
        RAISE EXCEPTION 'Too many venues created recently — wait a while before adding another'
            USING ERRCODE = 'ZK429';
    END IF;

    -- Mint a URL-safe base slug from the name; the random token guarantees a distinct
    -- slug even when two venues share a name.
    v_base_slug := btrim(regexp_replace(lower(p_name), '[^a-z0-9]+', '-', 'g'), '-');
    IF v_base_slug = '' THEN
        v_base_slug := 'venue';
    END IF;

    -- Insert with a unique slug; retry on the (astronomically rare) token collision.
    LOOP
        v_attempt := v_attempt + 1;
        v_slug := v_base_slug || '-' || substr(md5(gen_random_uuid()::text), 1, 6);
        BEGIN
            INSERT INTO public.venue (
                name,
                slug,
                address_text,
                geo,
                country_code,
                is_active,
                created_by_person_id
            )
            VALUES (
                btrim(p_name),
                v_slug,
                NULLIF(btrim(COALESCE(p_address_text, '')), ''),
                ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography,
                'UG',
                true,
                v_person_id
            )
            RETURNING id INTO v_venue_id;
            EXIT;  -- inserted successfully
        EXCEPTION WHEN unique_violation THEN
            IF v_attempt >= 5 THEN
                RAISE EXCEPTION 'Could not mint a unique slug for venue "%" after % attempts', p_name, v_attempt
                    USING ERRCODE = 'unique_violation';
            END IF;
            -- else loop and try a fresh token
        END;
    END LOOP;

    -- Append VenueCreated AFTER the row is durable and only on the success path
    -- (ADR-015 / rollback-trap): a failed create above never reaches here.
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Venue',
        v_venue_id,
        'VenueCreated',
        1,
        jsonb_build_object(
            'venue_id',     v_venue_id,
            'slug',         v_slug,
            'name',         btrim(p_name),
            'lat',          p_lat,
            'lng',          p_lng,
            'created_by',   v_person_id
        ),
        jsonb_build_object('source', 'rpc:create_venue', 'version', 1),
        v_person_id
    );

    RETURN QUERY SELECT v_venue_id, v_slug;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.create_venue(TEXT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION)
    FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.create_venue(TEXT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION)
    TO authenticated;
