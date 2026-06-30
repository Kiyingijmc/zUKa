-- Migration: rls_discovery
-- Session: S004 (go-live-slice)
--
-- Capability: RLS posture for the gathering table — enables zero-login discovery
--             (MVP Proof 2) while keeping all writes inside SECURITY DEFINER RPCs.
-- Authority:  Vol 15 (Discovery), CLAUDE.md §Security by default (default-deny RLS),
--             ADR-016 (writes via audited RPC, not direct client mutation)
--
-- Scope: gathering table ONLY. person, ticket, venue, domain_events untouched here.
--
-- Posture — who can do what, and why:
--   anon          SELECT only rows where is_discoverable = true. Powers the
--                 zero-login feed and direct PostgREST reads of public gatherings.
--   authenticated SELECT all rows (organisers must see their own DRAFTs; broader
--                 per-row narrowing is deferred to the identity/persona session).
--   No INSERT / UPDATE / DELETE policy exists for any client role. With RLS enabled
--   and no write policy, all client writes are denied by default — mutation flows
--   exclusively through create_gathering / publish_gathering / go_live, which run
--   SECURITY DEFINER and bypass RLS as the table owner. This makes "writes only via
--   audited RPC" a structural guarantee, not a convention.
--
--   discovery_feed() (SECURITY DEFINER) does not depend on these policies, but the
--   GRANT SELECT below also lets anon/authenticated read the table directly through
--   PostgREST under the row filters above.
--
-- Forward-only. No rollback migration.

ALTER TABLE public.gathering ENABLE ROW LEVEL SECURITY;

-- Anonymous (zero-login) visitors: only discoverable gatherings.
CREATE POLICY "anon_select_discoverable"
    ON public.gathering
    FOR SELECT
    TO anon
    USING (is_discoverable = true);

-- Authenticated persons: read all gatherings (incl. own DRAFTs).
-- Tighter per-row ownership scoping is deferred to the identity/persona session.
CREATE POLICY "auth_select_all"
    ON public.gathering
    FOR SELECT
    TO authenticated
    USING (true);

-- Schema usage (idempotent — safe if already granted by Supabase defaults).
GRANT USAGE ON SCHEMA public TO anon, authenticated;

-- Table-level SELECT privilege; row visibility still governed by the policies above.
GRANT SELECT ON TABLE public.gathering TO anon, authenticated;
