-- Migration: fn_list_open_vendor_tiers
-- Session: S037 (open-vendor-tiers-rpc)
-- Parent: none (orchestrated; closes RS026 F2/N1)
--
-- WHY (RS026 F2/N1, MED — the vendor-console PREREQUISITE, needs-ADR: no):
--   After 20260709120000 §6 hid vendor tiers from every attendee-facing reader
--   (discovery RPCs + the gathering_tier SELECT-RLS public branch), there is NO
--   client-visible path for a VENDOR to DISCOVER a gathering's open vendor tiers.
--   The only reader of `gathering_tier WHERE vendor_category_id IS NOT NULL` is
--   initiate_ticket_purchase's *reject* predicate (a negative check), so a vendor
--   must currently obtain tier_id OUT-OF-BAND from the organiser before it can call
--   register_vendor_credential. That migration's own §6 header (lines 720-727)
--   flagged this exact gap: "An 'open vendor tiers' read RPC is a vendor-console
--   PREREQUISITE (backlog) — build it before the vendor Flutter console." This is
--   that RPC. It unblocks the F-track `vendor-console`.
--
-- WHAT: list_open_vendor_tiers(p_gathering_id) — a SECURITY DEFINER, vendor-
--   membership-guarded read returning a gathering's OPEN vendor tiers so a vendor-
--   company member can browse + pick a tier_id to register against. Read-only:
--   no writes, no funds move, NO domain event emitted.
--
-- "OPEN vendor tier" predicate — MIRRORS _issue_pending_ticket's availability
--   logic (the engine in 20260709120000), NOT a new invention:
--     * vendor_category_id IS NOT NULL          — it is a vendor tier
--     * is_active = true                         — engine line 163-166
--     * capacity IS NULL OR tickets_sold < capacity  — engine line 174-177
--     * gathering.status IN ('PUBLISHED','ACTIVE','LIVE')  — engine line 144-148
--   scoped to p_gathering_id. So a vendor sees exactly the tiers it could actually
--   acquire via register_vendor_credential — no ghost/full/inactive/terminal ones.
--   (Note: register itself gates on fee_cleared + terms-acceptance; those are
--   company-state / consent gates, not tier "openness", so they are NOT part of
--   this discovery predicate — a locked company still needs to SEE the tier to
--   know what to settle for.)
--
-- MEMBERSHIP GUARD — MIRRORS register_vendor_credential (20260709120000):
--   resolve the caller via auth.uid() (trap #2: NOT current_user), and require the
--   caller to be a member of at least one vendor company via
--   _vendor_company_ids_for_caller(). A non-vendor authenticated caller enumerates
--   nothing. We RETURN ZERO ROWS (not RAISE) so the vendor console renders a clean
--   empty state rather than surfacing an error; anon is blocked at the ACL layer.
--
-- GRANTS (trap #1 — Postgres grants EXECUTE to PUBLIC by default on a new fn):
--   REVOKE FROM PUBLIC, anon; GRANT TO authenticated. Effective ACL verified in the
--   suite via has_function_privilege (anon=f, authenticated=t) — never inferred from
--   the REVOKE text.
--
-- READ-SURFACE NOTE (shared-table sweep): this RPC is a NEW reader of an EXISTING
--   row class (vendor tiers), not a new row class. It DELIBERATELY surfaces the
--   vendor-tier class that 20260709120000 §6 hid from attendees — but ONLY to
--   authenticated vendor-company members, through a SECURITY DEFINER function that
--   does NOT widen any table grant or RLS policy on gathering_tier. Non-members get
--   zero rows; anon cannot EXECUTE. No attendee surface changes.
--
-- Result set is naturally bounded — scoped to one gathering, whose tiers are capped
--   at 8 (Vol 14 Ch2) — so no artificial LIMIT/cap is imposed and none needs echoing
--   to the RPC contract.
--
-- Authority: Vol 14 Ch2/Ch11 (tiers, price, capacity). Patterns mirrored:
--   register_vendor_credential + _vendor_company_ids_for_caller() + the REVOKE/GRANT
--   posture in 20260709120000; gathering_tier schema 20260630180000. Traps handled:
--   #1 (REVOKE FROM PUBLIC), #2 (auth.uid() not current_user), RETURNS TABLE
--   ambiguous-column shadowing (every ref is alias-qualified `gt.`).
-- Forward-only. No rollback migration. No new dependency; within the locked stack.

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
       AND g.status IN ('PUBLISHED', 'ACTIVE', 'LIVE')             -- engine: ticketable status
     ORDER BY gt.price_ugx ASC, gt.tier_name ASC, gt.id ASC;
END;
$$;

-- Trap #1: Postgres grants EXECUTE to PUBLIC by default on a freshly created
-- function. REVOKE it (naming PUBLIC), then grant only the authenticated client
-- role. anon must NOT be able to enumerate vendor tiers.
REVOKE EXECUTE ON FUNCTION public.list_open_vendor_tiers(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.list_open_vendor_tiers(UUID) TO authenticated;
