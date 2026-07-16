-- MUTATION A: add a condition over an EXISTING param — the exact trap the
-- migration header warns about (signature unchanged, no compiler error).
CREATE OR REPLACE FUNCTION public._tier_is_open(p_is_active BOOLEAN, p_capacity INT, p_tickets_sold INT, p_gathering_status TEXT)
RETURNS BOOLEAN LANGUAGE sql STABLE SET search_path = '' AS $$
    SELECT p_is_active
       AND (p_capacity IS NULL OR p_tickets_sold < p_capacity)
       AND p_capacity > 0
       AND p_gathering_status IN ('PUBLISHED', 'ACTIVE', 'LIVE');
$$;
