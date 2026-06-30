-- Migration: harden_table_grants
-- Session: S004-addendum (go-live-slice / security hardening)
--
-- Capability: Close direct-write/read exposure on sensitive tables before any
--             anon/authenticated traffic reaches them.
-- Authority:  SOUL.md red line 3 (event store append-only; INSERT must go through
--                      SECURITY DEFINER RPCs, not direct client write)
--             ADR-015 (append-only Event Store)
--             zuka-security review S004 — Critical: RLS-disabled sibling tables
--                      exposed to client roles; Medium: anon full-row gathering grant
--
-- What and why:
--
--   REVOKE ALL on person/ticket/venue/domain_events from anon + authenticated:
--     These four tables have no RLS policies yet — S005 owns that work. Until
--     per-row policies exist, zero direct client access is the safest default.
--     All reads and writes flow through SECURITY DEFINER RPCs (which run as the
--     table owner, bypassing grants). This establishes the "REVOKE first, restore
--     narrow access via RLS policy" two-layer discipline that S005 will complete.
--
--   REVOKE SELECT on gathering from anon:
--     rls_discovery.sql granted anon SELECT on the full gathering row. The RLS
--     policy "anon_select_discoverable" filters rows but not columns — anon could
--     read organiser_id, description, and attributes via PostgREST. Revoking the
--     direct table grant closes the column leak. Anon reads gatherings exclusively
--     through discovery_feed() (SECURITY DEFINER, 9 curated columns only).
--     authenticated retains SELECT (backed by "auth_select_all" policy) so the
--     organiser dashboard can query its own gatherings.
--
--   ALTER TABLE domain_events ENABLE ROW LEVEL SECURITY:
--     The append-only trigger blocks UPDATE/DELETE/TRUNCATE but not INSERT. With
--     RLS on and no INSERT policy for client roles, direct domain_events INSERT is
--     blocked by default-deny. SECURITY DEFINER RPCs write through as postgres.
--
-- What is NOT changed:
--   service_role retains full access — used by Supabase admin and migration tooling.
--   authenticated retains SELECT on gathering — organiser dashboard read path.
--   The existing "anon_select_discoverable" policy on gathering is retained (harmless
--   without the grant; S005 can remove or extend it with the full policy pass).
--
-- Forward-only. No rollback migration.

-- 1. Close direct client access to all sensitive tables.
REVOKE ALL ON TABLE public.person        FROM anon, authenticated;
REVOKE ALL ON TABLE public.ticket        FROM anon, authenticated;
REVOKE ALL ON TABLE public.venue         FROM anon, authenticated;
REVOKE ALL ON TABLE public.domain_events FROM anon, authenticated;

-- 2. Close the anon full-row gathering column leak.
--    discovery_feed() (SECURITY DEFINER) is now the sole anon read path.
REVOKE SELECT ON TABLE public.gathering FROM anon;

-- 3. Default-deny RLS on domain_events closes the direct INSERT path for client roles.
ALTER TABLE public.domain_events ENABLE ROW LEVEL SECURITY;
