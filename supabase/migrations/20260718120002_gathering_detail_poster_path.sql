-- Migration: gathering_detail_poster_path
-- Session: S057 (poster-media-pipeline). Parent (LIVE body derived from):
--   20260712100000_gathering_detail_draft_floor.sql (RS029-F2).
-- Authority: LIVING_DOC §6 (Detail hero renders the poster) · ADR-009.
--
-- WHY: gathering_detail is the anon, zero-login Detail read the client renders as the
--   §6 hero. The poster reference now exists on `gathering` (parent 20260718120000);
--   the Detail read must expose it so the client can build the public render URL
--   (/storage/v1/object/public/gathering-poster/<path>). This is the "serve path".
--
-- BYTE-PRESERVATION (trap #9 corollary): this body was derived from the LIVE function
--   (pg_get_functiondef at build time), NOT retyped from the parent file. The ONLY
--   changes vs live are additive: (1) `poster_object_path TEXT` APPENDED to the end of
--   RETURNS TABLE (existing column positions unchanged), and (2) `g.poster_object_path`
--   APPENDED as the final SELECT expression. The DRAFT floor, discoverable gate, tier
--   sub-select, 8-tier cap, and vendor-tier exclusion are carried through unchanged.
--
-- Trap #1 (auto-grant): the DROP+CREATE below drops the ACL, so the REVOKE/GRANT MUST
--   be re-stated (it is, at the foot) — not merely for hygiene as with a plain
--   CREATE OR REPLACE. A return-type change (adding an OUT column) cannot be done with
--   CREATE OR REPLACE ("cannot change return type of existing function"), so a
--   DROP FUNCTION is required first; verified at build time that no view/rule depends
--   on gathering_detail (pg_depend clean), so the DROP is safe and forward-only.
-- Forward-only. No rollback migration.

DROP FUNCTION IF EXISTS public.gathering_detail(UUID);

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
    tiers             JSONB,
    poster_object_path TEXT              -- S057: appended; existing positions unchanged.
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
        )                                                 AS tiers,
        g.poster_object_path                              AS poster_object_path  -- S057
    FROM public.gathering g
    LEFT JOIN public.venue v ON v.id = g.venue_id
    WHERE g.id = p_gathering_id
      AND g.is_discoverable = true
      AND g.status <> 'DRAFT';     -- RS029-F2: DRAFT floor (defense-in-depth; an
                                   -- unpublished row never leaks even if a raw
                                   -- write flips is_discoverable out-of-band).
$$;

-- Trap #1: idempotent re-state of the zero-login read grant intent.
REVOKE ALL     ON FUNCTION public.gathering_detail(UUID) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.gathering_detail(UUID) TO anon, authenticated;
