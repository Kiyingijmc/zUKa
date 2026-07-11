-- Migration: fn_gathering_detail
-- Session: S029 (purchase-ui-backend-prereqs) — deliverable 2.
--
-- WHY (living-doc §6.11 Open Question, API law 10): rendering the Detail screen
--   today would compose discovery_feed* fields + a direct gathering_tier read —
--   a chatty N+1 on 2GB/3G. This is the one-round-trip read: gathering public
--   fields + venue + active attendee tiers, render-ready, one call per screen.
--   Zero-login (proof 2 extends to Detail): anon-callable, bounded.
--
-- SHAPE: a single row. Gathering + venue as scalar columns; the tiers as a
--   render-ready JSONB array (one screen ≈ one read RPC — law 10). Zero-tier
--   gatherings return '[]', not NULL.
--
-- SOLD-OUT (plan-gate ② — founder-ruled, living-doc §6 rule 8): per tier,
--   `is_sold_out` BOOLEAN is ALWAYS present (capacity IS NOT NULL AND sold >=
--   capacity). `remaining` is returned ONLY when it is a true derived count in
--   1..10 ("8 tickets left" — a fact, not a push); above 10, unlimited
--   (capacity NULL → never sold out), or sold out, it is NULL. No raw inventory
--   count ever crosses the wire. NULL capacity mirrors initiate/claim: unlimited.
--
-- READER-SWEEP (trap #8 / RS024-F1, law 9): gathering_detail is a NEW reader of
--   the shared gathering_tier table. Vendor tiers (vendor_category_id NOT NULL)
--   are a different trust domain and MUST NOT surface to attendees — excluded
--   here exactly as discovery_feed / the gathering_tier public RLS branch do
--   (S026). A priced vendor tier could otherwise appear as a buyable option or
--   misprice the screen; a free vendor SLOT is still not a free attendee TICKET.
--
-- VISIBILITY: returns a gathering only when is_discoverable = true (the public
--   surface; unpublished DRAFTs stay private). All statuses are returned so the
--   client can render the honest ENDED/CANCELLED banner (§6 state 7) — the
--   purchasable-state gate lives in initiate/claim, not here (this is a read).
--
-- Trap #1 (auto-grant): REVOKE ALL FROM PUBLIC + explicit GRANT anon,
--   authenticated (effective ACL asserted in s026 via has_function_privilege).
-- Authority: living-doc §6 · API laws 1, 3 (bounded anon), 9 (reader isolation),
--   10 (one screen ≈ one read RPC) · SOUL red line 5 (zero-login discovery).
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.gathering_detail(
    p_gathering_id  UUID
)
RETURNS TABLE (
    gathering_id      UUID,
    title             TEXT,
    description       TEXT,
    gathering_type    TEXT,
    gathering_medium  TEXT,
    starts_at         TIMESTAMPTZ,
    ends_at           TIMESTAMPTZ,
    status            TEXT,
    is_live           BOOLEAN,
    venue_id          UUID,
    venue_name        TEXT,
    venue_address     TEXT,
    venue_lat         DOUBLE PRECISION,
    venue_lng         DOUBLE PRECISION,
    tiers             JSONB
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
    SELECT
        g.id,
        g.title,
        g.description,
        g.gathering_type,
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
        )                                                 AS tiers
    FROM public.gathering g
    LEFT JOIN public.venue v ON v.id = g.venue_id
    WHERE g.id = p_gathering_id
      AND g.is_discoverable = true;
$$;

-- Trap #1: Supabase auto-grants EXECUTE to PUBLIC (covers anon) on every new
-- function. This is an intentional zero-login read — revoke the blanket grant,
-- then grant the two client roles narrowly.
REVOKE ALL     ON FUNCTION public.gathering_detail(UUID) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.gathering_detail(UUID) TO anon, authenticated;
