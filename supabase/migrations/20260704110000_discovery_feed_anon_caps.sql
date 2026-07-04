-- Migration: discovery_feed_anon_caps
-- Session: S014 (discovery-feed-anon-caps)
--
-- Capability: Bound the two zero-login anon discovery feeds against a cheap DoS /
--             full-catalogue scrape. Both `discovery_feed` and
--             `discovery_feed_nearby` today apply `LIMIT p_limit_n` with NO upper
--             bound, so an anon caller can pass p_limit_n = 10_000_000 (or an
--             explicit NULL, which yields `LIMIT NULL` = every row) and pull the
--             entire gathering table. `discovery_feed_nearby`'s `live_now` and
--             `digital_only` sections have NO limit at all. This worsens with every
--             gathering added (known-trap #7; flagged R004-F4, R008-F1). This
--             migration clamps the row count server-side. It is READ-SHAPING ONLY:
--             no new mutable state, no events, no ranking change (ADR-015 untouched).
--
-- Authority:  Vol 15 (Discovery — bounded result sets; DRL 1-2 rules-only feed)
--             ADR-021 Rule 1 (discovery_feed IS the one cacheable RPC; a row cap
--               COMPLEMENTS the edge cache, it does not replace it, and it does NOT
--               touch the check-in NO-CACHE path, Rule 2).
--             SOUL.md MVP Proof 2 (zero-login discovery must not regress — the
--               default first screen is unchanged; only the ceiling is capped).
--             CLAUDE.md §Africa-first (2GB-RAM Android on 3G — the payload budget
--               is the REASON for the cap).
--
-- Caps (S014):
--   MAX_ROWS = 50  — server-side maximum for p_limit_n in BOTH feeds.
--     Default first screen stays 20; 50 is 2.5x headroom for scroll/prefetch.
--     A single call of <=50 rows is ~20KB JSON (~5KB gzipped) — inside the
--     <=3s-on-3G budget. Above 50 is scraping, not a real client need.
--   live_now cap    = 50 — fixed. 2.5x above the Vol-15 ">=20 concurrent
--     discoverable" scale trigger; ordered nearest-first so any truncation keeps
--     the most relevant live events.
--   digital_only cap = 50 — fixed. Freshest-first; deep digital browse is a future
--     paginated surface (out of this session's scope).
--
--   Clamp idiom: GREATEST(1, LEAST(COALESCE(p_limit_n, 20), 50)).
--     - COALESCE closes the explicit-NULL -> `LIMIT NULL` -> whole-table hole (the
--       INT DEFAULT 20 only applies when the arg is OMITTED, not when NULL is passed).
--     - LEAST(.., 50) caps the ceiling; GREATEST(1, ..) floors zero/negative to 1
--       (a caller passing 0 or -5 gets 1 row, never the whole table).
--     This is the codebase's established GREATEST/LEAST clamp STYLE (scores,
--     scanned_at); the limit-clamp itself is new to this surface.
--
-- Grants: signatures are unchanged, so CREATE OR REPLACE preserves the shape and
--   the ACL. Per the Supabase auto-grant trap we re-state the footer: REVOKE the
--   broad implicit PUBLIC grant and GRANT EXECUTE explicitly to anon +
--   authenticated (the intended zero-login discovery roles). anon KEEPS execute —
--   MVP Proof 2 is preserved; only the un-scoped PUBLIC pseudo-role loses it.
--
-- Forward-only. No rollback migration.

-- =====================================================================
-- discovery_feed — clamp p_limit_n to [1, 50]; floor p_offset_n at 0.
-- Signature + RETURNS TABLE shape identical to 20260701090001; only the
-- LIMIT/OFFSET expressions change. CREATE OR REPLACE (no DROP needed).
-- Caching: cacheable per ADR-021 Rule 1 (unchanged by this cap).
-- =====================================================================
CREATE OR REPLACE FUNCTION public.discovery_feed(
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
    min_price_ugx    BIGINT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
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
        ) AS min_price_ugx
    FROM public.gathering g
    WHERE g.is_discoverable = true
      AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
    ORDER BY g.starts_at ASC
    -- Server-side row cap: no anon caller pulls more than MAX_ROWS (50). NULL/0/
    -- negative all resolve to a bounded count, never the whole table.
    LIMIT  GREATEST(1, LEAST(COALESCE(p_limit_n, 20), 50))
    OFFSET GREATEST(0, COALESCE(p_offset_n, 0));
$$;

REVOKE ALL     ON FUNCTION public.discovery_feed(INT, INT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.discovery_feed(INT, INT) TO anon, authenticated;

-- =====================================================================
-- discovery_feed_nearby — clamp the `ranked` LIMIT; add explicit caps to the
-- previously-unbounded `live_now` and `digital_only` sections.
-- Body is identical to 20260701090002 EXCEPT:
--   * live_now     is wrapped in a sub-SELECT with ORDER BY + LIMIT 50
--   * ranked       LIMIT p_limit_n -> LIMIT GREATEST(1, LEAST(COALESCE(p_limit_n,20),50))
--   * digital_only is wrapped in a sub-SELECT with ORDER BY + LIMIT 50
-- Everything else (radius auto-widen, scoring, the outer `feed` wrapping subquery
-- that disambiguates `section`, the final ORDER BY) is preserved verbatim.
-- Caching: read-only anon RPC; ADR-021 Rule 1 class (no check-in path here).
-- =====================================================================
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
    -- S014 cap: wrapped + LIMIT 50, nearest-first so truncation (only in a dense
    -- city moment) keeps the most relevant live events. Was previously unbounded.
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
        ORDER BY distance_km ASC NULLS LAST, g.starts_at ASC, g.id
        LIMIT 50
    ) live_section

    UNION ALL

    -- ================= ranked =================
    -- non-LIVE, venue-anchored, proximity+freshness composite.
    -- S014 cap: LIMIT p_limit_n -> clamped to [1, 50].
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
        LIMIT GREATEST(1, LEAST(COALESCE(p_limit_n, 20), 50))
    ) ranked_section

    UNION ALL

    -- ================= digital_only =================
    -- non-LIVE, no venue. Always included; ranked by freshness. distance NULL.
    -- S014 cap: wrapped + LIMIT 50, freshest-first. Was previously unbounded.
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

-- Zero-login-compatible read (same posture as discovery_feed): no auth required,
-- only coordinates. Re-state the footer (auto-grant trap): drop the broad PUBLIC
-- grant, keep anon + authenticated.
REVOKE ALL     ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT) TO anon, authenticated;
