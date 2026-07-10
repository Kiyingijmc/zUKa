-- =====================================================================
-- 20260710130000  Hygiene: CI-green grants + FORCE RLS backfill + R004-F1 residual
-- =====================================================================
-- Forward-only correction migration (ADR-015: no rollback; correct forward).
-- Consolidates three audit findings from the 2026-07-10 full-project audit,
-- all schema-hygiene, none semantic (no state machine, money, or event-store
-- behaviour changes). Verified against the live catalogue before authoring:
-- every affected table + function is postgres-owned and postgres carries
-- rolbypassrls=true, so the FORCE clauses cannot strand the SECURITY DEFINER
-- access paths.
--
-- CONCERN 1 (CI-green) — service_role lost EXECUTE on the discovery feeds.
--   20260704110000 did `REVOKE ALL … FROM PUBLIC` on both discovery feeds and
--   re-granted only anon + authenticated, silently stripping service_role's
--   implicit PUBLIC grant. On a clean-apply (which CI does, and the local dev
--   DB does NOT — it carries an out-of-band service_role grant that masked
--   this) test s014 [12] RAISEs and the job fails. This has been red since the
--   workflow's first run (2026-07-05). PostgREST executes server-key calls as
--   service_role, so the grant — not a test edit — is the correct fix.
--
-- CONCERN 2 (FORCE RLS backfill) — the ENABLE+FORCE house pattern (closes the
--   owner-bypass leg of the Supabase auto-grant trap) began ~S012; the 10
--   pre-pattern foundation tables were ENABLE-only. FORCE is defence-in-depth
--   here (postgres bypasses RLS today via rolbypassrls), but it makes the
--   invariant uniform and holds if an owner ever loses bypassrls or a future
--   non-superuser role owns the table. Client exposure is unchanged (ENABLE
--   already governs anon/authenticated; re-verified: anon is denied on
--   trust_profile both before and after).
--
-- CONCERN 3 (R004-F1 residual) — the three organiser write RPCs are still
--   anon-EXECUTE-able (GRANTed to authenticated but PUBLIC never revoked at
--   S004). The auth.uid() guard blocks actual abuse (probed live), but the
--   explicit REVOKE the review chain has owed since R004 is applied here.
--   authenticated retains EXECUTE (organiser flow runs authenticated).
-- =====================================================================

-- ── CONCERN 1 — restore service_role EXECUTE on the discovery feeds ──────────
GRANT EXECUTE ON FUNCTION public.discovery_feed(INT, INT) TO service_role;
GRANT EXECUTE ON FUNCTION public.discovery_feed_nearby(
    DOUBLE PRECISION, DOUBLE PRECISION, INT) TO service_role;

-- ── CONCERN 2 — FORCE RLS backfill on the 10 foundation tables ───────────────
ALTER TABLE public.person             FORCE ROW LEVEL SECURITY;
ALTER TABLE public.venue              FORCE ROW LEVEL SECURITY;
ALTER TABLE public.gathering          FORCE ROW LEVEL SECURITY;
ALTER TABLE public.gathering_tier     FORCE ROW LEVEL SECURITY;
ALTER TABLE public.ticket             FORCE ROW LEVEL SECURITY;
ALTER TABLE public.trust_profile      FORCE ROW LEVEL SECURITY;
ALTER TABLE public.domain_events      FORCE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_company     FORCE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_team        FORCE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_team_member FORCE ROW LEVEL SECURITY;

-- ── CONCERN 3 — strip anon EXECUTE from the organiser write RPCs (R004-F1) ───
REVOKE EXECUTE ON FUNCTION
    public.create_gathering(UUID, UUID, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT)
    FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION
    public.create_gathering(UUID, UUID, TEXT, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT)
    TO authenticated;

REVOKE EXECUTE ON FUNCTION public.publish_gathering(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.publish_gathering(UUID) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.go_live(UUID) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.go_live(UUID) TO authenticated;
