CREATE OR REPLACE FUNCTION public.list_open_vendor_tiers(p_gathering_id uuid)
 RETURNS TABLE(tier_id uuid, tier_name text, vendor_category_id uuid, price_ugx bigint, capacity integer, tickets_sold integer, slots_remaining integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_uid UUID;
BEGIN
    -- Auth guard (trap #2: bind identity to the CALLER via auth.uid(), never
    -- current_user — which under SECURITY DEFINER is the function owner).
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to list vendor tiers'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Membership guard (mirrors register_vendor_credential): only a vendor-company
    -- member may enumerate vendor tiers. A non-vendor authenticated caller gets zero
    -- rows (clean empty state), not an error. _vendor_company_ids_for_caller() is
    -- itself SECURITY DEFINER and resolves the caller via auth.uid().
    IF NOT EXISTS (SELECT 1 FROM public._vendor_company_ids_for_caller()) THEN
        RETURN;   -- returns zero rows
    END IF;

    -- Open vendor tiers for this gathering. Predicate MIRRORS the engine's
    -- availability logic (active + capacity slack + ticketable gathering status).
    -- Every column reference is alias-qualified (gt./g.) so no output OUT-param
    -- name shadows a table column (RETURNS TABLE ambiguous-column trap).
    RETURN QUERY
    SELECT
        gt.id                AS tier_id,
        gt.tier_name         AS tier_name,
        gt.vendor_category_id AS vendor_category_id,
        gt.price_ugx         AS price_ugx,
        gt.capacity          AS capacity,
        gt.tickets_sold      AS tickets_sold,
        CASE WHEN gt.capacity IS NULL THEN NULL
             ELSE GREATEST(0, gt.capacity - gt.tickets_sold) END AS slots_remaining
      FROM public.gathering_tier gt
      JOIN public.gathering g ON g.id = gt.gathering_id
     WHERE gt.gathering_id = p_gathering_id
       AND gt.vendor_category_id IS NOT NULL                       -- it is a vendor tier
       AND gt.is_active = true                                     -- engine: not inactive
       AND (gt.capacity IS NULL OR gt.tickets_sold < gt.capacity)  -- engine: capacity slack
       AND gt.price_ugx > 0                                        -- engine: rejects price <= 0 (S040 discovery/registerable parity)
       AND g.status IN ('PUBLISHED', 'ACTIVE', 'LIVE')             -- engine: ticketable status
     ORDER BY gt.price_ugx ASC, gt.tier_name ASC, gt.id ASC;
END;
$function$

