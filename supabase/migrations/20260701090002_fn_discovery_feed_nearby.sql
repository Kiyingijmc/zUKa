-- Migration: fn_discovery_feed_nearby
-- Session: S008 (discovery-tiers-geo)
--
-- Capability: Proximity-aware discovery feed. Zero-login compatible (no auth
--             required; caller supplies coordinates, not a login). Returns three
--             sections in one result set, distinguished by a `section` column:
--               'live_now'     — LIVE gatherings (strongest, most time-sensitive
--                                signal). Included regardless of venue/medium; a
--                                digital LIVE gathering belongs here, not in
--                                digital_only, because "live" outranks "digital".
--               'ranked'       — non-LIVE, venue-anchored gatherings, ranked by a
--                                proximity+freshness composite within an
--                                auto-widening radius.
--               'digital_only' — non-LIVE gatherings with no venue (no distance to
--                                filter on). Always included, ranked by freshness.
--
-- Authority:  Vol 15 Ch11 (Discovery at DRL 1-2 for MVP — rules + basic ranking
--                          is permitted; DRL 3+ taste/social-graph relevance is
--                          NOT what this is, so no DRL violation).
--             Vol 13 Ch7  (proximity via venue geo)
--             SOUL.md MVP Proof 2 (zero-login discovery)
--             CLAUDE.md §Africa-first (bounded result sets; ≤ 3s on 3G)
--
-- PostGIS note: this function calls ST_DWithin / ST_Distance / ST_MakePoint /
--   ::geography, all of which live in the `extensions` schema. Existing functions
--   use `SET search_path = public`, which DROPS `extensions` from the path inside
--   the function body. So we MUST set `SET search_path = public, extensions` here,
--   or the operators won't resolve at call time. (CREATE FUNCTION does not
--   validate body identifiers, so this would otherwise fail only at first call.)
--
-- Ranking model (founder-approved, 2-signal — do NOT add a quality/verified dim):
--   score = proximity_score * 0.55 + freshness_score * 0.45
--     proximity_score = GREATEST(0, 1 - (dist_m / radius_used_m))
--       1.0 = right on top of the venue; 0 = at or beyond the radius edge.
--     freshness_score = bounded decay over a 14-day window:
--       GREATEST(0, LEAST(1, 1 - (EXTRACT(EPOCH FROM (starts_at - now())) / (14*86400))))
--       sooner-starting = higher; clamped to [0,1] so a gathering already past
--       starts_at (still ACTIVE/PUBLISHED running long) scores ~1.0, not negative,
--       and one 6 months out doesn't tie one starting in 2 hours.
--
-- Radius auto-widen (all server-side, no client round-trip):
--   start 5000m; if ranked-eligible count (pre-LIMIT) < 5, widen to 10000m;
--   if still < 5, drop the ST_DWithin filter entirely (city-wide, uncapped).
--   proximity_score always divides by the radius that was actually used.
--
-- Limit posture: p_limit_n is applied to the `ranked` section only — that's the
--   potentially large one. `live_now` and `digital_only` are naturally small at
--   MVP scale and are returned whole (they'd be jarring to truncate). This keeps
--   the total bounded for 2GB-RAM Android on 3G while not hiding live/digital.
--
-- Deliberate NON-implementations (not oversights):
--   * No fairness-of-exposure enforcement (Vol 15 Ch7). Designed but intentionally
--     dormant per founder decision — trigger is >=20 concurrent discoverable
--     gatherings / >=10 distinct organisers, not met at MVP scale.
--   * No is_verified / quality signal — founder confirmed a 2-signal model.
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.discovery_feed_nearby(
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
    section          TEXT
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

    -- ------------------------------------------------------------------
    -- Determine the radius to use for the `ranked` section by counting the
    -- ranked-eligible population at each tier and widening if too sparse.
    -- ranked-eligible = discoverable, not dead, not LIVE, has a venue with geo,
    -- within the candidate radius.
    -- ------------------------------------------------------------------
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
        -- City-wide: no distance cap. Signal this with a NULL radius sentinel;
        -- proximity_score then divides by a large city-scale denominator so
        -- distant gatherings still get a small-but-nonzero proximity weight
        -- rather than collapsing to 0. Use 50km as the city-scale normaliser.
        v_radius_m := NULL;
    END IF;

    -- Wrapped in an outer `feed` subquery so the final ORDER BY can qualify
    -- `feed.section` — RETURNS TABLE(... section TEXT ...) makes `section` also
    -- an implicit PL/pgSQL OUT-parameter variable, and a bare reference inside
    -- a CASE expression is ambiguous between the two. Qualifying with the
    -- subquery alias resolves it to the output column, not the OUT variable.
    RETURN QUERY
    SELECT * FROM (
    -- ================= live_now =================
    -- LIVE regardless of venue/medium. score NULL (not ranked by composite).
    -- distance_km computed when a venue geo exists, else NULL.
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
          WHERE t.gathering_id = g.id AND t.is_active = true) AS min_price_ugx,
        true AS is_live,
        CASE WHEN vn.geo IS NOT NULL
             THEN ST_Distance(vn.geo, v_point) / 1000.0
             ELSE NULL END AS distance_km,
        NULL::DOUBLE PRECISION AS score,
        'live_now'::TEXT AS section
    FROM public.gathering g
    LEFT JOIN public.venue vn ON vn.id = g.venue_id
    WHERE g.is_discoverable = true
      AND g.status = 'LIVE'

    UNION ALL

    -- ================= ranked =================
    -- non-LIVE, venue-anchored, proximity+freshness composite.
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
              WHERE t.gathering_id = g.id AND t.is_active = true) AS min_price_ugx,
            false AS is_live,
            ST_Distance(vn.geo, v_point) / 1000.0 AS distance_km,
            (
                -- proximity_score * 0.55 + freshness_score * 0.45
                GREATEST(0, 1 - (ST_Distance(vn.geo, v_point)
                                 / COALESCE(v_radius_m, 50000))) * 0.55
                +
                GREATEST(0, LEAST(1,
                    1 - (EXTRACT(EPOCH FROM (g.starts_at - now())) / (14 * 86400.0))
                )) * 0.45
            )::DOUBLE PRECISION AS score,
            'ranked'::TEXT AS section
        FROM public.gathering g
        JOIN public.venue vn ON vn.id = g.venue_id
        WHERE g.is_discoverable = true
          AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
          AND g.status <> 'LIVE'
          AND vn.geo IS NOT NULL
          AND (v_radius_m IS NULL OR ST_DWithin(vn.geo, v_point, v_radius_m))
        ORDER BY score DESC
        LIMIT p_limit_n
    ) ranked_section

    UNION ALL

    -- ================= digital_only =================
    -- non-LIVE, no venue. Always included; ranked by freshness. distance NULL.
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
          WHERE t.gathering_id = g.id AND t.is_active = true) AS min_price_ugx,
        false AS is_live,
        NULL::DOUBLE PRECISION AS distance_km,
        (
            GREATEST(0, LEAST(1,
                1 - (EXTRACT(EPOCH FROM (g.starts_at - now())) / (14 * 86400.0))
            )) * 0.45
        )::DOUBLE PRECISION AS score,
        'digital_only'::TEXT AS section
    FROM public.gathering g
    WHERE g.is_discoverable = true
      AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
      AND g.status <> 'LIVE'
      AND g.venue_id IS NULL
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

-- Zero-login-compatible read (same posture as discovery_feed): no auth required,
-- only coordinates. Granted to anon and authenticated.
GRANT EXECUTE ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT
) TO anon, authenticated;
