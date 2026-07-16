-- MUTATION B: subtle off-by-one — capacity slack '<' becomes '<=' (oversell by one).
-- This is the classic desync edit: it changes what "open" means with no signature
-- change and no error. [6] (truth table vs the replaced inline expression) must catch it.
CREATE OR REPLACE FUNCTION public._tier_is_open(p_is_active BOOLEAN, p_capacity INT, p_tickets_sold INT, p_gathering_status TEXT)
RETURNS BOOLEAN LANGUAGE sql STABLE SET search_path = '' AS $$
    SELECT p_is_active
       AND (p_capacity IS NULL OR p_tickets_sold <= p_capacity)
       AND p_gathering_status IN ('PUBLISHED', 'ACTIVE', 'LIVE');
$$;
