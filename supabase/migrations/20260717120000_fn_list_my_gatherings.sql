-- Migration: fn_list_my_gatherings
-- Session: S052 (hosting-your-gatherings-rpc)
--
-- Capability: The organiser RECOVERY-READ surface (Hosting robustness A2, backend
--             half). Today no organiser read surface exists: a crashed app after
--             create orphans the DRAFT, and §5C "Ready" is single-gathering screen
--             state only — the publish-ok/go-live-failed partial chain is only
--             recoverable if you never left the screen. list_my_gatherings() is the
--             reconcile read that fixes all of that. It unblocks the F-track
--             "Your gatherings" screen (hosting-your-gatherings-screen).
--
-- Contract: no parameters — caller-scoped BY CONSTRUCTION (nothing to inject).
--   Returns ONLY the caller's own gatherings: id, title, status, starts_at,
--   ends_at, venue_name, tier_count. Ordered live -> upcoming -> draft -> past.
--   Bounded read: LIMIT 50 (API law 3; the cap is echoed into
--   ZUKA_FLUTTER_RPC_CONTRACT.md §5 so the client designs around it — a cap the
--   backend knows but the client doesn't is a silent bug, RS029-F3).
--
-- CALLER-SCOPING (SECURITY DEFINER trap #2): organiser_id is resolved from
--   auth.uid() -> person, NEVER current_user (which in a SECURITY DEFINER function
--   is the owner, postgres). Another organiser's gatherings are never visible.
--
-- PERSON-LESS AUTHED CALLER: an authenticated caller with no Person row gets an
--   EMPTY result set (RETURN; no rows) — NOT a 42501 raise. The recovery surface's
--   honest state for "you have nothing yet" is the same empty list whether the
--   cause is no-Person or zero-gatherings; the client renders "go to Create". A
--   42501 would be a leak-through the wrapper maps to a generic "something went
--   wrong" (RPC contract §2) — wrong signal for a legitimate empty. Anon is denied
--   at the ACL (REVOKE below) so it never reaches the body; the auth.uid() IS NULL
--   guard is defence-in-depth for that path.
--
-- tier_count: the organiser's OWN active ticket tiers only — is_active = true AND
--   vendor_category_id IS NULL. Vendor tiers (a separate marketplace concept, the
--   RS021 read-isolation lesson) are excluded, matching the 8-cap create_tier
--   surface and gathering_detail's attendee-tier view.
--
-- ORDERING buckets (spec §2 A2): live -> upcoming -> draft -> past. DRAFT ranks
--   above past even when its time has elapsed — an orphaned draft is the exact
--   crash-recovery row the organiser needs to see, not a buried "past" entry.
--   Within live+upcoming: soonest first. Within draft+past: most recent first.
--   id is the final deterministic tiebreaker.
--
-- Grant posture: MIGRATION_GRANT_CONVENTION.md (S050) 4-role REVOKE — strips the
--   PUBLIC path AND every baseline per-role grant regardless of create-time posture
--   — then GRANT authenticated only (a caller-scoped read is never anon). Effective
--   ACL asserted live in s052 via has_function_privilege, not trusted from DDL text.
--
-- Authority:  Design spec 2026-07-16-hosting-robustness-design.md §2 (A2), §6 slice 2
--             ADR-016 (Supabase-first) · ADR-027 (recovery read, not a dashboard —
--                      no edit/delete/analytics/attendee-counts) · Vol 13 (Gathering)
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.list_my_gatherings()
RETURNS TABLE (
    id          UUID,
    title       TEXT,
    status      TEXT,
    starts_at   TIMESTAMPTZ,
    ends_at     TIMESTAMPTZ,
    venue_name  TEXT,
    tier_count  INTEGER
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid  UUID;
    v_person_id   UUID;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to list your gatherings'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT p.id INTO v_person_id
      FROM public.person p
     WHERE p.auth_user_id = v_caller_uid;

    -- Person-less authed caller: clean empty, not a 42501 leak-through (see header).
    IF NOT FOUND THEN
        RETURN;
    END IF;

    -- All output columns are taken from the subquery alias q, so no bare reference
    -- collides with an implicit OUT-param of the RETURNS TABLE (trap #4). The rank
    -- is computed once in q and reused by ORDER BY.
    RETURN QUERY
    SELECT q.id, q.title, q.status, q.starts_at, q.ends_at, q.venue_name, q.tier_count
    FROM (
        SELECT
            g.id,
            g.title,
            g.status,
            g.starts_at,
            g.ends_at,
            v.name AS venue_name,
            (SELECT count(*)
               FROM public.gathering_tier gt
              WHERE gt.gathering_id       = g.id
                AND gt.is_active          = true
                AND gt.vendor_category_id IS NULL)::int AS tier_count,
            CASE
                WHEN g.status = 'LIVE'                           THEN 0  -- live now
                WHEN g.status = 'DRAFT'                          THEN 2  -- draft (orphan-recoverable)
                WHEN g.status IN ('ENDED', 'CLOSED', 'CANCELLED') THEN 3  -- terminal -> past
                WHEN g.ends_at < now()                           THEN 3  -- elapsed but not terminal -> past
                ELSE 1                                                    -- PUBLISHED/ACTIVE upcoming
            END AS sort_rank
        FROM public.gathering g
        LEFT JOIN public.venue v ON v.id = g.venue_id
        WHERE g.organiser_id = v_person_id
    ) q
    ORDER BY
        q.sort_rank,
        CASE WHEN q.sort_rank <= 1 THEN q.starts_at END ASC  NULLS LAST,  -- live+upcoming: soonest first
        CASE WHEN q.sort_rank >= 2 THEN q.starts_at END DESC NULLS LAST,  -- draft+past: most recent first
        q.id
    LIMIT 50;
END $$;

-- Grant posture (MIGRATION_GRANT_CONVENTION.md, S050): name all four grantees in
-- the REVOKE so neither the PUBLIC path nor any baseline per-role grant survives,
-- then grant back only authenticated (a caller-scoped read is never anon).
REVOKE EXECUTE ON FUNCTION public.list_my_gatherings()
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.list_my_gatherings() TO authenticated;
