-- Migration: guarded_rpc_four_grantee_grant_repair
-- Authority: docs/architecture/MIGRATION_GRANT_CONVENTION.md (ratified S050)
-- Related:   ORR §2.1 work (N-1 detective slice) — found while snapshotting
--            grants to prove no overload was created.
--
-- THE DEFECT
-- Nine of the ten guarded RPCs shipped with the TWO-GRANTEE form:
--     REVOKE EXECUTE ON FUNCTION ... FROM PUBLIC, anon;
-- The convention is explicit that this is insufficient — Supabase's baseline
-- default privileges GRANT EXECUTE to anon, authenticated AND service_role as
-- EXPLICIT per-role grants at CREATE time, so revoking PUBLIC+anon leaves
-- service_role's grant standing. Several of these migrations post-date
-- 20260717113000, which closed the earlier instances, so this is a regression
-- of a known-and-fixed defect, not the original one.
--
-- SCOPE — SEVEN functions, deliberately not nine.
-- Two of the leakers have REAL server-side callers and MUST KEEP service_role:
--   · confirm_ticket_payment    <- supabase/functions/flutterwave-webhook
--   · initiate_ticket_purchase  <- supabase/functions/initiate-flutterwave-payment
--                                  (index.ts:78, SUPABASE_SERVICE_ROLE_KEY)
-- Revoking either breaks the payment path. A blanket "tidy up the grants" sweep
-- across all nine is the obvious mistake here, so s092 assertions [20] guard
-- against a future one.
--
-- The remaining seven have no Edge Function caller (audited 2026-08-08 across
-- all six functions in supabase/functions/).
--
-- POSTURE PRESERVED, not redesigned. This migration changes exactly one thing:
-- service_role loses EXECUTE. Every anon/authenticated grant is re-asserted at
-- its existing value, verified against a pre-change snapshot:
--   check_in_ticket   anon + authenticated  (anon is BY DESIGN — gate operators
--                                            scan with a 6-digit PIN, no account)
--   all six others    authenticated only
--
-- NOTE: this touches money- and entry-adjacent functions. Per CLAUDE.md routing,
-- payment_rails and smart_bucket_qr changes are zuka-security-led; this is grant
-- hygiene rather than a flow change, but it warrants a security read before it
-- reaches a shared environment.

-- ── anon + authenticated ──────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION public.check_in_ticket(uuid, text)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.check_in_ticket(uuid, text)
    TO anon, authenticated;

-- ── authenticated only ────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION public.amend_tier(uuid, text, bigint, integer, integer)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.amend_tier(uuid, text, bigint, integer, integer)
    TO authenticated;

REVOKE EXECUTE ON FUNCTION public.claim_free_ticket(uuid, uuid)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.claim_free_ticket(uuid, uuid)
    TO authenticated;

REVOKE EXECUTE ON FUNCTION public.create_gathering(
        uuid, uuid, text, timestamptz, timestamptz, text[], text, uuid)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.create_gathering(
        uuid, uuid, text, timestamptz, timestamptz, text[], text, uuid)
    TO authenticated;

REVOKE EXECUTE ON FUNCTION public.create_scanner_session(uuid, text, text[])
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.create_scanner_session(uuid, text, text[])
    TO authenticated;

REVOKE EXECUTE ON FUNCTION public.create_tier(uuid, text, bigint, integer, uuid, integer)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.create_tier(uuid, text, bigint, integer, uuid, integer)
    TO authenticated;

REVOKE EXECUTE ON FUNCTION public.go_live(uuid)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.go_live(uuid)
    TO authenticated;
