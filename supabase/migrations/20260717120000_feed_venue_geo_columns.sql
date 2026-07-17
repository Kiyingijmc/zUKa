-- Migration: feed_venue_geo_columns
-- Session: S051 (map-lens-feed-geo-venue-rpcs) — Map lens slice 1, backend half.
-- Parent: none. Authority: docs/superpowers/specs/2026-07-16-mvp-map-lens-design.md
--   §3.2 (pin data flow) · Vol 15 (Discovery) · design living doc §2 (lens law).
--
-- WHY: The Map lens plots the in-memory Pulse feed, but neither feed RPC returns
--   venue coordinates today, so slice 2 (map-lens-flutter-map-pins) has nothing to
--   plot. This adds venue_lat/venue_lng OUTPUT columns to BOTH discovery_feed and
--   discovery_feed_nearby, using the null-safe ST_Y/ST_X(geo::geometry) pattern that
--   gathering_detail already uses (20260712100000:66-67). A null-geo venue or a
--   digital gathering yields NULL/NULL (no pin) — never an error row.
--
-- TRAP-9 (byte-preservation): each new body is derived FROM the LIVE function body
--   (pg_get_functiondef at build time, byte-identical to the S026 parent
--   20260709120000), editing ONLY the geo hunks. The vendor-tier exclusion
--   (t.vendor_category_id IS NULL), the anon caps (GREATEST/LEAST clamps, LIMIT 50
--   section caps), the auto-widen radius ladder (5k→10k→city-wide), section ordering
--   and scoring are byte-identical otherwise. The added hunks per feed:
--     discovery_feed        : LEFT JOIN venue v + 2 ST_Y/ST_X columns; search_path
--                             gains `extensions` (PostGIS lives there — ST_Y is
--                             unresolvable under `public` alone; discovery_feed_nearby
--                             and gathering_detail already carry `public, extensions`).
--     discovery_feed_nearby : 2 columns appended to each of the 3 UNION-ALL sections
--                             (live_now / ranked / digital_only); digital_only has no
--                             venue → NULL/NULL. Its search_path is unchanged.
--
-- TRAP-1 (auto-EXECUTE grant): a RETURNS TABLE signature change forbids CREATE OR
--   REPLACE, so this is DROP + CREATE, forward-only. DROP destroys the ACL, and a
--   fresh CREATE re-grants EXECUTE to PUBLIC by default — so the full grant set is
--   re-asserted below (REVOKE ALL FROM PUBLIC; GRANT anon, authenticated, service_role),
--   reproducing the live ACL exactly. anon+authenticated keep EXECUTE = zero-login
--   discovery (SOUL red line 5 / MVP Proof 2) is preserved; service_role keeps the
--   grant the hygiene migration (20260710130000) added, so s014 [12] stays green.
--
-- Forward-only. No rollback migration. No new dependency; within the locked stack.

-- =====================================================================
-- 1. discovery_feed — add venue_lat/venue_lng. Body byte-faithful to the LIVE
--    20260709120000 definition EXCEPT: (a) search_path gains `extensions`,
--    (b) LEFT JOIN public.venue v, (c) the two ST_Y/ST_X output columns.
-- =====================================================================
DROP FUNCTION IF EXISTS public.discovery_feed(INT, INT);

CREATE FUNCTION public.discovery_feed(
    p_limit_n   INT DEFAULT 20,
    p_offset_n  INT DEFAULT 0
)
RETURNS TABLE (
    id               UUID,
    title            TEXT,
    gathering_type   TEXT,
    gathering_medium TEXT,
    starts_at        TIMESTAMPTZ,
    ends_at          TIMESTAMPTZ,
    status           TEXT,
    venue_id         UUID,
    max_capacity     INT,
    min_price_ugx    BIGINT,
    venue_lat        DOUBLE PRECISION,
    venue_lng        DOUBLE PRECISION
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
    SELECT
        g.id,
        g.title,
        g.gathering_type,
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
$$;

REVOKE ALL     ON FUNCTION public.discovery_feed(INT, INT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.discovery_feed(INT, INT) TO anon, authenticated, service_role;

-- =====================================================================
-- 2. discovery_feed_nearby — append venue_lat/venue_lng to each of the three
--    UNION-ALL sections. Body byte-faithful to the LIVE 20260709120000 definition
--    EXCEPT the two output columns per section (live_now / ranked / digital_only).
--    search_path already carries `extensions`; radius ladder, caps, scoring, and the
--    vendor-tier exclusion are byte-identical.
-- =====================================================================
DROP FUNCTION IF EXISTS public.discovery_feed_nearby(DOUBLE PRECISION, DOUBLE PRECISION, INT);

CREATE FUNCTION public.discovery_feed_nearby(
    p_lat       DOUBLE PRECISION,
    p_lng       DOUBLE PRECISION,
    p_limit_n   INT DEFAULT 20
)
RETURNS TABLE (
    id               UUID,
    title            TEXT,
    gathering_type   TEXT,
    gathering_medium TEXT,
    starts_at        TIMESTAMPTZ,
    ends_at          TIMESTAMPTZ,
    status           TEXT,
    venue_id         UUID,
    max_capacity     INT,
    min_price_ugx    BIGINT,
    is_live          BOOLEAN,
    distance_km      DOUBLE PRECISION,
    score            DOUBLE PRECISION,
    section          TEXT,
    venue_lat        DOUBLE PRECISION,
    venue_lng        DOUBLE PRECISION
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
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
            g.gathering_type,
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
            g.gathering_type,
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
            g.gathering_type,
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
$$;

REVOKE ALL     ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT) TO anon, authenticated, service_role;
