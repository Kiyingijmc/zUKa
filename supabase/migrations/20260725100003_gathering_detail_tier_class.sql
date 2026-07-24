-- Migration: gathering_detail_tier_class
-- Session: T2 (ticket-preview). Adds `tier_class` + `seats_per_unit` to each element of the
--   `tiers` JSONB so the client can render every tier AS ITS CLASS TICKET (auto-derived
--   from tier_class). These live INSIDE the tiers array, so the function's RETURNS TABLE is
--   UNCHANGED — CREATE OR REPLACE, no DROP, grants intact (re-asserted for safety).
-- Body copied forward verbatim from the live \sf (T1-extended) + two columns in `sub`.
-- Note: vendor tiers stay excluded from the attendee tiers list (reader-sweep), so the
--   vendor ticket look is a separate (vendor-flow) surface, not the attendee buy sheet.
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.gathering_detail(p_gathering_id uuid)
 RETURNS TABLE(gathering_id uuid, title text, description text, gathering_types text[], gathering_medium text, starts_at timestamp with time zone, ends_at timestamp with time zone, status text, is_live boolean, venue_id uuid, venue_name text, venue_address text, venue_lat double precision, venue_lng double precision, tiers jsonb, poster_object_path text, poster_template_name text, poster_template_spec jsonb, poster_fill jsonb)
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
                        t.tier_class AS tier_class,            -- T2: drives the class ticket look
                        t.seats_per_unit AS seats_per_unit,    -- T2: ADMIT/ADMITS N + per-table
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
      AND g.status <> 'DRAFT';
$function$;

-- Idempotent re-state of the zero-login read grant (SECURITY DEFINER; anon reads Detail).
REVOKE ALL     ON FUNCTION public.gathering_detail(UUID) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.gathering_detail(UUID) TO anon, authenticated;
