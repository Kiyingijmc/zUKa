-- Migration: fn_my_vendor_events
-- Session: F032 (vendor-hub-status-c1)
--
-- Capability: the vendor's "My events" READ surface — the door C1 gives F009's
--   otherwise deep-link-only vendor console. `/vendor` lists the gatherings the
--   caller's vendor team(s) are registered for (a vendor credential exists), so a
--   vendor can find and open the per-event hub. Today NO such read exists: F009's
--   console is reachable only by `zuka://g/<id>/vendors`, and the only vendor-side
--   gathering reads are `vendor_console_context` (ONE gathering, needs the id) and
--   the attendee-facing `vendor_feed`. This is that missing list. Read-only: no
--   writes, no funds move, NO domain event emitted (ADR-015).
--
-- Contract: no parameters — caller-scoped BY CONSTRUCTION (nothing to inject).
--   Returns ONLY gatherings the caller's own team(s) hold a vendor credential in:
--     gathering_id · title · starts_at · ends_at · gathering_status ·
--     presence_status (the team's vendor_presence.status if it has checked in,
--     else NULL). Ordered live -> upcoming -> past. Bounded read: LIMIT 50 (API
--     law 3; the cap is echoed into ZUKA_FLUTTER_RPC_CONTRACT.md §5 so the client
--     designs around it — a cap the backend knows but the client doesn't is a
--     silent bug, RS029-F3). The client buckets the rows into Upcoming / Live /
--     Past sections; presence_status drives the "live now" glance.
--
-- OWN-TEAM-ONLY (the access-control boundary — no cross-vendor leakage):
--   every candidate gathering is joined through a vendor credential whose
--   vendor_team_id is in `_vendor_team_ids_for_caller()` — the SAME owner-or-team-
--   member helper the vendor order RPCs use (ADR-022; S027's `my_vendor_orders`
--   authorizes identically). A caller therefore NEVER sees a gathering it is not
--   itself registered for. The s075 suite proves this with two companies sharing
--   one gathering plus a third registered for a different gathering: each caller
--   sees ONLY its own registered gathering(s), never the other's.
--
-- CALLER-SCOPING (SECURITY DEFINER trap #2): identity is resolved via auth.uid()
--   inside the helper, NEVER current_user (which under SECURITY DEFINER is the
--   function owner, postgres). anon is denied at the ACL (REVOKE below); the
--   auth.uid() IS NULL guard is defence-in-depth for that path.
--
-- NON-VENDOR / PERSON-LESS AUTHED CALLER: gets an EMPTY result set (the JOIN on
--   the caller's team ids yields nothing) — NOT a 42501 raise. "You are registered
--   for nothing yet" and "you are not a vendor" render the same honest empty list;
--   the client shows the empty state, never an error. A 42501 would be a leak-
--   through the wrapper maps to a generic "something went wrong" (RPC contract §2)
--   — the wrong signal for a legitimate empty.
--
-- ONE ROW PER GATHERING: a caller registered in the same gathering via two teams
--   collapses to one row (DISTINCT ON (g.id)); the presence_status shown is that
--   of the team with the most recent presence (created_at DESC). The hub itself
--   re-resolves the acting team via `vendor_console_context(gid)` on open, so this
--   list only needs enough to bucket and glance.
--
-- ORDERING buckets: live -> upcoming -> past (no DRAFT bucket — a vendor only ever
--   holds a credential in a PUBLISHED/LIVE gathering, never a draft). Within
--   live+upcoming: soonest first. Within past: most recent first. gathering_id is
--   the final deterministic tiebreaker. Mirrors list_my_gatherings (S052) minus
--   the draft rank.
--
-- READ-SURFACE NOTE (shared-table sweep): this RPC reads gathering, ticket, and
--   vendor_presence — all as EXISTING row classes, no new row class introduced. It
--   widens NO table grant and NO RLS policy; it runs SECURITY DEFINER and self-
--   scopes every credential to the caller's own team ids. Non-members get zero
--   rows; anon cannot EXECUTE. No attendee surface changes.
--
-- Grant posture: MIGRATION_GRANT_CONVENTION.md (S050) 4-role REVOKE — strips the
--   PUBLIC path AND every baseline per-role grant regardless of create-time posture
--   — then GRANT authenticated only (a caller-scoped read is never anon). Effective
--   ACL asserted live in s075 via has_function_privilege, not trusted from DDL text.
--
-- Authority:  Design spec 2026-07-21-vendor-live-dashboard-design.md §4 (navigation),
--             §5 (Status tab), §11 (C1) · ADR-016 (Supabase-first) · ADR-022
--             (_vendor_team_ids_for_caller helper) · ADR-027 (a list door, not a
--             dashboard — no counts/analytics/attendee data) · Vol 14 (vendor
--             credential + presence lifecycle) · three-axis readiness (DRL-safe).
--             Traps handled: #1 (REVOKE FROM PUBLIC), #2 (auth.uid() not
--             current_user), RETURNS TABLE ambiguous-column (every output column is
--             sourced from the subquery alias q).
--
-- Forward-only. No rollback migration. No new dependency; within the locked stack.

CREATE OR REPLACE FUNCTION public.my_vendor_events()
RETURNS TABLE (
    gathering_id      UUID,
    title             TEXT,
    starts_at         TIMESTAMPTZ,
    ends_at           TIMESTAMPTZ,
    gathering_status  TEXT,
    presence_status   TEXT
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
    -- helper). Anon is denied at the ACL; this is defence-in-depth.
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to list your vendor events'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- All output columns are taken from the subquery alias q, so no bare reference
    -- collides with an implicit OUT-param of the RETURNS TABLE (trap #4). The rank
    -- is computed once in q and reused by ORDER BY. DISTINCT ON (g.id) collapses a
    -- gathering registered via more than one of the caller's teams to a single row,
    -- keeping the presence of the team with the most recent presence.
    RETURN QUERY
    SELECT q.gathering_id, q.title, q.starts_at, q.ends_at,
           q.gathering_status, q.presence_status
    FROM (
        SELECT DISTINCT ON (g.id)
            g.id        AS gathering_id,
            g.title     AS title,
            g.starts_at AS starts_at,
            g.ends_at   AS ends_at,
            g.status    AS gathering_status,
            vp.status   AS presence_status,
            CASE
                WHEN g.status = 'LIVE'                          THEN 0  -- live now
                WHEN g.status IN ('ENDED','CLOSED','CANCELLED') THEN 2  -- terminal -> past
                WHEN g.ends_at < now()                         THEN 2  -- elapsed -> past
                ELSE 1                                                  -- PUBLISHED upcoming
            END AS sort_rank
        FROM public.gathering g
        JOIN public.ticket tk
          ON tk.gathering_id   = g.id
         AND tk.ticket_type    = 'vendor'
         AND tk.vendor_team_id IN (SELECT public._vendor_team_ids_for_caller())
        LEFT JOIN public.vendor_presence vp
          ON vp.gathering_id   = g.id
         AND vp.vendor_team_id = tk.vendor_team_id
        ORDER BY g.id, vp.created_at DESC NULLS LAST
    ) q
    ORDER BY
        q.sort_rank,
        CASE WHEN q.sort_rank <= 1 THEN q.starts_at END ASC  NULLS LAST,  -- live+upcoming: soonest first
        CASE WHEN q.sort_rank =  2 THEN q.starts_at END DESC NULLS LAST,  -- past: most recent first
        q.gathering_id
    LIMIT 50;
END $$;

-- Grant posture (MIGRATION_GRANT_CONVENTION.md, S050): name all four grantees in
-- the REVOKE so neither the PUBLIC path nor any baseline per-role grant survives,
-- then grant back only authenticated (a caller-scoped read is never anon).
REVOKE EXECUTE ON FUNCTION public.my_vendor_events()
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.my_vendor_events() TO authenticated;
