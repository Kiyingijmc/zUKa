-- Migration: gathering_detail_resource_template
-- Session: T1 (resource-templates). Authority: ADR-037 §2.
--
-- WHY: gathering_detail is the anon, zero-login Detail read the client renders as the
--   §6 hero (Proof 2). Once an organiser has chosen a ZUKA poster style
--   (set_gathering_resource, 20260724100002), the Detail read must expose it so the
--   client can render the TemplateRenderer instead of falling back to the S057 photo
--   or the plain text treatment.
--
-- BYTE-PRESERVATION (trap #9 corollary): this body was copied from the LIVE function
--   (`\sf public.gathering_detail`, verified at build time against
--   20260719100000_gathering_types_multiselect.sql:507-586 — the live signature has
--   `gathering_types TEXT[]`, NOT the earlier singular `gathering_type` some prior
--   migration headers reference). The ONLY changes vs live are additive: (1) three
--   columns APPENDED to the end of RETURNS TABLE (existing column positions
--   unchanged), and (2) a LEFT JOIN LATERAL against gathering_resource +
--   resource_template, projecting NULLs when no poster template is bound.
--
-- Trap #1 (auto-grant): the DROP+CREATE below drops the ACL, so the REVOKE/GRANT is
--   re-stated at the foot, matching the live ACL exactly (anon + authenticated only —
--   no service_role grant on this function, matched to the live definition).
-- Forward-only. No rollback migration.

DROP FUNCTION IF EXISTS public.gathering_detail(UUID);

CREATE FUNCTION public.gathering_detail(p_gathering_id uuid)
RETURNS TABLE (
    gathering_id        uuid,
    title                text,
    description          text,
    gathering_types      text[],
    gathering_medium     text,
    starts_at            timestamptz,
    ends_at              timestamptz,
    status               text,
    is_live              boolean,
    venue_id             uuid,
    venue_name           text,
    venue_address        text,
    venue_lat            double precision,
    venue_lng            double precision,
    tiers                jsonb,
    poster_object_path   text,
    poster_template_name text,        -- T1: NULL when no ZUKA style is bound
    poster_template_spec jsonb,       -- T1: the resource_template.spec JSONB
    poster_fill          jsonb        -- T1: the organiser's bounded fill
)
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
    SELECT
        g.id,
        g.title,
        g.description,
        g.gathering_types,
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
        g.poster_object_path                              AS poster_object_path,  -- S057
        gr.template_name                                  AS poster_template_name, -- T1
        gr.spec                                            AS poster_template_spec, -- T1
        gr.fill                                            AS poster_fill           -- T1
    FROM public.gathering g
    LEFT JOIN public.venue v ON v.id = g.venue_id
    LEFT JOIN LATERAL (
        SELECT rt.name AS template_name, rt.spec, x.fill
          FROM public.gathering_resource x
          JOIN public.resource_template rt ON rt.id = x.resource_template_id
         WHERE x.gathering_id = g.id AND x.resource_type = 'poster'
    ) gr ON TRUE
    WHERE g.id = p_gathering_id
      AND g.is_discoverable = true
      AND g.status <> 'DRAFT';     -- RS029-F2: DRAFT floor (defense-in-depth; an
                                   -- unpublished row never leaks even if a raw
                                   -- write flips is_discoverable out-of-band).
$function$;

-- Trap #1: idempotent re-state of the zero-login read grant intent (matches the live
-- ACL: anon + authenticated only, no service_role).
REVOKE ALL     ON FUNCTION public.gathering_detail(UUID) FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.gathering_detail(UUID) TO anon, authenticated;
