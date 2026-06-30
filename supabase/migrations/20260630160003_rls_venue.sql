-- Migration: rls_venue
-- Session: S005 (rls-identity-layer)
-- Parent: S004 (go-live-slice) — REVOKE ALL on venue already in force
--
-- Capability: Row-level security on venue table — public read for active venues;
--             no client writes.
-- Authority:  Vol 04 Ch2 (Venue — Tier 1 Operational entity; public listings)
--             Vol 13 Ch7 (Gatherings reference Venue; discovery feed relies on venue data)
--             SOUL.md MVP Proof 2 (zero-login discovery — anon must read active venues)
--             ADR-016 (PostgREST RLS pattern)
--
-- Posture:
--   Venues are public listings — they contain no PII (name, address, geo, capacity).
--   Both anon and authenticated can SELECT active venues (is_active = true).
--   INSERT/UPDATE/DELETE are closed to client roles: venue registration is an admin
--   flow (no INSERT policy; no INSERT grant). This will open in a future admin RPC session.
--   service_role bypasses RLS.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. Enable RLS
-- ---------------------------------------------------------------------------
ALTER TABLE public.venue ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------------
-- 2. Row-level policy
-- ---------------------------------------------------------------------------

-- anon + authenticated: public read for active venues
CREATE POLICY venue_select_active
    ON public.venue
    FOR SELECT
    TO anon, authenticated
    USING (is_active = true);

-- No INSERT / UPDATE / DELETE policies → default-deny for client roles

-- ---------------------------------------------------------------------------
-- 3. Restore narrow grant
-- ---------------------------------------------------------------------------
GRANT SELECT ON TABLE public.venue TO anon, authenticated;
