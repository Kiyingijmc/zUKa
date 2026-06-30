-- Migration: rls_ticket
-- Session: S005 (rls-identity-layer)
-- Parent: S004 (go-live-slice) — REVOKE ALL on ticket already in force
--
-- Capability: Row-level security on ticket table — authenticated reads their
--             own tickets; anon and INSERT/UPDATE/DELETE closed to client roles.
-- Authority:  Vol 14 Ch3 (Ticket lifecycle; ownership via owner_id → person.id)
--             Vol 14 Ch1 (Closed-system provenance doctrine; all mutations through RPCs)
--             ADR-016 (PostgREST RLS pattern)
--
-- Posture:
--   owner_id on ticket references person.id. The RLS predicate joins through
--   the person table to resolve the caller's auth_user_id to their person.id.
--   This means the subquery executes inside the SECURITY DEFINER of PostgREST's
--   request context where auth.uid() is set from the JWT.
--   No INSERT/UPDATE/DELETE policies: all ticket mutations go through
--   SECURITY DEFINER RPCs (issue_ticket, future transfer/redeem/refund).
--   service_role bypasses RLS.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. Enable RLS
-- ---------------------------------------------------------------------------
ALTER TABLE public.ticket ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------------
-- 2. Row-level policy
-- ---------------------------------------------------------------------------

-- authenticated: read own tickets (tickets where owner_id is their Person)
CREATE POLICY ticket_select_own
    ON public.ticket
    FOR SELECT
    TO authenticated
    USING (
        owner_id IN (
            SELECT id FROM public.person
             WHERE auth_user_id = auth.uid()
        )
    );

-- anon: no policies → default-deny
-- INSERT / UPDATE / DELETE: no policies → default-deny for all client roles

-- ---------------------------------------------------------------------------
-- 3. Restore narrow grant
-- ---------------------------------------------------------------------------
GRANT SELECT ON TABLE public.ticket TO authenticated;
