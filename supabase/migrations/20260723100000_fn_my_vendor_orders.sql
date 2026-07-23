-- Migration: fn_my_vendor_orders
-- Session: S078 (vendor-my-orders-read-rpc)
-- Parent: 20260722130000_fn_my_team_vendor_orders.sql (S076 — the TEAM/vendor side)
--
-- Capability: the ATTENDEE/buyer's "My orders" READ surface — the live status list of
--   the orders the caller has placed against booths, for screen 4 ("My order") of the
--   B2 ordering client (design spec 2026-07-21-vendor-attendee-order-feed-design.md §4,
--   §6). Today an attendee reads their own orders ONLY through the base-table RLS policy
--   `vendor_order_select_buyer` (S025, 20260710100000_vendor_order.sql:184) — the raw
--   row: `vendor_company_id` (an id, not a name), every column, no server ordering, no
--   filter. That is unsuitable for a status-list screen. This RPC is that missing, shaped
--   BUYER-side read — the mirror of S076's `my_team_vendor_orders` (the vendor/team side).
--   Read-only: no writes, no funds move, NO domain event emitted (ADR-015). The write
--   path (place/cancel/collect, S025/S027) is untouched.
--
-- Contract: my_vendor_orders(p_gathering_id UUID DEFAULT NULL).
--   Returns the orders whose buyer_person_id resolves to the caller (via
--   person.auth_user_id = auth.uid()). Output columns:
--     id · vendor_company_name (the booth's vendor_company.name via
--       vendor_order.vendor_company_id — so the buyer sees "who am I waiting on") ·
--       status · items · listed_value_ugx · order_qr_token (the pickup QR shown at the
--       booth) · placed_at · ready_at · collected_at · terminal_at.
--   Optional p_gathering_id: when non-NULL it restricts to that one gathering; when NULL
--   every gathering's orders for the caller are returned (the buyer's full order history).
--   NOTE (vs the team side): there is NO p_status filter here — the B design spec §6 asks
--   only for a gathering filter; the buyer's "My order" screen buckets by status client-
--   side. Do not add p_status without a spec change. Bounded read: LIMIT 200 (API law 3;
--   echoed into ZUKA_FLUTTER_RPC_CONTRACT.md §5 so the client designs around it, RS029-F3).
--
-- ORDERING (design §4 "My order"): live-queue-first. Active states (PLACED/PREPARING/
--   READY) sort before every terminal state (COLLECTED/REJECTED/CANCELLED/EXPIRED);
--   within each bucket the SOONEST placed_at comes first; id is the final deterministic
--   tiebreaker. A LIMIT that trims therefore drops terminal rows first, never a live one.
--
-- CALLER-SCOPING (the access-control boundary — no cross-buyer leakage): every row is
--   gated on `vo.buyer_person_id IN (SELECT id FROM public.person WHERE auth_user_id =
--   auth.uid())` — the SAME identity binding `vendor_order_select_buyer` uses, resolved
--   INSIDE the function via auth.uid() (SECURITY DEFINER trap #2: never current_user,
--   which under SECURITY DEFINER is the function owner, postgres). A caller NEVER sees
--   another buyer's orders, even at the same gathering. anon is denied at the ACL (REVOKE
--   below); the auth.uid() IS NULL guard is defence-in-depth for that path.
--
-- NO-ORDERS AUTHED CALLER: gets an EMPTY result set (the caller has placed nothing, or
--   nothing in the filtered gathering) — NOT a raise. The client shows the empty state.
--
-- MONEY-BLIND (SOUL red line 4 · NPS Act 2020): there is NO payment/paid state on the
--   wire — `listed_value_ugx` is the in-app LISTED order value (server-computed at
--   placement), never a confirmed/received amount. vendor_order carries no PAID state at
--   all (the status CHECK deliberately omits it); the buyer pays the vendor's MoMo
--   directly and ZUKA is blind to it. This read echoes only what the row already holds.
--
-- READ-SURFACE NOTE (shared-table sweep): this RPC reads vendor_order and vendor_company
--   as EXISTING row classes; it introduces NO new row class, widens NO table grant, and
--   changes NO RLS policy. It runs SECURITY DEFINER and self-scopes every row to the
--   caller's own buyer_person_id. Callers with no orders get zero rows; anon cannot
--   EXECUTE. No attendee/organiser/back-office surface changes.
--
-- Grant posture: MIGRATION_GRANT_CONVENTION.md (S050) 4-role REVOKE — strips the PUBLIC
--   path AND every baseline per-role grant regardless of create-time posture — then GRANT
--   authenticated only (a caller-scoped read is never anon). Effective ACL asserted live
--   in s078 via has_function_privilege, not trusted from DDL text.
--
-- Authority:  Design spec 2026-07-21-vendor-attendee-order-feed-design.md §4 (screen 4),
--             §6 (the one backend addition), §9 (B2 slice) · ADR-015 (append-only,
--             read-only here) · ADR-016 (Supabase-first) · ADR-022 (SECURITY DEFINER
--             helper pattern) · SOUL red line 4 (money-blind) · Vol 14 (vendor order
--             fulfilment). Traps handled: #1 (REVOKE FROM PUBLIC), #2 (auth.uid() not
--             current_user), RETURNS TABLE ambiguous-column (every output column is
--             sourced from the subquery alias q).
--
-- Forward-only. No rollback migration. No new dependency; within the locked stack.

CREATE OR REPLACE FUNCTION public.my_vendor_orders(
    p_gathering_id UUID DEFAULT NULL
)
RETURNS TABLE (
    id                  UUID,
    vendor_company_name TEXT,
    status              TEXT,
    items               JSONB,
    listed_value_ugx    BIGINT,
    order_qr_token      UUID,
    placed_at           TIMESTAMPTZ,
    ready_at            TIMESTAMPTZ,
    collected_at        TIMESTAMPTZ,
    terminal_at         TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid UUID;
BEGIN
    -- Auth guard (trap #2: bind identity to the CALLER via auth.uid()). Anon is denied
    -- at the ACL; this is defence-in-depth for that path.
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to list your vendor orders'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- All output columns are taken from the subquery alias q, so no bare reference
    -- collides with an implicit OUT-param of the RETURNS TABLE (ambiguous-column trap).
    -- sort_rank is computed once in q and reused by ORDER BY: active states (0) before
    -- terminal (1), soonest placed_at first within each bucket.
    RETURN QUERY
    SELECT q.id, q.vendor_company_name, q.status, q.items, q.listed_value_ugx,
           q.order_qr_token, q.placed_at, q.ready_at, q.collected_at, q.terminal_at
    FROM (
        SELECT
            vo.id               AS id,
            vc.name             AS vendor_company_name,
            vo.status           AS status,
            vo.items            AS items,
            vo.listed_value_ugx AS listed_value_ugx,
            vo.order_qr_token   AS order_qr_token,
            vo.placed_at        AS placed_at,
            vo.ready_at         AS ready_at,
            vo.collected_at     AS collected_at,
            vo.terminal_at      AS terminal_at,
            CASE
                WHEN vo.status IN ('PLACED','PREPARING','READY') THEN 0  -- live queue
                ELSE 1                                                   -- terminal
            END AS sort_rank
        FROM public.vendor_order vo
        JOIN public.vendor_company vc
          ON vc.id = vo.vendor_company_id
        WHERE vo.buyer_person_id IN (
                  SELECT p.id FROM public.person p WHERE p.auth_user_id = v_caller_uid
              )
          AND (p_gathering_id IS NULL OR vo.gathering_id = p_gathering_id)
    ) q
    ORDER BY
        q.sort_rank,       -- live queue before terminal
        q.placed_at ASC,   -- oldest un-worked order at the top of each bucket
        q.id
    LIMIT 200;
END $$;

-- Grant posture (MIGRATION_GRANT_CONVENTION.md, S050): name all four grantees in the
-- REVOKE so neither the PUBLIC path nor any baseline per-role grant survives, then grant
-- back only authenticated (a caller-scoped read is never anon).
REVOKE EXECUTE ON FUNCTION public.my_vendor_orders(UUID)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.my_vendor_orders(UUID) TO authenticated;
