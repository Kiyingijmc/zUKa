-- Migration: gathering_detail_draft_floor
-- Session: RS029-F2 remediation (defense-in-depth hardening of an anon read).
-- Parent: 20260711110001_fn_gathering_detail.sql (S029, deliverable 2).
--
-- WHY (RS029-F2): gathering_detail is an anon, zero-login read whose private-DRAFT
--   guarantee rested ENTIRELY on `is_discoverable = true`. That invariant holds
--   today by construction — the ONLY writers of is_discoverable=true are
--   publish_gathering (20260630140002) and its auth-bind twin (20260630160004),
--   both of which set status='PUBLISHED' in the SAME atomic UPDATE and are guarded
--   to fire only from DRAFT; is_discoverable DEFAULTs to false. So no DRAFT is ever
--   discoverable. But that is an assumed invariant, not one enforced at the reader:
--   a single out-of-band raw `UPDATE gathering SET is_discoverable=true` on a DRAFT
--   would leak an unpublished row to anon. This adds the missing floor AT the reader
--   so the exposure surface is closed regardless of how is_discoverable got set.
--
-- BYTE-MINIMAL EDIT: the body is byte-faithful to the S029 parent EXCEPT one added
--   predicate — `AND g.status <> 'DRAFT'` — in the outer WHERE. DRAFT is the only
--   pre-publish status; every other status (PUBLISHED/ACTIVE/LIVE/ENDED/CLOSED/
--   CANCELLED) stays returned so the client can still render the honest
--   ENDED/CANCELLED banner (§6 state 7). No tier logic, sold-out shape, reader-sweep,
--   ACL, or ordering changes. The change strictly REDUCES what anon can see.
--
-- Trap #1 (auto-grant): CREATE OR REPLACE preserves existing ACL, but re-state the
--   REVOKE/GRANT to keep the grant intent co-located and auditable (idempotent).
-- Authority: RS029-F2 · living-doc §6 · API laws 1, 3, 9, 10 · SOUL red line 5.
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
      AND g.is_discoverable = true
      AND g.status <> 'DRAFT';     -- RS029-F2: DRAFT floor (defense-in-depth; an
                                   -- unpublished row never leaks even if a raw
                                   -- write flips is_discoverable out-of-band).
$$;

-- Trap #1: idempotent re-state of the S029 grant intent (zero-login read).
REVOKE ALL     ON FUNCTION public.gathering_detail(UUID) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.gathering_detail(UUID) TO anon, authenticated;
