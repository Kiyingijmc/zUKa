-- Migration: fn_discovery_feed
-- Session: S004 (go-live-slice)
--
-- Capability: Zero-login discovery feed. MVP Proof 2.
-- Authority:  Vol 15 (Discovery — discoverable gatherings, ordered by start time)
--             SOUL.md MVP Proof 2: zero-login discovery
--             CLAUDE.md §Africa-first: feed must render ≤ 3s on 3G
--
-- Posture: STABLE SECURITY DEFINER, SET search_path = public. Reads NO auth context,
--          exposes only the 9 public-safe columns — no organiser PII, no attributes,
--          no internal counters. Granted to anon so the feed works before login.
--          Backed by gathering_discoverable_starts_at_idx (partial index on
--          is_discoverable = true, ordered by starts_at) from the S003 gathering
--          migration — the ORDER BY / WHERE here ride that index.
--
-- Forward-only. No rollback migration.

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
    max_capacity     INT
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
        g.max_capacity
    FROM public.gathering g
    WHERE g.is_discoverable = true
      AND g.status NOT IN ('ENDED', 'CLOSED', 'CANCELLED')
    ORDER BY g.starts_at ASC
    LIMIT p_limit_n
    OFFSET p_offset_n;
$$;

GRANT EXECUTE ON FUNCTION public.discovery_feed(INT, INT) TO anon, authenticated;
