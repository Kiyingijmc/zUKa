-- Migration: fn_list_open_vendor_tiers — add price > 0 predicate
-- Session: S040 (vendor-tier-discovery-price-filter-optionally)
-- Parent: none (orchestrated). Correctness-not-security (RS037 + zuka-security advisory).
--
-- WHY (discovery/registerable parity):
--   The purchase engine _issue_pending_ticket REJECTS a tier priced <= 0
--   (20260709120000_fn_vendor_tier_read_surface_isolation.sql:168-172 —
--   "Tier % has no payable price — use comp/staff issuance for free tickets,
--   not the payment flow", ERRCODE check_violation). But list_open_vendor_tiers
--   (20260715110000) does NOT filter on price, so a hypothetical zero/negative-
--   price vendor tier would APPEAR in discovery yet FAIL at registration/purchase
--   — a silent "why can't I register this listed tier?" dead-end. This aligns the
--   discovery set with the *registerable* set by adding the one missing predicate.
--
-- WHAT: CREATE OR REPLACE list_open_vendor_tiers(p_gathering_id) adding exactly ONE
--   predicate to the WHERE — `AND gt.price_ugx > 0` — alongside the existing
--   is_active / capacity-slack / gathering-status predicates. NOTHING else changes.
--   Byte-preservation (trap-9): the body below is copied verbatim from the LIVE
--   function's source (20260715110000 — the ONLY migration that defines this
--   function; no later migration alters it, so the file IS the live body) with the
--   single `AND gt.price_ugx > 0` line added. The membership guard
--   (_vendor_company_ids_for_caller()), SECURITY DEFINER, STABLE, search_path, the
--   RETURNS TABLE shape, the ORDER BY, and the REVOKE … FROM PUBLIC / GRANT …
--   TO authenticated posture are all byte-identical. The file-to-file diff of the
--   function region contains only the one added predicate line.
--
-- Read-only: no writes, no funds move, NO domain event emitted. Result set still
--   naturally bounded (one gathering, tiers capped at 8 — Vol 14 Ch2); no LIMIT.
--
-- Authority: Vol 14 Ch2/Ch11 (tiers, price). Forward-only. No rollback migration.
-- No new dependency; within the locked stack.

CREATE OR REPLACE FUNCTION public.list_open_vendor_tiers(p_gathering_id UUID)
RETURNS TABLE (
    tier_id            UUID,
    tier_name          TEXT,
    vendor_category_id UUID,
    price_ugx          BIGINT,
    capacity           INT,
    tickets_sold       INT,
    slots_remaining    INT      -- NULL when capacity is unlimited (capacity IS NULL)
)
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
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
$$;

-- Trap #1: Postgres grants EXECUTE to PUBLIC by default on a freshly created
-- function. REVOKE it (naming PUBLIC), then grant only the authenticated client
-- role. anon must NOT be able to enumerate vendor tiers.
REVOKE EXECUTE ON FUNCTION public.list_open_vendor_tiers(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.list_open_vendor_tiers(UUID) TO authenticated;
