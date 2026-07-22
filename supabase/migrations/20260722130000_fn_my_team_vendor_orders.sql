-- Migration: fn_my_team_vendor_orders
-- Session: S076 (vendor-team-orders-read-rpc)
--
-- Capability: the vendor TEAM's Orders-tab READ surface — the live order queue for
--   one gathering. Sub-project C's Orders tab (vendor-hub-orders-c3) needs a list of
--   the orders placed against the caller's vendor team(s) at a given gathering so the
--   team can work the queue (accept → ready → collect). Today NO vendor-side order-
--   LIST read exists: teams can read `vendor_order` only through the base-table RLS
--   policy `vendor_order_select_team` (S025), which exposes the raw row —
--   `buyer_person_id` (an id, not a name), every column, and no server-side ordering
--   or filtering. That is unsuitable for a client list screen. This is that missing,
--   shaped read. Read-only: no writes, no funds move, NO domain event emitted
--   (ADR-015). The write path (accept/ready/reject/collect, S025) is untouched.
--
-- Contract: my_team_vendor_orders(p_gathering_id UUID, p_status TEXT DEFAULT NULL).
--   Returns the orders whose vendor_team_id is in the caller's own team set AND whose
--   gathering_id = p_gathering_id. Output columns:
--     id · buyer_display (the buyer's person.display_name — never raw PII beyond the
--       existing display name) · status · items · listed_value_ugx · order_qr_token ·
--       placed_at · ready_at · collected_at · terminal_at.
--   Optional p_status: when non-NULL it restricts to that single status (validated
--   against the vendor_order_status_chk domain — an unknown value is a 22023 raise,
--   not a silent empty); when NULL every status for the gathering is returned and the
--   client buckets by status. Bounded read: LIMIT 200 (API law 3; echoed into
--   ZUKA_FLUTTER_RPC_CONTRACT.md §5 so the client designs around it — a cap the
--   backend knows but the client doesn't is a silent bug, RS029-F3).
--
-- ORDERING (the "heartbeat queue", design §5 Orders tab): live-queue-first. Active
--   states (PLACED/PREPARING/READY) sort before every terminal state
--   (COLLECTED/REJECTED/CANCELLED/EXPIRED); within each bucket the SOONEST placed_at
--   comes first (the oldest un-worked order is the top of the queue). id is the final
--   deterministic tiebreaker. A LIMIT that trims therefore drops terminal rows first,
--   never a live one.
--
-- OWN-TEAM-ONLY (the access-control boundary — no cross-team leakage): every row is
--   gated on `vendor_team_id IN (SELECT public._vendor_team_ids_for_caller())` — the
--   SAME owner-or-team-member helper (ADR-022) the vendor order write RPCs and
--   my_vendor_events use. A caller NEVER sees another team's or another company's
--   orders, even when both vend at the same gathering. The s076 suite proves this
--   with two companies sharing one gathering (mirrors s075's two-company proof): each
--   caller sees ONLY its own team's orders.
--
-- CALLER-SCOPING (SECURITY DEFINER trap #2): identity is resolved via auth.uid()
--   inside the helper, NEVER current_user (which under SECURITY DEFINER is the
--   function owner, postgres). anon is denied at the ACL (REVOKE below); the
--   auth.uid() IS NULL guard is defence-in-depth for that path.
--
-- NON-VENDOR / NO-ORDERS AUTHED CALLER: gets an EMPTY result set (the caller's team
--   set yields nothing, or the team has no orders in this gathering) — NOT a 42501
--   raise. "You have no orders here yet" and "you are not a vendor" render the same
--   honest empty list; the client shows the empty state, never an error.
--
-- MONEY-BLIND (SOUL red line 4 · NPS Act 2020): there is NO payment/paid state on the
--   wire — `listed_value_ugx` is the in-app LISTED order value (server-computed at
--   placement), never a confirmed/received amount. vendor_order carries no PAID state
--   at all (the status CHECK deliberately omits it); the buyer pays the vendor's MoMo
--   directly and ZUKA is blind to it. This read echoes only what the row already holds.
--
-- READ-SURFACE NOTE (shared-table sweep): this RPC reads vendor_order and person as
--   EXISTING row classes; it introduces NO new row class, widens NO table grant, and
--   changes NO RLS policy. It runs SECURITY DEFINER and self-scopes every row to the
--   caller's own team ids. Non-members get zero rows; anon cannot EXECUTE. No attendee
--   surface changes.
--
-- Grant posture: MIGRATION_GRANT_CONVENTION.md (S050) 4-role REVOKE — strips the
--   PUBLIC path AND every baseline per-role grant regardless of create-time posture —
--   then GRANT authenticated only (a caller-scoped read is never anon). Effective ACL
--   asserted live in s076 via has_function_privilege, not trusted from DDL text.
--
-- Authority:  Design spec 2026-07-21-vendor-live-dashboard-design.md §5 (Orders tab),
--             §7 (C3) · ADR-015 (append-only, read-only here) · ADR-016 (Supabase-
--             first) · ADR-022 (_vendor_team_ids_for_caller helper) · SOUL red line 4
--             (money-blind) · Vol 14 (vendor order fulfilment). Traps handled: #1
--             (REVOKE FROM PUBLIC), #2 (auth.uid() not current_user), RETURNS TABLE
--             ambiguous-column (every output column is sourced from the subquery alias q).
--
-- Forward-only. No rollback migration. No new dependency; within the locked stack.

CREATE OR REPLACE FUNCTION public.my_team_vendor_orders(
    p_gathering_id UUID,
    p_status       TEXT DEFAULT NULL
)
RETURNS TABLE (
    id                UUID,
    buyer_display     TEXT,
    status            TEXT,
    items             JSONB,
    listed_value_ugx  BIGINT,
    order_qr_token    UUID,
    placed_at         TIMESTAMPTZ,
    ready_at          TIMESTAMPTZ,
    collected_at      TIMESTAMPTZ,
    terminal_at       TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid UUID;
BEGIN
    -- Auth guard (trap #2: bind identity to the CALLER via auth.uid(), inside the
    -- helper below). Anon is denied at the ACL; this is defence-in-depth.
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to list your team''s vendor orders'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Validate the optional status filter against the vendor_order_status_chk domain.
    -- An unknown value is a caller error (22023), never a silent empty result that a
    -- client would misread as "no orders".
    IF p_status IS NOT NULL
       AND p_status NOT IN ('PLACED','PREPARING','READY','COLLECTED','REJECTED','CANCELLED','EXPIRED')
    THEN
        RAISE EXCEPTION 'Unknown vendor order status: %', p_status
            USING ERRCODE = 'invalid_parameter_value';
    END IF;

    -- All output columns are taken from the subquery alias q, so no bare reference
    -- collides with an implicit OUT-param of the RETURNS TABLE (trap #4). sort_rank is
    -- computed once in q and reused by ORDER BY: active states (0) before terminal (1),
    -- soonest placed_at first within each bucket.
    RETURN QUERY
    SELECT q.id, q.buyer_display, q.status, q.items, q.listed_value_ugx,
           q.order_qr_token, q.placed_at, q.ready_at, q.collected_at, q.terminal_at
    FROM (
        SELECT
            vo.id               AS id,
            p.display_name      AS buyer_display,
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
        JOIN public.person p
          ON p.id = vo.buyer_person_id
        WHERE vo.gathering_id = p_gathering_id
          AND vo.vendor_team_id IN (SELECT public._vendor_team_ids_for_caller())
          AND (p_status IS NULL OR vo.status = p_status)
    ) q
    ORDER BY
        q.sort_rank,       -- live queue before terminal
        q.placed_at ASC,   -- oldest un-worked order at the top of each bucket
        q.id
    LIMIT 200;
END $$;

-- Grant posture (MIGRATION_GRANT_CONVENTION.md, S050): name all four grantees in the
-- REVOKE so neither the PUBLIC path nor any baseline per-role grant survives, then
-- grant back only authenticated (a caller-scoped read is never anon).
REVOKE EXECUTE ON FUNCTION public.my_team_vendor_orders(UUID, TEXT)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.my_team_vendor_orders(UUID, TEXT) TO authenticated;
