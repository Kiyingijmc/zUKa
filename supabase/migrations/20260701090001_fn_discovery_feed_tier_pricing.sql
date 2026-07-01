-- Migration: fn_discovery_feed_tier_pricing
-- Session: S008 (discovery-tiers-geo)
--
-- Capability: Add min_price_ugx to the zero-login discovery feed so the client
--             can show a "from UGX X" price (or "price TBA" when NULL) without a
--             second round-trip per gathering. MVP Proof 2 (zero-login discovery)
--             must keep working for anon with no args — call signature is
--             unchanged; only the RETURNS TABLE shape gains one column.
--
-- Authority:  Vol 15 (Discovery) · Vol 14 Ch2 (per-tier pricing)
--             SOUL.md MVP Proof 2 (zero-login discovery)
--             CLAUDE.md §Africa-first (feed renders ≤ 3s on 3G)
--
-- min_price_ugx: MIN(price_ugx) across the gathering's ACTIVE tiers only. NULL
--   when the gathering has no active tiers yet (e.g. still DRAFT with no pricing
--   configured). NULL is a real, meaningful state — "price TBA" — and is
--   deliberately NOT coerced to 0 (which would read as "free").
--
-- Changing the RETURNS TABLE column set requires DROP then CREATE (CREATE OR
-- REPLACE cannot alter the output shape). GRANTs do not survive a DROP, so they
-- are re-issued below.
--
-- Forward-only. No rollback migration.

DROP FUNCTION IF EXISTS public.discovery_feed(INT, INT);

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
    LIMIT p_limit_n
    OFFSET p_offset_n;
$$;

GRANT EXECUTE ON FUNCTION public.discovery_feed(INT, INT) TO anon, authenticated;
