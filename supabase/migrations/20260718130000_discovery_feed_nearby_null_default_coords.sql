-- Migration: discovery_feed_nearby_null_default_coords
-- Session: ad-hoc (founder-directed, 2026-07-18) — Map lens robustness fix.
-- Parent: 20260717120000_feed_venue_geo_columns.sql (S051, which last (re)defined
--   discovery_feed_nearby). Authority: Vol 15 (Discovery) · MVP Proof 2 (zero-login
--   discovery must never hard-error).
--
-- WHY: discovery_feed_nearby(p_lat, p_lng, p_limit_n DEFAULT 20) gives DEFAULTs to
--   p_limit_n only, so p_lat/p_lng are REQUIRED named arguments. The Flutter client
--   calls the RPC on cold start BEFORE a GPS fix / location permission resolves and
--   sends an empty body {}, which PostgREST cannot resolve to this signature →
--   400 PGRST202 ("without parameters ... no matches"). Observed live on-device
--   2026-07-18. The explicit-null call ({p_lat:null,p_lng:null}) already returns 200
--   and degrades gracefully (v_point NULL → radius widens to city-wide, distance_km
--   NULL, ranked by recency score) — this migration simply makes the NO-ARG call
--   resolve to that same already-working null path.
--
-- WHAT: add DEFAULT NULL to p_lat and p_lng. Nothing else changes. Because the
--   argument TYPES and the RETURNS TABLE are byte-identical to the parent, this is a
--   legal CREATE OR REPLACE (defaults may be added/changed; only return-type/OUT-type
--   changes forbid it). CREATE OR REPLACE PRESERVES the existing ACL, so unlike the
--   parent's DROP+CREATE this does NOT trip the auto-EXECUTE grant trap
--   (project_supabase_auto_grant) — no PUBLIC grant is re-minted. The REVOKE/GRANT
--   block below is therefore an idempotent re-assertion of the live ACL, kept for
--   self-documentation and defence-in-depth; it reproduces exactly what S051 set
--   (REVOKE ALL FROM PUBLIC; GRANT anon, authenticated, service_role — anon+
--   authenticated keep zero-login discovery; service_role keeps s014 [12] green).
--
-- The entire body below is byte-faithful to the LIVE definition in
--   20260717120000_feed_venue_geo_columns.sql (lines 107-288); the ONLY edit is
--   `DEFAULT NULL` appended to the p_lat and p_lng parameter declarations.
--
-- Forward-only. No rollback migration. No new dependency; within the locked stack.

CREATE OR REPLACE FUNCTION public.discovery_feed_nearby(
    p_lat       DOUBLE PRECISION DEFAULT NULL,
    p_lng       DOUBLE PRECISION DEFAULT NULL,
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

-- Idempotent re-assertion of the live ACL (CREATE OR REPLACE preserved it; this is
-- defence-in-depth — the argument-type signature is unchanged by adding defaults).
REVOKE ALL     ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT) TO anon, authenticated, service_role;
