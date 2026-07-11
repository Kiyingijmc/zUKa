-- Migration: fn_my_tickets
-- Session: S029 (purchase-ui-backend-prereqs) — deliverable 3.
--
-- WHY (living-doc §7/§8, API law 10): the Tickets tab (FDES-02) and the
--   PendingMeter both need the caller's own tickets joined to their gathering —
--   one round-trip, render-ready. Today the client would read the ticket table
--   directly (ticket_select_own RLS). This RPC retires that direct read: the
--   RLS SELECT policy stays as defence-in-depth, but the client stops SELECTing
--   the table (one screen ≈ one read RPC).
--
-- SCOPE: the held/active set the Tickets tab renders — PAYMENT_PENDING (the
--   PendingMeter poll), ISSUED, CHECKED_IN. Terminal/transfer states
--   (EXPIRED/FAILED/REFUNDED/REVOKED/GIFT_*/TRANSFERRING/...) are a later feature
--   and are intentionally not listed here (gift/transfer is unbuilt — API §4).
--
-- CALLER-SCOPING (trap #2): owner_id is resolved from auth.uid() (never
--   current_user, which in a SECURITY DEFINER function is the owner). Another
--   Person's ticket is never visible — proven in s026.
--
-- is_live: the gathering is live now (status = 'LIVE') — drives the Tickets-tab
--   coral badge (FDES-02: coral only while the held ticket's gathering is live).
--
-- ORDER: upcoming gatherings first (soonest first), then past (most recent
--   first). LIMIT 100 (law 3 — bounded; no unbounded param).
--
-- Trap #1 (auto-grant): REVOKE PUBLIC, anon + GRANT authenticated only (a
--   caller-scoped read is never anon). Effective ACL asserted in s026.
-- Authority: living-doc §7/§8 · API laws 1, 2, 3, 10 · ticket RLS (S005).
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.my_tickets()
RETURNS TABLE (
    ticket_id        UUID,
    ticket_ref       TEXT,
    status           TEXT,
    qr_token         UUID,
    gathering_id     UUID,
    gathering_title  TEXT,
    venue_name       TEXT,
    starts_at        TIMESTAMPTZ,
    ends_at          TIMESTAMPTZ,
    gathering_status TEXT,
    is_live          BOOLEAN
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
        RAISE EXCEPTION 'Authentication required to list your tickets'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person_id
      FROM public.person
     WHERE auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- All query columns are alias-qualified (tk/g/v) so no bare reference
    -- collides with an implicit OUT-param of the RETURNS TABLE (trap #4).
    RETURN QUERY
    SELECT
        tk.id,
        tk.ticket_ref,
        tk.status,
        tk.qr_token,
        g.id,
        g.title,
        v.name,
        g.starts_at,
        g.ends_at,
        g.status,
        (g.status = 'LIVE')
    FROM public.ticket tk
    JOIN public.gathering g ON g.id = tk.gathering_id
    LEFT JOIN public.venue v ON v.id = g.venue_id
    WHERE tk.owner_id = v_person_id
      AND tk.status IN ('PAYMENT_PENDING', 'ISSUED', 'CHECKED_IN')
    ORDER BY
        (g.starts_at >= now()) DESC,
        CASE WHEN g.starts_at >= now() THEN g.starts_at END ASC NULLS LAST,
        g.starts_at DESC
    LIMIT 100;
END $$;

-- Trap #1: revoke the auto-grant; a caller-scoped list is authenticated-only.
REVOKE EXECUTE ON FUNCTION public.my_tickets() FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.my_tickets() TO authenticated;
