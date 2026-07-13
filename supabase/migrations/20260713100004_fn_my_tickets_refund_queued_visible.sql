-- Migration: fn_my_tickets_refund_queued_visible
-- Session: S030 (settlement-webhook-expired-recovery) — my_tickets scope
--          question RULED IN at the plan-gate (founder, 2026-07-13).
-- Parent: 20260711110002_fn_my_tickets.sql (S029)
--
-- WHY: S030 creates REFUND_QUEUED — real buyer money, verified paid, ticket
-- undeliverable, refund owed. The S029 filter (PAYMENT_PENDING/ISSUED/
-- CHECKED_IN) would hide that state from its own owner from day one of its
-- existence: "I paid and it vanished" (zuka-security S030 MED-1). That
-- contradicts the legal condition that the queue is a TRACKED payable — the
-- person owed the money must be able to see it is owed. One line in the
-- status filter; byte-faithful otherwise (verify by diff). REFUNDED remains
-- intentionally unlisted: once the refund is executed and recorded, the
-- obligation is discharged and the ticket leaves the held/active set (terminal
-- states stay a later feature, as the S029 header ruled). Flutter rendering
-- of the new state stays F-track (contract note: ZUKA_FLUTTER_RPC_CONTRACT.md
-- §5, edited this commit).
--
-- Cross-Person exposure unchanged: owner-scoped WHERE + owner-scoped RLS
-- backstop; REFUND_QUEUED is visible to its owner ONLY (s027 proves both
-- directions).
--
-- Authority: S030 plan-gate rulings (founder 2026-07-13) · API laws 2, 3, 10.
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
      AND tk.status IN ('PAYMENT_PENDING', 'ISSUED', 'CHECKED_IN', 'REFUND_QUEUED')
    ORDER BY
        (g.starts_at >= now()) DESC,
        CASE WHEN g.starts_at >= now() THEN g.starts_at END ASC NULLS LAST,
        g.starts_at DESC
    LIMIT 100;
END $$;

-- Trap 1: revoke the auto-grant; a caller-scoped list is authenticated-only.
-- (Re-stated for from-scratch ordering; effective ACL asserted in s026/s027.)
REVOKE EXECUTE ON FUNCTION public.my_tickets() FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.my_tickets() TO authenticated;
